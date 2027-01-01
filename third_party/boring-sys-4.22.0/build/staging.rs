use std::fs::{File, OpenOptions};
use std::io;
use std::path::Path;

pub(super) fn lock_output(output: &Path) -> io::Result<File> {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(output.join(".patch_lock"))?;
    file.lock()?;
    Ok(file)
}
