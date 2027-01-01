#[path = "../../../third_party/boring-sys-4.22.0/build/staging.rs"]
mod staging;

use std::fs::{self, File, TryLockError};

#[test]
fn only_one_build_can_modify_the_same_native_output() {
    let output = tempfile::tempdir().unwrap();
    let owner = staging::lock_output(output.path()).unwrap();
    let other = File::options()
        .read(true)
        .write(true)
        .open(output.path().join(".patch_lock"))
        .unwrap();
    assert!(matches!(other.try_lock(), Err(TryLockError::WouldBlock)));
    drop(owner);
    other.try_lock().unwrap();
}

#[test]
fn rebuild_replaces_patched_headers_without_copying_git_metadata() {
    let root = tempfile::tempdir().unwrap();
    let source = root.path().join("source");
    let output = root.path().join("output");
    fs::create_dir_all(source.join("include")).unwrap();
    fs::write(source.join(".git"), "gitdir: ../metadata").unwrap();
    fs::write(source.join("include/local.h"), b"upstream").unwrap();
    staging::replace_sources(&source, &output).unwrap();
    assert!(!output.join(".git").exists());

    fs::remove_file(source.join(".git")).unwrap();
    fs::create_dir(source.join(".git")).unwrap();
    fs::write(output.join("include/local.h"), b"patched").unwrap();
    fs::write(output.join("stale.h"), b"stale").unwrap();
    staging::replace_sources(&source, &output).unwrap();
    assert!(!output.join(".git").exists());
    assert!(!output.join("stale.h").exists());
    let header = fs::read(output.join("include/local.h")).unwrap();
    assert_eq!(header, b"upstream");
}

#[cfg(unix)]
#[test]
fn source_symlinks_are_not_followed() {
    let root = tempfile::tempdir().unwrap();
    let source = root.path().join("source");
    fs::create_dir(&source).unwrap();
    std::os::unix::fs::symlink(root.path(), source.join("loop")).unwrap();
    let error = staging::replace_sources(&source, &root.path().join("output")).unwrap_err();
    assert_eq!(error.kind(), std::io::ErrorKind::InvalidData);
}
