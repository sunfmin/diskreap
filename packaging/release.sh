#!/bin/sh
# What a release is made of, one step per subcommand, so the workflow
# (.github/workflows/release.yml) and a human at a terminal run the same thing.
#
#   release.sh version          the version Cargo builds
#   release.sh check <tag>      fail unless <tag> is v<version> and vet passes
#   release.sh build            both macOS binaries, Apple Silicon and Intel,
#                               on rustup's stable toolchain
#   release.sh package          what was built, checked, to
#                               dist/diskreap-<version>-macos-<arch>.tar.gz, with
#                               dist/SHA256SUMS and the formula dist/diskreap.rb
#   release.sh vet              check Homebrew's desc and the skill description
#                               (starts with `Use when`, at most 150 characters)
#                               and name each rule broken
#   release.sh dry-run          vet, then the formula on stdout, its sha256s
#                               left as @SHA256@: builds and publishes nothing
#   release.sh formula          the Homebrew formula for the archives in dist/
#   release.sh release          what is in dist/ to this repository's release
#                               v<version>, which the formula downloads from
#   release.sh tap              dist/diskreap.rb to the tap, as Formula/diskreap.rb
#   release.sh publish          release, then tap
#   release.sh cut <vX.Y.Z>     what factorium's [cut] runs: Cargo.toml set to the
#                               version and committed, its tag pushed, the
#                               release workflow's run of it waited for (run
#                               once more if it fails, and again until the limit
#                               while GitHub gives it no runner), the tap's
#                               formula checked. Exits 75, its tag taken back,
#                               if it gave up only for want of a runner
#
# A release by hand is `check`, `build`, `package`, `publish`, at the tag's
# commit, from a shell where `gh` and `git` may write this repository and the
# tap. Each step can run again: a publish that failed half way is run again.
#
# DIST names another directory than dist/; CARGO_TARGET_DIR is where `build`
# put the binaries, as for cargo.
set -eu
cd "$(dirname "$0")/.."

NAME=diskreap
REPO=sunfmin/diskreap
TAP=sunfmin/homebrew-tap
ARCHES="arm64 x86_64"
DIST=${DIST:-dist}
TARGET_DIR=${CARGO_TARGET_DIR:-target}
# The desc brew shows beside the name: the binary crate's description, its one
# home. A tool made for agents holds its skill, and the formula says so.
DESC=$(sed -n 's/^description = "\(.*\)"$/\1/p' crates/cli/Cargo.toml)
SKILL=skills/$NAME/SKILL.md

version() {
    cargo pkgid -p "$NAME" | sed 's/.*[#@]//'
}

# The Rust target that builds for an arch.
target() {
    case "$1" in
    arm64) echo aarch64-apple-darwin ;;
    *) echo "$1-apple-darwin" ;;
    esac
}

archive() {
    echo "$NAME-$(version)-macos-$1.tar.gz"
}

sha() {
    if [ -n "${DRY:-}" ]; then
        echo @SHA256@
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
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

# Fails, naming the step to run first, unless every archive is in dist/.
packaged() {
    for arch in $ARCHES; do
        [ -f "$DIST/$(archive "$arch")" ] || {
            echo "release: $DIST/$(archive "$arch") is missing: package it first (packaging/release.sh build, then package)" >&2
            exit 1
        }
    done
}

# The newest run of the release workflow on $tag: its id, status and conclusion.
latest_run() {
    gh run list -R "$REPO" --workflow release.yml --branch "$tag" --event push --limit 1 \
        --json databaseId,status,conclusion --jq '.[0] | "\(.databaseId) \(.status) \(.conclusion)"'
}

# Whether GitHub gave $run's latest attempt no runner: it has jobs, and none of
# them had a runner or ran a step. Jobs that cannot be read in 5 tries say no.
never_started() {
    for _ in 1 2 3 4 5; do
        # A read that fails prints the error's body on stdout: it is not jobs.
        if jobs=$(gh api "repos/$REPO/actions/runs/$run/jobs" \
            --jq '.jobs[] | "\(.runner_id // 0) \(.steps | length)"'); then
            [ -n "$jobs" ] && ! echo "$jobs" | grep -qvx '0 0'
            return
        fi
        sleep "${RELEASE_POLL:-5}"
    done
    return 1
}

# Whether the cut may wait on.
in_time() {
    [ $(($(date +%s) - start)) -lt "$limit" ]
}

# Ends a cut that only lacked a runner with 75 (EX_TEMPFAIL), on which factorium
# cuts the version again later. It does not while the tag is on origin, so a
# tag that stays there is a failure.
no_room() {
    case "$state" in
    *" completed "*) ;;
    *) gh run cancel "$run" -R "$REPO" >&2 ||
        echo "release: could not cancel run $run: gh run cancel $run -R $REPO" >&2 ;;
    esac
    git push --quiet origin ":refs/tags/$tag" || {
        echo "release: GitHub gave run $run of $tag no runner, and origin's $tag could not be taken back: git push origin :refs/tags/$tag" >&2
        exit 1
    }
    echo "release: GitHub gave run $run of $tag no runner in ${limit}s; took back the tag, so $tag can be cut again" >&2
    exit 75
}

