//! Walking a directory tree on several threads: stat-ing is what a walk
//! waits on, and the disk answers many at once.

use std::fs::DirEntry;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Condvar, Mutex};

/// How many threads a walk uses.
pub fn threads() -> usize {
    std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).clamp(2, 8)
}

/// Calls `visit` with every entry under `root` (not `root` itself), on several
/// threads at once. `visit` answers whether to go into the entry when it is a
/// directory (a symlink is not one). Reading an entry's metadata is `visit`'s
/// to do, and only when it needs it: the type comes with the listing, and a
/// stat of every file is most of a walk's time.
/// `unreadable` is called for a directory that cannot be listed. The walk
/// ends early once `stop` is set.
pub fn walk<V, U>(root: &Path, stop: &AtomicBool, visit: V, unreadable: U)
where
    V: Fn(&Path, &DirEntry) -> bool + Sync,
    U: Fn(&Path) + Sync,
{
    walk_with(root, stop, visit, unreadable, |dir| std::fs::read_dir(dir))
}

fn walk_with<I>(
    root: &Path,
    stop: &AtomicBool,
    visit: impl Fn(&Path, &DirEntry) -> bool + Sync,
    unreadable: impl Fn(&Path) + Sync,
    list: impl Fn(&Path) -> io::Result<I> + Sync,
) where
    I: Iterator<Item = io::Result<DirEntry>>,
{
    // The directories still to list, and how many threads are listing one.
    let queue = Mutex::new((vec![root.to_path_buf()], 0usize));
    let changed = Condvar::new();
    std::thread::scope(|scope| {
        for _ in 0..threads() {
            scope.spawn(|| {
                loop {
                    let dir = {
                        let mut q = queue.lock().unwrap();
                        loop {
                            if stop.load(Ordering::Relaxed) {
                                changed.notify_all();
                                return;
                            }
                            if let Some(dir) = q.0.pop() {
                                q.1 += 1;
                                break dir;
                            }
                            if q.1 == 0 {
                                changed.notify_all();
                                return;
                            }
                            q = changed.wait(q).unwrap();
                        }
                    };
                    let mut found: Vec<PathBuf> = Vec::new();
                    match list(&dir) {
                        Ok(entries) => {
                            for entry in entries {
                                if stop.load(Ordering::Relaxed) {
                                    break;
                                }
                                let Ok(entry) = entry else {
                                    unreadable(&dir);
                                    continue;
                                };
                                let path = entry.path();
                                let Ok(kind) = entry.file_type() else {
                                    unreadable(&path);
                                    continue;
                                };
                                if visit(&path, &entry) && kind.is_dir() {
                                    found.push(path);
                                }
                            }
                        }
                        Err(_) => unreadable(&dir),
                    }
                    let mut q = queue.lock().unwrap();
                    q.0.extend(found);
                    q.1 -= 1;
                    changed.notify_all();
                }
            });
        }
    });
}

#[test]
fn a_walk_uses_more_than_one_thread() {
    assert!(threads() > 1);
}

#[test]
fn a_failed_entry_reports_its_directory_and_the_walk_continues() {
    let root = tempfile::tempdir().unwrap();
    let file = root.path().join("next");
    std::fs::write(&file, []).unwrap();
    let seen = Mutex::new(Vec::new());
    walk_with(
        root.path(),
        &AtomicBool::new(false),
        |path, _| {
            seen.lock().unwrap().push(("visited", path.to_owned()));
            false
        },
        |dir| seen.lock().unwrap().push(("unreadable", dir.to_owned())),
        |dir| Ok(std::iter::once(Err(io::Error::other("bad entry"))).chain(std::fs::read_dir(dir)?)),
    );
    assert_eq!(
        seen.into_inner().unwrap(),
        [("unreadable", root.path().to_owned()), ("visited", file)]
    );
}
