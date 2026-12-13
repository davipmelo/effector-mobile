//! Image Overlay textures. Mobile v1 ships 40 built-in textures inside the app
//! (`<assets>/textures`: `manifest.json`, `<category>/<name>.jpg`, `thumbs/<category>/<name>.jpg`).
//! There is no download and no user image. A built-in id that is not shipped (a Glass texture or
//! one left out of the subset, e.g. in a stack made on the desktop) falls back to `DEFAULT_TEXTURE`.
//! Decoded images are kept on the GPU in a small cache shared by the preview and the export.

use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};

use serde::Deserialize;

use crate::gpu::T;
use crate::model::ImageRef;

/// Built-in texture of a new Image Overlay layer (and the fallback for missing ones).
pub const DEFAULT_TEXTURE: (&str, &str) = ("dust/dust-1", "Dust 1");

#[derive(Clone, Debug, Deserialize, serde::Serialize)]
pub struct Item {
    /// `category/name`
    pub id: String,
    pub name: String,
    pub file: String,
    pub thumb: String,
    #[serde(default)]
    pub w: u32,
    #[serde(default)]
    pub h: u32,
}

#[derive(Clone, Debug, Deserialize, serde::Serialize)]
pub struct Category {
    pub id: String,
    pub name: String,
    pub items: Vec<Item>,
}

#[derive(Deserialize)]
struct Manifest {
    categories: Vec<Category>,
}

pub fn library_dir() -> PathBuf { crate::settings::assets_dir().join("textures") }

/// The shipped library (empty if the manifest is missing).
pub fn library() -> Arc<Vec<Category>> {
    static L: OnceLock<Arc<Vec<Category>>> = OnceLock::new();
    L.get_or_init(|| {
        let m = std::fs::read(library_dir().join("manifest.json")).ok().and_then(|d| serde_json::from_slice::<Manifest>(&d).ok());
        if m.is_none() {
            crate::settings::log_error(&format!("textures: no manifest in {}", library_dir().display()));
        }
        Arc::new(m.map(|m| m.categories).unwrap_or_default())
    })
    .clone()
}

fn find_exact(id: &str) -> Option<Item> { library().iter().flat_map(|c| c.items.iter()).find(|i| i.id == id).cloned() }

/// The shipped texture with this id, or the default one.
pub fn find(id: &str) -> Option<Item> { find_exact(id).or_else(|| find_exact(DEFAULT_TEXTURE.0)) }

pub fn file_of(item: &Item) -> PathBuf { library_dir().join(&item.file) }
pub fn thumb_of(item: &Item) -> PathBuf { library_dir().join(&item.thumb) }

/// Can this image be drawn right now? (Built-ins always can: missing ones use the default.)
pub fn is_available(r: &ImageRef) -> bool { r.data.is_some() || r.builtin_id().and_then(find).is_some() }

// MARK: - Decoding and the GPU cache

pub struct Decoded {
    pub w: usize,
    pub h: usize,
    pub rgba: Vec<u8>,
}

fn decode_bytes(data: &[u8]) -> Option<Decoded> {
    let img = image::load_from_memory(data).ok()?.to_rgba8();
    Some(Decoded { w: img.width() as usize, h: img.height() as usize, rgba: img.into_raw() })
}

/// Pixels of an overlay image (an image embedded in the value, e.g. from the desktop, still works).
pub fn decode(r: &ImageRef) -> Option<Decoded> {
    if let Some(d) = &r.data {
        return decode_bytes(d);
    }
    let item = find(r.builtin_id()?)?;
    decode_bytes(&std::fs::read(file_of(&item)).ok()?)
}

fn gpu_cache() -> &'static Mutex<Vec<(String, T)>> {
    static C: OnceLock<Mutex<Vec<(String, T)>>> = OnceLock::new();
    C.get_or_init(Default::default)
}

/// The image as a GPU texture (rgba8, sRGB values), kept for the next renders.
pub fn texture(r: &ImageRef) -> Option<T> {
    {
        let mut c = gpu_cache().lock().unwrap_or_else(|e| e.into_inner());
        if let Some(i) = c.iter().position(|(id, _)| *id == r.id) {
            let e = c.remove(i);
            let t = e.1.clone();
            c.push(e);
            return Some(t);
        }
    }
    let d = decode(r)?;
    let g = crate::gpu::gpu();
    let (mut w, mut h, mut px) = (d.w, d.h, d.rgba);
    let max = g.max_dim as usize;
    if w > max || h > max {
        let img = image::RgbaImage::from_raw(w as u32, h as u32, px)?;
        let s = max as f64 / w.max(h) as f64;
        let small = image::imageops::thumbnail(&img, ((w as f64 * s) as u32).max(1), ((h as f64 * s) as u32).max(1));
        (w, h, px) = (small.width() as usize, small.height() as usize, small.into_raw());
    }
    let t = g.texture_from_rgba8(&px, w, h);
    let mut c = gpu_cache().lock().unwrap_or_else(|e| e.into_inner());
    c.push((r.id.clone(), t.clone()));
    // a few images at most (~20 MB each on the GPU)
    while c.len() > 4 {
        c.remove(0);
    }
    Some(t)
}
