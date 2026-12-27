# diskreap

An agent CLI that frees disk space on a Mac by Rules kept in a private gist,
and deletes only what is safe. A Rule names one kind of thing that may go
(a file glob, a marker, a minimum age, programs and apps that hold it) and
why; every Rule is one a person agreed to. Each command prints one JSON
object; while it walks, every Match, deletion and finding is printed as it
happens, one JSON object a line on stderr. `diskreap help all` is the manual,
`diskreap --help` its index.

```sh
diskreap doctor                     # what is missing, each with its fix
diskreap init                       # make the private gist of Rules
diskreap scan                       # large directories no Rule covers
diskreap rule check '<rule>'        # what a Rule would match, adding nothing
diskreap rule add '<rule>'          # add it, once a person agreed
diskreap plan                       # what clean would delete and hold
diskreap clean --path P ...         # delete the paths plan found, once looked over
```

A Match goes only when nothing in it was changed or used (read: its access
time, counted a day later) within the Rule's min_age, no process holds it open
or works in it, its Rule's programs are not running and its apps not
installed, and the floor lets it: never `~`, `~/Library` or what is directly in
them, nothing outside `~`, your `/var/folders` entry and your own entries of
`/tmp`, never a git repository or what git tracks, never through a symlink,
onto another volume or into another user's file
([ADR 0001](docs/adr/0001-safety-from-confirmed-rules-and-a-fixed-floor.md)).

## Install

```sh
brew install sunfmin/tap/diskreap
gh auth login        # once: the Rules live in a gist of yours
diskreap doctor
```

**For an AI agent**: a skill that sends an agent to `diskreap help all` installs
with:

```sh
npx skills add sunfmin/diskreap
```

macOS only, Apache-2.0 ([ADR 0002](docs/adr/0002-macos-only-and-pure-crates-checked-by-flux.md)).

## Developing

One director coordinates the work with `ringmaster` in one directory on one
branch. To bring in a second agent, the director runs `ringmaster start`
from their Rex pane. Keep work for later in a GitHub issue.

The director runs `./gate.sh` once on the combined changes and pushes the
default branch (`main`) directly when it passes. The gate uses the rustup
nightly that `./verify.sh --toolchain` prints. It also needs these tools.

- Flux, from Homebrew: `brew install sunfmin/tap/flux-toolchain`, which brings
  its own fixpoint and z3; Cargo.toml pins the Flux crates at the revision it
  was built from
- cargo-nextest: `cargo install cargo-nextest --locked`
- sendoff 0.1.0 or newer (`brew install sunfmin/tap/sendoff`). Its offline
  `sendoff check` needs rustup's stable `aarch64-apple-darwin` and
  `x86_64-apple-darwin` targets.

`./verify.sh` names what to install or pin when the toolchain is missing or
Cargo.toml pins another Flux, and checks every crate whose Cargo.toml has
`[package.metadata.flux]`. Terms are in [GLOSSARY.md](GLOSSARY.md), decisions
in [docs/adr](docs/adr). Tests run the real binary with the programs it calls
stood in for by `crates/cli/examples/standin.rs`, and set the `DISKREAP_*`
variables a debug build reads (`crates/cli/tests/common/mod.rs`); a release
build reads none of them.

## Releases

The tap's `diskreap-vX.Y.Z` release holds the signed and notarized universal macOS binary.
Earlier archives stay on this repository's releases ([ADR 0006](docs/adr/0006-sendoff-releases-diskreap.md)).

Only when the owner asks for a release, run `sendoff plan diskreap`.
Review the commits, version and any refusals, then run `sendoff run <plan id>`.
