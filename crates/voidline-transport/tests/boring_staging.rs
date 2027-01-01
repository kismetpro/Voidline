#[path = "../../../third_party/boring-sys-4.22.0/build/staging.rs"]
mod staging;

use std::fs::{File, TryLockError};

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
