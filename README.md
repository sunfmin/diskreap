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

`./gate.sh` decides whether a change may land, run where the change is made;
it names each of its steps. It runs on the rustup nightly `./verify.sh
--toolchain` prints and needs:

- Flux, from Homebrew: `brew install sunfmin/tap/flux-toolchain`, which brings
  its own fixpoint and z3; Cargo.toml pins the Flux crates at the revision it
  was built from
- cargo-nextest: `cargo install cargo-nextest --locked`

`./verify.sh` names what to install or pin when the toolchain is missing or
Cargo.toml pins another Flux, and checks every crate whose Cargo.toml has
`[package.metadata.flux]`. Terms are in [GLOSSARY.md](GLOSSARY.md), decisions
in [docs/adr](docs/adr). Tests run the real binary with the programs it calls
stood in for by `crates/cli/examples/standin.rs`, and set the `DISKREAP_*`
variables a debug build reads (`crates/cli/tests/common/mod.rs`); a release
build reads none of them.

## Cutting a release

factorium cuts each version: its `[cut]` (`factorium.toml`) runs
`packaging/release.sh cut v<version>`. `packaging/release.sh` names every step
of a release and how to cut one by hand; the
[release workflow](.github/workflows/release.yml) says what the pushed tag
builds and publishes, and the secret the tap needs.
