#!/bin/sh
# The release's own checks, run by ./gate.sh: the dry run refuses a desc that
# says nothing of what diskreap does, naming the rule each breaks, and marks
# the formula a tool for agents exactly when skills/diskreap/SKILL.md is there,
# with the skill's description, which must begin `Use when`, as its agent-when;
# the cut commits the version, pushes its tag and waits for the release.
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

# A skill whose description does not begin `Use when` is refused, by vet too.
skill "description: Frees disk space. Use when the disk is full"
dry && fail "the dry run took a skill description not beginning 'Use when'"
grep -qF "does not begin with 'Use when'" "$tmp/out" || fail "the dry run refused the skill without naming the rule"
PATH="$repo/bin:$PATH" "$repo/packaging/release.sh" vet >/dev/null 2>&1 && fail "vet took a skill description not beginning 'Use when'"

# The cut, against a git origin of its own and a stand-in gh: $tmp/runs holds
# what `gh run list` answers, a line a call, the last line again for every
# call after it; $tmp/tapped the version the tap's formula has.
rm -r "$repo/skills"
cat >"$repo/bin/cargo" <<'CARGO'
#!/bin/sh
[ "$1" = pkgid ] || exit 0
echo "path+file:///x/crates/cli#diskreap@$(sed -n 's/^version = "\(.*\)"$/\1/p' Cargo.toml)"
CARGO
cat >"$repo/bin/gh" <<GH
#!/bin/sh
echo "gh \$*" >>"$tmp/gh.log"
case "\$1 \$2" in
"run list")
    n=\$(grep -c '^gh run list' "$tmp/gh.log")
    sed -n "\${n}p" "$tmp/runs" | grep . || tail -n1 "$tmp/runs"
    ;;
"api "*) printf '  version "%s"\n' "\$(cat "$tmp/tapped")" | base64 ;;
esac
GH
chmod +x "$repo/bin/cargo" "$repo/bin/gh"
printf '[workspace.package]\nversion = "1.2.3"\n' >"$repo/Cargo.toml"
: >"$repo/Cargo.lock"
git init --quiet --bare "$tmp/origin.git"
git -C "$repo" init --quiet
git -C "$repo" add -A
git -C "$repo" -c user.name=t -c user.email=t@t commit --quiet -m base
git -C "$repo" remote add origin "$tmp/origin.git"
base=$(git -C "$repo" rev-parse HEAD)
cut() {
    : >"$tmp/gh.log"
    (cd "$repo" && GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t \
        PATH="$repo/bin:$PATH" RELEASE_POLL=0 RELEASE_WAIT_LIMIT=5 packaging/release.sh cut "$1") >"$tmp/out" 2>&1
}

printf '\n1 in_progress \n1 completed success\n' >"$tmp/runs"
echo 1.2.4 >"$tmp/tapped"
cut v1.2.4 || fail "the cut failed: $(cat "$tmp/out")"
[ "$(git -C "$repo" log -1 --format=%s)" = "diskreap 1.2.4" ] || fail "the cut did not commit the version"
grep -qx 'version = "1.2.4"' "$repo/Cargo.toml" || fail "the cut did not set the version"
cut1=$(git -C "$repo" rev-parse HEAD)
[ "$(git -C "$tmp/origin.git" rev-parse v1.2.4)" = "$cut1" ] || fail "origin's v1.2.4 is not the cut's commit"

# Run again from the same base, it makes the same commit and finds its tag.
git -C "$repo" reset --quiet --hard "$base"
cut v1.2.4 || fail "the cut run again failed: $(cat "$tmp/out")"
[ "$(git -C "$repo" rev-parse HEAD)" = "$cut1" ] || fail "the cut run again made another commit"

# A run that fails is run once more; one that fails twice fails the cut.
git -C "$repo" reset --quiet --hard "$base"
printf '2 completed failure\n2 completed success\n' >"$tmp/runs"
cut v1.2.4 || fail "the cut did not run a failed run again: $(cat "$tmp/out")"
grep -q '^gh run rerun 2' "$tmp/gh.log" || fail "the cut did not rerun the failed run"
git -C "$repo" reset --quiet --hard "$base"
printf '3 completed failure\n' >"$tmp/runs"
cut v1.2.4 && fail "the cut took a run that failed twice"
grep -q 'ended failure twice' "$tmp/out" || fail "the cut failed without naming the run's end"

# A tap left behind fails the cut; a bad desc is refused before any push.
git -C "$repo" reset --quiet --hard "$base"
printf '4 completed success\n' >"$tmp/runs"
echo 1.2.3 >"$tmp/tapped"
cut v1.2.4 && fail "the cut took a tap left at 1.2.3"
grep -q "is version '1.2.3', not 1.2.4" "$tmp/out" || fail "the cut did not name the tap's version"
git -C "$repo" reset --quiet --hard "$base"
desc "The x binary: parses a command"
cut v1.2.5 && fail "the cut took a bad desc"
git -C "$tmp/origin.git" rev-parse --verify --quiet v1.2.5 >/dev/null && fail "the cut pushed a tag for a bad desc"
grep -q '^gh' "$tmp/gh.log" && fail "the cut called gh for a bad desc"
exit 0
