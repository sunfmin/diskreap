//! What every command reads from the environment first: the places a glob's
//! variables stand for, the clock, and who and where the user is.

use std::os::unix::fs::MetadataExt;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use diskreap_rules::Places;

pub struct World {
    pub places: Places,
    /// Seconds since 1970.
    pub now: i64,
    /// The user: the owner of the home directory.
    pub uid: u32,
    /// The volume the home directory is on.
    pub dev: u64,
}

pub fn read() -> Result<World> {
    read_with(|name| std::env::var(name).ok())
}

/// [`read`], each environment variable being what `var` says.
fn read_with(var: impl Fn(&str) -> Option<String>) -> Result<World> {
    let home = var("HOME")
        .ok_or_else(|| anyhow!("HOME is not set: run diskreap from the user's login shell"))?;
    let tmpdir = var("TMPDIR").ok_or_else(|| {
        anyhow!("TMPDIR is not set: run diskreap from the user's login shell, or `TMPDIR=$(getconf DARWIN_USER_TEMP_DIR) diskreap …`")
    })?;
    // The real paths: `/var` is a link to `/private/var`, and a Match is
    // found by its real path.
    let home = std::fs::canonicalize(&home)
        .with_context(|| format!("the home directory {home} cannot be read"))?;
    let tmpdir = std::fs::canonicalize(&tmpdir)
        .with_context(|| format!("the temporary directory {tmpdir} cannot be read"))?;
    let meta = std::fs::metadata(&home)?;
    let now = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
    let now = i64::try_from(now).unwrap_or(i64::MAX);
    // Tests move the clock forward: a file's status-change time cannot be set
    // back. Only a debug build reads it; a release cannot be told the time.
    #[cfg(debug_assertions)]
    let now = var("DISKREAP_NOW").and_then(|n| n.parse().ok()).unwrap_or(now);
    let places = Places::new(&home.to_string_lossy(), &tmpdir.to_string_lossy());
    // Tests stand a directory of their own in for /private/tmp, which every
    // user shares. Only a debug build reads it.
    #[cfg(debug_assertions)]
    let places = match var("DISKREAP_SHARED_TMP") {
        Some(dir) => {
            let shared_tmp = std::fs::canonicalize(&dir)?.to_string_lossy().into_owned();
            Places { shared_tmp, ..places }
        }
        None => places,
    };
    Ok(World { places, now, uid: meta.uid(), dev: meta.dev() })
}

#[test]
fn a_variable_that_is_not_set_is_named_with_its_fix() {
    let fault = |set: &[&str]| {
        let var = |name: &str| set.contains(&name).then(|| "/".to_string());
        read_with(var).err().map(|e| e.to_string()).unwrap_or_default()
    };
    let home = fault(&["TMPDIR"]);
    assert!(home.starts_with("HOME is not set: run diskreap from"), "{home}");
    let tmpdir = fault(&["HOME"]);
    assert!(tmpdir.starts_with("TMPDIR is not set: "), "{tmpdir}");
    assert!(tmpdir.contains("`TMPDIR=$(getconf DARWIN_USER_TEMP_DIR) diskreap …`"), "{tmpdir}");
    assert_eq!(fault(&["HOME", "TMPDIR"]), "");
}