case "${1:-}" in
version)
    version
    ;;
check)
    tag=${2:?usage: release.sh check <tag>}
    if [ "$tag" != "v$(version)" ]; then
        echo "release: the tag $tag is not v$(version), the version in Cargo.toml: set the version there, or tag v$(version)" >&2
        exit 1
    fi
    vet
    ;;
build)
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
    for target in $targets; do
        cargo build --release --locked -p "$NAME" --target "$target"
    done
    ;;
package)
    for arch in $ARCHES; do
        built=$TARGET_DIR/$(target "$arch")/release/$NAME
        [ -f "$built" ] || {
            echo "release: $built is missing: build it first (packaging/release.sh build)" >&2
            exit 1
        }
    done
    for arch in $ARCHES; do
        built=$TARGET_DIR/$(target "$arch")/release/$NAME
        # Each is the arch it is packaged as, and `diskreap --version` says the
        # release. A binary this machine cannot run (Intel, with no Rosetta)
        # is only checked for its arch.
        lipo -archs "$built" | grep -qx "$arch" || {
            echo "release: $built is not an $arch binary: build it again (packaging/release.sh build)" >&2
            exit 1
        }
        if arch "-$arch" /usr/bin/true 2>/dev/null; then
            said=$(arch "-$arch" "$built" --version)
            if [ "$said" != "$NAME $(version)" ]; then
                echo "release: $built --version says '$said', not '$NAME $(version)': build it at the commit tagged v$(version), with no changes" >&2
                exit 1
            fi
        else
            echo "release: this machine cannot run $arch: its --version was not checked" >&2
        fi
    done
    mkdir -p "$DIST"
    for arch in $ARCHES; do
        built=$TARGET_DIR/$(target "$arch")/release/$NAME
        tar -czf "$DIST/$(archive "$arch")" -C "$(dirname "$built")" "$NAME"
        echo "$DIST/$(archive "$arch")"
    done
    (cd "$DIST" && for arch in $ARCHES; do shasum -a 256 "$(archive "$arch")"; done) > "$DIST/SHA256SUMS"
    vet
    "$0" formula > "$DIST/$NAME.rb"
    ruby -c "$DIST/$NAME.rb" >/dev/null
    echo "$DIST/SHA256SUMS"
    echo "$DIST/$NAME.rb"
    ;;
vet)
    vet
    ;;
dry-run)
    vet
    DRY=yes "$0" formula
    ;;
formula)
    [ -n "${DRY:-}" ] || packaged
    base=https://github.com/$REPO/releases/download/v$(version)
    cat <<FORMULA
$(opening)
  desc "$DESC"
  homepage "https://github.com/$REPO"
  version "$(version)"
  license "Apache-2.0"

  depends_on :macos
  depends_on "gh"

  on_arm do
    url "$base/$(archive arm64)"
    sha256 "$(sha "$DIST/$(archive arm64)")"
  end
  on_intel do
    url "$base/$(archive x86_64)"
    sha256 "$(sha "$DIST/$(archive x86_64)")"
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
    ;;
release)
    packaged
    for file in SHA256SUMS "$NAME.rb"; do
        [ -f "$DIST/$file" ] || {
            echo "release: $DIST/$file is missing: package it first (packaging/release.sh package)" >&2
            exit 1
        }
    done
    files="$DIST/SHA256SUMS $DIST/$NAME.rb"
    for arch in $ARCHES; do
        files="$files $DIST/$(archive "$arch")"
    done
    # A release that is there already takes the files again.
    if gh release view "v$(version)" -R "$REPO" >/dev/null 2>&1; then
        # shellcheck disable=SC2086
        gh release upload "v$(version)" -R "$REPO" --clobber $files
    else
        # shellcheck disable=SC2086
        gh release create "v$(version)" -R "$REPO" --verify-tag --title "$NAME $(version)" \
            --generate-notes $files
    fi
    ;;
