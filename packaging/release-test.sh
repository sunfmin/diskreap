#!/bin/sh
# The release's own checks, run by ./gate.sh: the dry run refuses a desc that
# says nothing of what diskreap does, naming the rule each breaks, and marks
# the formula a tool for agents exactly when skills/diskreap/SKILL.md is there.
# It runs packaging/release.sh in a tree of its own, with a stand-in cargo.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() {
    echo "release-test: $1" >&2
    exit 1
}

repo=$tmp/repo
mkdir -p "$repo/packaging" "$repo/crates/cli" "$repo/bin"
cp "$here/packaging/release.sh" "$repo/packaging/"
printf '#!/bin/sh\necho "path+file:///x/crates/cli#diskreap@1.2.3"\n' >"$repo/bin/cargo"
chmod +x "$repo/bin/cargo"
desc() {
    printf '[package]\nname = "diskreap"\ndescription = "%s"\n' "$1" >"$repo/crates/cli/Cargo.toml"
}
dry() {
    PATH="$repo/bin:$PATH" "$repo/packaging/release.sh" dry-run >"$tmp/out" 2>&1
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
