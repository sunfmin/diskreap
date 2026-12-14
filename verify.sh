#!/bin/sh
# Checks the pure crates' refinement types with Flux
# (docs/adr/0002-macos-only-and-pure-crates-checked-by-flux.md).
# Needs Homebrew's `sunfmin/tap/flux-toolchain`: its `cargo-flux` brings the
# `fixpoint`, `z3` and Flux sysroot it was built with, and its
# share/flux-toolchain/inputs.json names the Flux revision and the Rust
# nightly it was built from. Cargo.toml pins the Flux crates at that
# revision, or nothing is checked: spec crates from another revision fail in
# ways that look like the crate's own bug.
#
#   ./verify.sh                 check every pure crate
#   ./verify.sh positive        check the functions whose path contains a name
#   ./verify.sh --toolchain     print the Rust nightly the gate runs on
set -e
cd "$(dirname "$0")"
# The pure crates: every one is checked, none is taken on trust.
PURE="diskreap-rules diskreap-judge"
formula=sunfmin/tap/flux-toolchain
# brew where the PATH has it, or in either place it installs to.
brew=$(command -v brew 2>/dev/null) || brew=
[ -n "$brew" ] || for b in "$HOME/homebrew/bin/brew" /opt/homebrew/bin/brew; do
    [ -x "$b" ] && brew=$b && break
done
if [ -z "$brew" ] || ! "$brew" list --versions "$formula" 2>/dev/null | grep -q .; then
    echo "verify: Flux comes from Homebrew's $formula, and it is not installed. Install it: brew install $formula" >&2
    exit 1
fi
prefix=$("$brew" --prefix "$formula")
inputs=$prefix/share/flux-toolchain/inputs.json
rust=$(sed -n 's/^ *"rust": *"\(nightly-[0-9-]*\)".*/\1/p' "$inputs" 2>/dev/null) || rust=
built=$(sed -n 's/^ *"flux": *"\([0-9a-f]\{40\}\)".*/\1/p' "$inputs" 2>/dev/null) || built=
if [ -z "$rust" ] || [ -z "$built" ]; then
    echo "verify: $formula names no Rust nightly or no Flux revision in $inputs. Reinstall it: brew reinstall $formula" >&2
    exit 1
fi
if [ "${1:-}" = --toolchain ]; then
    echo "$rust"
    exit 0
fi
# Every Flux crate Cargo.toml pins, and every one Cargo.lock resolves (a
# dependency's own pin among them), is at the toolchain's revision.
others=$(grep -h 'flux-rs/flux\.git' Cargo.toml Cargo.lock | grep -o '[0-9a-f]\{40\}' |
    sort -u | grep -v "^$built$") || others=
if [ -n "$others" ] || ! grep -q "rev = \"$built\"" Cargo.toml; then
    cat >&2 <<MSG
verify: $formula is built from Flux $built, and Cargo.toml or Cargo.lock pins ${others:-none of it}. Pin every flux-rs.git dependency at rev = "$built", then: cargo update --workspace
MSG
    exit 1
fi
# cargo-flux re-invokes `cargo +<its nightly>`, which only rustup's cargo
# understands.
PATH="$HOME/.cargo/bin:$PATH"
: "${RUSTUP_TOOLCHAIN:=$rust}"
export PATH RUSTUP_TOOLCHAIN
packages=$(for p in $PURE; do printf -- '-p %s ' "$p"; done)
case "${1:-}" in
"" | -*) ;;
*)
    only="--only-check=def:$1"
    shift
    set -- "$only" "$@"
    ;;
esac
# shellcheck disable=SC2086
exec "$prefix/bin/cargo-flux" flux $packages "$@"