tap)
    formula=$DIST/$NAME.rb
    [ -f "$formula" ] || {
        echo "release: $formula is missing: package it first (packaging/release.sh build, then package)" >&2
        exit 1
    }
    tap=$(mktemp -d)
    trap 'rm -rf "$tap"' EXIT
    # CI pushes with an SSH deploy key (HOMEBREW_TAP_SSH_KEY, a key file),
    # because its own repository token cannot write another repository; a
    # person at a terminal sets none and pushes over HTTPS with gh's auth.
    if [ -n "${HOMEBREW_TAP_SSH_KEY:-}" ]; then
        GIT_SSH_COMMAND="ssh -i $HOMEBREW_TAP_SSH_KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
        export GIT_SSH_COMMAND
        git clone --quiet --depth 1 "git@github.com:$TAP.git" "$tap"
    else
        gh repo clone "$TAP" "$tap" -- --quiet --depth 1
    fi
    mkdir -p "$tap/Formula"
    cp "$formula" "$tap/Formula/$NAME.rb"
    git -C "$tap" add "Formula/$NAME.rb"
    if git -C "$tap" diff --cached --quiet; then
        echo "release: the tap's formula is $NAME $(version) already"
    else
        git -C "$tap" commit --quiet -m "$NAME $(version)"
        git -C "$tap" push --quiet origin HEAD
    fi
    ;;
cut)
    # The version, as factorium's [cut] names it: Cargo.toml set to it and
    # committed, its tag pushed, which the release workflow builds, releases
    # and taps; then the tap's formula is checked to be that version.
    # factorium tags the commit left checked out, the one tagged here.
    tag=${2:?usage: release.sh cut <vX.Y.Z>}
    version=${tag#v}
    vet
    if [ "$(version)" != "$version" ]; then
        sed -i '' "s/^version = \".*\"$/version = \"$version\"/" Cargo.toml
        cargo update --workspace --offline --quiet
        # Dated as its parent, so a cut run again from the same base makes
        # the same commit, and finds its tag on it.
        date=$(git log -1 --format=%cI)
        GIT_AUTHOR_DATE=$date GIT_COMMITTER_DATE=$date git commit --quiet -m "$NAME $version" Cargo.toml Cargo.lock
    fi
    "$0" check "$tag"
    head=$(git rev-parse HEAD)
    # An annotated tag's peeled line (^{}) comes after it: the last line is the commit.
    there=$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}" | tail -n1 | cut -f1)
    pushed='' before=''
    if [ -z "$there" ]; then
        # An earlier cut that took its tag back left its run, which is not this
        # cut's.
        before=$(latest_run)
        before=${before%% *}
        git push --quiet origin "$head:refs/tags/$tag"
        pushed=yes
    elif [ "$there" != "$head" ]; then
        echo "release: origin's $tag is on $there, not HEAD ($head): take it away (git push origin :refs/tags/$tag) and cut again" >&2
        exit 1
    fi
    # The workflow's run for the tag, run once more if it failed, and as often
    # as the limit allows if it never had a runner. One cancelled was stopped
    # by someone, whether or not it had one.
    limit=${RELEASE_WAIT_LIMIT:-1200} start=$(date +%s) failed='' run=''
    while :; do
        state=$(latest_run) || state=
        run=${state%% *}
        [ "$run" != "$before" ] || state='' run=''
        unstarted=''
        case "$state" in
        *" completed success") break ;;
        *" completed failure") ! never_started || unstarted=yes ;;
        *" queued "*) in_time || ! never_started || unstarted=yes ;;
        esac
        if [ -n "$unstarted" ]; then
            if in_time; then
                echo "release: GitHub gave run $run of $tag no runner; running it again" >&2
                gh run rerun "$run" -R "$REPO" >&2 ||
                    echo "release: could not run $run again; trying again" >&2
                sleep "${RELEASE_POLL:-15}"
                continue
            fi
            # A run that failed, or a tag this cut did not push, is not for 75.
            if [ -z "$failed" ] && [ -n "$pushed" ]; then
                no_room
            fi
        else
            case "$state" in
            *" completed "*)
                if [ -z "$failed" ]; then
                    echo "release: run $run of $tag ended ${state##* }; running it again" >&2
                    gh run rerun "$run" -R "$REPO" --failed
                    failed=yes
                else
                    gh run view "$run" -R "$REPO" --log-failed >&2 || true
                    echo "release: run $run of $tag ended ${state##* } twice: gh run view $run -R $REPO" >&2
                    exit 1
                fi
                ;;
            esac
        fi
        in_time || {
            echo "release: the release workflow's run of $tag${run:+ ($run)} is not done after ${limit}s: gh run list -R $REPO --workflow release.yml" >&2
            exit 1
        }
        sleep "${RELEASE_POLL:-15}"
    done
    tapped=$(gh api "repos/$TAP/contents/Formula/$NAME.rb" --jq .content | base64 -d | sed -n 's/^  version "\(.*\)"$/\1/p')
    if [ "$tapped" != "$version" ]; then
        echo "release: the tap's Formula/$NAME.rb is version '$tapped', not $version, after run $run: packaging/release.sh build, package, then tap" >&2
        exit 1
    fi
    echo "release: $NAME $version is released and in the tap"
    ;;
publish)
    "$0" release
    "$0" tap
    ;;
*)
    sed -n '2,35p' "$0" >&2
    exit 2
    ;;
esac
