#!/bin/sh
# sendoff calls build vX.Y.Z OUT offline and publish vX.Y.Z OUT NOTES
# for the two macOS archives on diskreap's release and the formula in the tap.
# The gate also checks the descriptions and formula with vet and dry-run.
set -eu
cd "$(dirname "$0")/.."

NAME=diskreap
REPO=sunfmin/diskreap
TAP=sunfmin/homebrew-tap
ARCHES="arm64 x86_64"
TARGET_DIR=${CARGO_TARGET_DIR:-target}
# The desc brew shows beside the name: the binary crate's description, its one
# home. A tool made for agents holds its skill, and the formula says so.
DESC=$(sed -n 's/^description = "\(.*\)"$/\1/p' crates/cli/Cargo.toml)
SKILL=skills/$NAME/SKILL.md

usage() {
    echo "usage: release.sh build vX.Y.Z OUT | publish vX.Y.Z OUT NOTES | vet | dry-run" >&2
    exit 2
}

# The Rust target that builds for an arch.
target() {
    case "$1" in
    arm64) echo aarch64-apple-darwin ;;
    *) echo "$1-apple-darwin" ;;
    esac
}

# The skill's description on one line, its one home being $SKILL's front
# matter: a value on its line, or under `>`/`|` and their variants with its
# folded lines joined, or quoted (a single-quoted '' being ').
when() {
    awk '
        NR == 1 { if ($0 != "---") exit; next }
        $0 == "---" { exit }
        on && /^[^ \t]/ { exit }
        /^description:/ { on = 1; sub(/^description:[ \t]*/, ""); if ($0 ~ /^[>|][-+]?$/) next }
        on { sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); if ($0 != "") { printf "%s%s", sep, $0; sep = " " } }
    ' "$SKILL" | sed -e 's/^"\(.*\)"$/\1/' -e "/^'.*'\$/{s/^'//;s/'\$//;s/''/'/g;}"
}

# Fails, naming each rule broken, unless the desc says what diskreap does: in
# English, at most Homebrew's 80 characters, not starting with the name brew
# shows beside it, not how it is built, no period at its end; and unless the
# skill, if there is one, says first when an agent reaches for diskreap.
vet() {
    broken=''
    rule() {
        echo "release: crates/cli/Cargo.toml's description $1: $DESC" >&2
        broken=yes
    }
    if [ -z "$DESC" ]; then
        rule "is empty"
    else
        [ "${#DESC}" -le 80 ] || rule "is ${#DESC} characters, more than Homebrew's 80"
        lower=$(echo "$DESC" | tr '[:upper:]' '[:lower:]')
        case "$lower" in "$NAME"*) rule "starts with the tool's name, which brew shows beside it" ;; esac
        case "$lower" in *binary* | *"parses a command"*) rule "says how the tool is built (\`binary\`, \`parses a command\`), not what it does" ;; esac
        case "$DESC" in *.) rule "ends with a period" ;; esac
    fi
    if [ -f "$SKILL" ]; then
        skill_desc=$(when)
        case "$skill_desc" in
        "Use when"*) ;;
        *)
            echo "release: $SKILL's description does not begin with 'Use when': $skill_desc" >&2
            echo "release: begin it with when an agent should reach for $NAME, which the formula carries as its agent-when" >&2
            exit 1
            ;;
        esac
        skill_chars=$(printf '%s' "$skill_desc" | LC_ALL=C.UTF-8 wc -m)
        if [ "$skill_chars" -gt 150 ]; then
            printf "release: %s's description is %d characters, more than the limit of 150\n" "$SKILL" "$skill_chars" >&2
            exit 1
        fi
    fi
    [ -z "$broken" ] || {
        echo "release: say in crates/cli/Cargo.toml's description what $NAME does, in English, at most 80 characters, not starting with its name, no period at its end" >&2
        exit 1
    }
}

# The formula's opening: its class line, then, for a tool made for agents (its
# repository holds $SKILL), the lines that mark it so and say when an agent
# reaches for it.
opening() {
    echo "class Diskreap < Formula"
    [ -f "$SKILL" ] || return 0
    echo "  # audience: agent"
    echo "  # agent-when: $(when)"
}

