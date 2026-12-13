//! Mobile: the few app-level settings the engine needs. The iOS app passes its folders in
//! `init` (Application Support for data and the log, the bundle for read-only assets).

use std::path::{Path, PathBuf};
use std::sync::OnceLock;

static SUPPORT: OnceLock<PathBuf> = OnceLock::new();
static ASSETS: OnceLock<PathBuf> = OnceLock::new();

/// Sets the writable data folder and the read-only assets folder (once, at engine start).
pub fn set_dirs(support: PathBuf, assets: PathBuf) {
    let _ = std::fs::create_dir_all(&support);
    let _ = SUPPORT.set(support);
    let _ = ASSETS.set(assets);
}

/// Writable folder for the engine's files (log, user presets, saved swatches).
pub fn support_dir() -> PathBuf {
    if let Some(d) = SUPPORT.get() {
        return d.clone();
    }
    // tests and tools on the Mac
    let d = std::env::var("EFFECTOR_SUPPORT_DIR").map(PathBuf::from).unwrap_or_else(|_| std::env::temp_dir().join("effector-mobile"));
    let _ = std::fs::create_dir_all(&d);
    d
}

/// Read-only assets (`textures/`, …): the app bundle on iOS, the repo's `assets/` on the Mac.
pub fn assets_dir() -> PathBuf {
    if let Some(d) = ASSETS.get() {
        return d.clone();
    }
    std::env::var("EFFECTOR_ASSETS_DIR").map(PathBuf::from).unwrap_or_else(|_| Path::new(env!("CARGO_MANIFEST_DIR")).join("../assets"))
}

/// Appends an error to `effector.log` (and stderr), starting over past 1 MB.
pub fn log_error(msg: &str) {
    use std::io::Write;
    eprintln!("{msg}");
    let path = support_dir().join("effector.log");
    if std::fs::metadata(&path).map(|m| m.len() > 1 << 20).unwrap_or(false) {
        let _ = std::fs::remove_file(&path);
    }
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(&path) {
        let t = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0);
        let _ = writeln!(f, "[{t}] v{} {msg}", env!("CARGO_PKG_VERSION"));
    }
}

pub fn write_atomic(path: &Path, data: &[u8]) {
    let tmp = path.with_extension("tmp~");
    if std::fs::write(&tmp, data).is_ok() {
        let _ = std::fs::rename(&tmp, path);
    }
}

/// Settings the engine reads (the desktop keeps many more).
#[derive(Clone, Debug)]
pub struct Settings {
    pub factory_presets_visible: bool,
}

pub fn get() -> Settings { Settings { factory_presets_visible: true } }
