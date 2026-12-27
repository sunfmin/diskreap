# sendoff coordinates diskreap releases

The old tag workflow uploaded separate Mac archives without Developer ID
signatures. The tap holds the signing and notarization credentials. Removing
the tag workflow leaves one publisher for each version.

Only when the owner asks for a release, run `sendoff plan diskreap`.
Review the proposed version, commits and refusals, then run
`sendoff run <plan id>`. Resume an interrupted run with the same id.

sendoff updates `Cargo.toml` and `Cargo.lock`, checks the gate, pushes the
tag and dispatches the tap's workflow. Both the gate's offline `sendoff check`
and the tap run `packaging/release.sh build vX.Y.Z OUT` to build a universal
macOS binary and a formula template.

The tap signs the binary with Developer ID, notarizes it, publishes the
archive on its [`diskreap-vX.Y.Z` release](https://github.com/sunfmin/homebrew-tap/releases)
and updates the formula. Earlier archives remain on
[this repository's releases](https://github.com/sunfmin/diskreap/releases).
