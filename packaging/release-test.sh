#!/bin/sh
# The release's own checks, run by ./gate.sh: the dry run refuses a desc that
# says nothing of what diskreap does, naming the rule each breaks, and marks
# the formula a tool for agents exactly when skills/diskreap/SKILL.md is there,
# with its `Use when` description of at most 150 characters as agent-when.
# Run the real version stamp with stand-ins for Cargo, git and the Mac tools.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
    echo "release-test: $1" >&2
    exit 1
}

repo=$tmp/diskreap
mkdir -p "$repo/packaging" "$repo/crates/cli" "$repo/bin"
cp "$here/packaging/release.sh" "$repo/packaging/"
printf '[workspace.package]\nversion = "1.2.3"\n' >"$repo/Cargo.toml"
CARGO_PKG_VERSION=1.2.3 rustc --edition=2024 "$here/crates/cli/build.rs" -o "$repo/bin/stamp"
PATH="$repo/bin:/usr/bin:/bin"
export PATH
desc() {
    printf '[package]\nname = "diskreap"\ndescription = "%s"\n' "$1" >"$repo/crates/cli/Cargo.toml"
}
dry() {
    "$repo/packaging/release.sh" dry-run >"$tmp/out" 2>&1
}

long=$(printf 'Frees disk space%070d' 0)
for bad in "|is empty" "$long|more than Homebrew's 80" "Diskreap frees disk space|starts with the tool's name" \
    "The x binary: parses a command|says how the tool is built" "Parses a command into space|says how the tool is built" \
    "Frees disk space.|ends with a period"; do
    desc "${bad%%|*}"
    dry && fail "the dry run took the desc '${bad%%|*}'"
    grep -qF "${bad#*|}" "$tmp/out" || fail "the dry run refused '${bad%%|*}' without saying it ${bad#*|}"
done

good="Frees disk space on a Mac by rules in a private gist, deleting only what is safe"
desc "$good"
dry || fail "the dry run refused the desc '$good': $(cat "$tmp/out")"
grep -qx "  desc \"$good\"" "$tmp/out" || fail "the dry run's formula has not the desc"
grep -q 'audience' "$tmp/out" && fail "the formula of a tool without a skill is marked for agents"
ruby -c "$tmp/out" >/dev/null || fail "the formula is not Ruby"

mkdir -p "$repo/skills/diskreap"
printf -- '---\nname: diskreap\ndescription: Use when the disk is full\n---\n' >"$repo/skills/diskreap/SKILL.md"
dry || fail "the dry run refused a tool with a skill"
[ "$(sed -n 2p "$tmp/out")" = "  # audience: agent" ] ||
    fail "the formula of a tool with a skill is not marked for agents first in its class"
[ "$(grep -c '# audience: agent' "$tmp/out")" = 1 ] || fail "the formula is marked for agents more than once"
ruby -c "$tmp/out" >/dev/null || fail "the marked formula is not Ruby"
[ "$(sed -n 3p "$tmp/out")" = "  # agent-when: Use when the disk is full" ] ||
    fail "the formula's third line is not the skill's description as its agent-when: $(sed -n 3p "$tmp/out")"

# The description is read quoted, unquoted or folded, on one line.
skill() {
    printf -- '---\nname: diskreap\n%s\nmetadata: x\n---\nbody\n' "$1" >"$repo/skills/diskreap/SKILL.md"
}
for form in "description: \"Use when it's full\"" "description: 'Use when it''s full'" \
    "description: >-
  Use when
  it's full" "description: |
  Use when
  it's full"; do
    skill "$form"
    dry || fail "the dry run refused the skill description '$form': $(cat "$tmp/out")"
    [ "$(sed -n 3p "$tmp/out")" = "  # agent-when: Use when it's full" ] ||
        fail "the description '$form' was read as: $(sed -n 3p "$tmp/out")"
done

# Count the text the formula carries, after removing quotes and folding lines.
tail_text=$(printf '%0140dé' 0)
skill "description: \"Use when $tail_text\""
dry || fail "the dry run refused a 150-character skill description: $(cat "$tmp/out")"
[ "$(sed -n 3p "$tmp/out")" = "  # agent-when: Use when $tail_text" ] ||
    fail "the formula lost part of the 150-character skill description"
skill "description: >-
  Use when
  $tail_text."
