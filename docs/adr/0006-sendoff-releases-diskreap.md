# sendoff coordinates diskreap releases

Pushing a tag used to start a workflow that uploaded the archives and
updated the tap. Keeping that workflow alongside sendoff's publisher would
let two jobs publish the same version.

Only when the owner asks for a release, run `sendoff plan diskreap`.
Review the proposed version, commits and refusals, then run
`sendoff run <plan id>`. Resume an interrupted run with the same id.

sendoff updates `Cargo.toml` and `Cargo.lock`, checks the gate and pushes
the tag. The tap's workflow hosts its own archives, so diskreap uses
`publish = "self"` to keep the Apple Silicon and Intel archives on
diskreap's GitHub release. `packaging/release.sh` builds the universal
binary offline, then splits it for publication and updates the tap formula.

The existing build has no Developer ID signing step. sendoff 0.1.0 checks
for Developer ID after publication, when someone may already have installed
the release. The publisher checks both slices before uploading anything.
Until the signing requirement is resolved, the build can pass the gate
but publication is blocked.