build() {
    # The toolchain's own bin goes first on PATH. A `cargo` that is ahead of
    # rustup's there (Homebrew's) has no Intel target, and `rustup run stable
    # cargo` is not enough: the cargo it starts still finds the `rustc` that
    # is first on PATH. RUSTUP_TOOLCHAIN would override stable: the gate's
    # nightly is not what a release is built with.
    unset RUSTUP_TOOLCHAIN
    targets=$(for arch in $ARCHES; do target "$arch"; done)
    rustup=$(PATH="$PATH:$HOME/.cargo/bin" command -v rustup) || rustup=
    stable=$([ -n "$rustup" ] && "$rustup" which --toolchain stable cargo 2>/dev/null) || stable=
    installed=$([ -n "$stable" ] && "$rustup" target list --installed --toolchain stable) || installed=
    for target in $targets; do
        echo "$installed" | grep -qx "$target" && continue
        # shellcheck disable=SC2086
        cat >&2 <<EOF
release: build needs rustup's stable toolchain with the target $target, and ${rustup:+that is not installed}${rustup:-no rustup is installed (https://rustup.rs)}. With rustup, get it with:
    rustup toolchain install stable --profile minimal --target $(echo $targets | tr " " ,)
EOF
        exit 1
    done
    PATH="$(dirname "$stable"):$PATH"
    export PATH
    for arch in $ARCHES; do
        target=$(target "$arch")
        cargo build --release --locked --offline -p "$NAME" --target "$target"
        built=$TARGET_DIR/$target/release/$NAME
        # Each is the arch it is packaged as, and `diskreap --version` says the
        # release. A binary this machine cannot run (Intel, with no Rosetta)
        # is only checked for its arch.
        lipo -archs "$built" | grep -qx "$arch" || {
            echo "release: $built is not an $arch binary" >&2
            exit 1
        }
        if arch "-$arch" /usr/bin/true 2>/dev/null; then
            said=$(arch "-$arch" "$built" --version)
            if [ "$said" != "$NAME $version" ]; then
                echo "release: $built --version says '$said', expected '$NAME $version'" >&2
                exit 1
            fi
        else
            echo "release: this machine cannot run $arch: its --version was not checked" >&2
        fi
        set -- "$built" "$@"
    done
    mkdir -p "$out"
    lipo -create -output "$out/$NAME" "$@"
    formula > "$out/$NAME.rb"
    ruby -c "$out/$NAME.rb" >/dev/null
}

# Without archive URLs and digests, write the template sendoff checks.
formula() {
    cat <<FORMULA
$(opening)
  desc "$DESC"
  homepage "https://github.com/$REPO"
  version "$version"
  license "Apache-2.0"

  depends_on :macos
  depends_on "gh"

  on_arm do
    url "${1:-@URL@}"
    sha256 "${2:-@SHA256@}"
  end
  on_intel do
    url "${3:-@URL@}"
    sha256 "${4:-@SHA256@}"
  end

  def install
    bin.install "diskreap"
  end

  def caveats
    <<~EOS
      diskreap keeps its Rules in a private gist of yours, reached through gh.
      Log gh in with the gist scope once:
        gh auth login
      then \`diskreap doctor\` names whatever else is missing, with its fix,
      and \`diskreap init\` makes the gist.
    EOS
  end

  test do
    assert_equal "diskreap #{version}", shell_output("#{bin}/diskreap --version").strip
  end
end
FORMULA
}

# Serve the two native archives from the source release, as before.
publish() {
    notes=$1
    base=https://github.com/$REPO/releases/download/v$version
    (
        cd "$out"
        for arch in $ARCHES; do
            mkdir -p "$arch"
            lipo -thin "$arch" "$NAME" -output "$arch/$NAME"
            # sendoff requires Developer ID even for a self-publisher. Catch
            # an ad hoc build before an immutable archive becomes public.
            if ! codesign -dv --verbose=4 "$arch/$NAME" 2>&1 | grep -q '^Authority=Developer ID Application: '; then
                echo "release: sendoff requires a Developer ID signature on $arch/$NAME" >&2
                exit 1
            fi
            archive=$NAME-$version-macos-$arch.tar.gz
            tar -czf "$archive" -C "$arch" "$NAME"
            shasum -a 256 "$archive"
        done
    ) > "$out/SHA256SUMS"
    {
        read -r arm_sha arm
        read -r intel_sha intel
    } < "$out/SHA256SUMS"
    formula "$base/$arm" "$arm_sha" "$base/$intel" "$intel_sha" > "$out/$NAME.rb"
    ruby -c "$out/$NAME.rb" >/dev/null

    # gh authenticates both writes. Create once and update the formula only
    # if its previous revision still matches.
    path=repos/$TAP/contents/Formula/$NAME.rb
    previous=$(gh api "$path" --jq .sha)
    gh release create "v$version" -R "$REPO" --verify-tag --title "$NAME $version" \
        --notes-file "$notes" "$out/SHA256SUMS" "$out/$NAME.rb" "$out/$arm" "$out/$intel"
    gh api --method PUT "$path" -f sha="$previous" -f message="$NAME $version" \
        -f content="$(base64 < "$out/$NAME.rb" | tr -d '\n')" --silent
}

version=$(sed -nE 's/^version = "([0-9]+\.[0-9]+\.[0-9]+)"$/\1/p' Cargo.toml)
case "${1:-}" in
vet) vet; exit ;;
dry-run) vet; formula; exit ;;
build) [ "$#" -eq 3 ] || usage ;;
publish) [ "$#" -eq 4 ] || usage ;;
*) usage ;;
esac
[ -n "$version" ] && [ "$2" = "v$version" ] || {
    echo "release: expected v$version from Cargo.toml, got $2" >&2
    exit 1
}
out=${3:?missing output directory}
case "$1" in
build) vet; build ;;
publish) publish "$4" ;;
esac