dry && fail "the dry run took a 151-character skill description"
grep -qF "151 characters" "$tmp/out" || fail "the refusal did not name the skill description's length"
grep -qF "150" "$tmp/out" || fail "the refusal did not name the skill description's limit"
"$repo/packaging/release.sh" vet >/dev/null 2>&1 && fail "vet took a 151-character skill description"

# A skill whose description does not begin `Use when` is refused, by vet too.
skill "description: Frees disk space. Use when the disk is full"
dry && fail "the dry run took a skill description not beginning 'Use when'"
grep -qF "does not begin with 'Use when'" "$tmp/out" || fail "the dry run refused the skill without naming the rule"
"$repo/packaging/release.sh" vet >/dev/null 2>&1 && fail "vet took a skill description not beginning 'Use when'"

skill "description: Use when the disk is full"
# sendoff builds before it pushes v1.2.3. An ordinary build at the same
# commit still reports the distance from the previous tag.
cat >"$repo/bin/git" <<'EOF'
#!/bin/sh
case "$1 $2" in
"rev-parse --show-prefix") echo crates/cli/ ;;
"describe --tags") echo v1.2.2-3-g1234567 ;;
*) exit 1 ;;
esac
EOF
cat >"$repo/bin/rustup" <<'EOF'
#!/bin/sh
case "$1 $2" in
"which --toolchain") command -v cargo ;;
"target list")
    echo aarch64-apple-darwin
    [ -n "${MISSING_INTEL:-}" ] || echo x86_64-apple-darwin
    ;;
"target add") echo "$*" >>rustup.log ;;
*) exit 1 ;;
esac
EOF
cat >"$repo/bin/cargo" <<'EOF'
#!/bin/sh
set -eu
[ "$*" = "build --release --locked -p diskreap --target $7" ]
dir=$CARGO_TARGET_DIR/$7/release
mkdir -p "$dir"
version=$(stamp | sed -n 's/^cargo:rustc-env=DISKREAP_VERSION=//p')
printf '#!/bin/sh\necho diskreap %s\n' "$version" >"$dir/diskreap"
chmod +x "$dir/diskreap"
EOF
printf '#!/bin/sh\nshift\nexec "$@"\n' >"$repo/bin/arch"
cat >"$repo/bin/lipo" <<'EOF'
#!/bin/sh
case "$1 $2" in
"-archs "*/aarch64-*) echo arm64 ;;
"-archs "*/x86_64-*) echo x86_64 ;;
"-archs "*) echo "x86_64 arm64" ;;
"-create -output") test -x "$5" && cp "$4" "$3" ;;
*) exit 1 ;;
esac
EOF
chmod +x "$repo/bin/"*
cd "$repo"
unset DISKREAP_RELEASE
stamp >"$tmp/dev"
grep -Fxq 'cargo:rustc-env=DISKREAP_VERSION=1.2.3+3.g1234567' "$tmp/dev" || fail "lost development version"
export CARGO_TARGET_DIR="$repo/cargo target"
out="$repo/build output"
packaging/release.sh build v1.2.4 "$out" 2>/dev/null && fail "built a tag different from Cargo.toml"
# A fresh tap runner can install a missing target. An offline check must
# report it without attempting a download.
MISSING_INTEL=yes CARGO_NET_OFFLINE=true packaging/release.sh build v1.2.3 "$out" 2>"$tmp/error" &&
    fail "offline build passed without the Intel target"
grep -q x86_64-apple-darwin "$tmp/error" || fail "missing target not named"
[ ! -e rustup.log ] || fail "offline build tried to install a target"
MISSING_INTEL=yes CARGO_NET_OFFLINE=false packaging/release.sh build v1.2.3 "$out"
grep -qx 'target add --toolchain stable x86_64-apple-darwin' rustup.log || fail "did not install the Intel target"
[ "$("$out/diskreap" --version)" = "diskreap 1.2.3" ] || fail "wrong version"
grep -Fxq 'cargo:rerun-if-env-changed=DISKREAP_RELEASE' "$tmp/dev" || fail "Cargo will reuse a stale stamp"
dry
cmp "$tmp/out" "$out/diskreap.rb" || fail "build and dry-run gave different formulas"
[ "$(grep -E '^ *url ' "$out/diskreap.rb")" = '  url "@URL@"' ] || fail "expected one URL placeholder"
[ "$(grep -E '^ *sha256 ' "$out/diskreap.rb")" = '  sha256 "@SHA256@"' ] || fail "expected one checksum placeholder"
if grep -Eq 'on_arm|on_intel|depends_on arch' "$out/diskreap.rb"; then
    fail "universal formula selects an architecture"
fi
