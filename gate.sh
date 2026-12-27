#!/usr/bin/env bash
# The director runs this once before pushing the default branch.
set -euo pipefail
cd "$(dirname "$0")"

# The whole gate runs on rustup's nightly that the installed flux-toolchain
# names, the one Flux runs on, whatever the shell that started it has on its
# PATH: a Homebrew `cargo` ahead of rustup's lacks rustup's components. It
# moves when the toolchain moves; verify.sh refuses one rustup lacks, naming
# the line that installs it. Flux's attributes expand to nothing elsewhere, so
# a release still builds on stable.
PATH="$HOME/.cargo/bin:$PATH"
RUSTUP_TOOLCHAIN=$(./verify.sh --toolchain)
export PATH RUSTUP_TOOLCHAIN

cargo fmt --all --check

# Flux runs first, alone, before anything else is built: run beside the tests
# it shares the cores with every one of them, and how long it took says more of
# them than of it. verify.sh stops a solver query of one function past twenty
# seconds as an error naming it, checks on past an error so one run names every
# slow function, and times each function; with --gate it fails unless every
# function of every Flux crate is checked, none trusted or ignored.
./verify.sh --gate

# Check the release script with stand-ins, then the offline build and formula.
packaging/release-test.sh
said=$(sendoff --version 2>&1) || said="no sendoff: $said"
has=$(printf '%s\n' "$said" | sed -nE 's/^sendoff ([0-9]+\.[0-9]+\.[0-9]+).*/\1/p')
if [ "$(printf '%s\n' 0.1.0 "$has" | sort -t. -k1,1n -k2,2n -k3,3n | sed -n 1p)" != 0.1.0 ]; then
    echo "gate: need sendoff 0.1.0 or newer, got '$said'. Run brew upgrade sunfmin/tap/sendoff (or brew install sunfmin/tap/sendoff)." >&2
    exit 1
fi
sendoff check

cargo clippy --workspace --all-targets --quiet -- -D warnings

# Slimfit runs nextest and compares the results with its baseline.
# .config/nextest.toml sets the time limit for each test.
slimfit check

# The documents, each under its kind and within its budget.
docfit check

# Every tie truefit judges without the real system (`truefit check --help`):
# each promise the README and the ADRs make, checked by its test.
truefit check
