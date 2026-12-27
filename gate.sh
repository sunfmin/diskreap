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

# The release refuses a desc that says nothing of what diskreap does, and marks
# the formula a tool for agents.
packaging/release-test.sh

cargo clippy --workspace --all-targets --quiet -- -D warnings

# Slimfit runs nextest and compares the results with its baseline.
# .config/nextest.toml sets the time limit for each test.
slimfit check

# The documents, each under its kind and within its budget.
docfit check

# Every tie truefit judges without the real system (`truefit check --help`):
# each promise the README and the ADRs make, checked by its test.
truefit check
