use std::fs::{self, File, OpenOptions};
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

// The caller holds the output lock. Never overlay a partially removed tree
// with clean sources: it could contain headers patched by the previous build.
pub(super) fn replace_sources(source: &Path, destination: &Path) -> io::Result<()> {
    match fs::remove_dir_all(destination) {
        Ok(()) => {}
        Err(error) if error.kind() == io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    copy_tree(source, destination)
}

fn copy_tree(source: &Path, destination: &Path) -> io::Result<()> {
    fs::create_dir(destination)?;
    for entry in fs::read_dir(source)? {
        let entry = entry?;
        let name = entry.file_name();
        // A submodule has a .git file, a standalone checkout a directory.
        if name == ".git" {
            continue;
        }
        let target = destination.join(name);
        let kind = entry.file_type()?;
        if kind.is_dir() {
            copy_tree(&entry.path(), &target)?;
        } else if kind.is_file() {
            fs::copy(entry.path(), target)?;
        } else {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("unsupported source: {}", entry.path().display()),
            ));
        }
    }
    Ok(())
}
