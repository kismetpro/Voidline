use std::path::{Path, PathBuf};

/// Each fixture launches the Engine with a custom config.json in its own directory.
pub fn engine_log_path(directory: &Path) -> PathBuf {
    directory.join("config.json.voidline-data/logs/engine.jsonl")
}
