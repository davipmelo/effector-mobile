//! The API the iOS app calls (UniFFI generates the Swift side). Small and high level: the document
//! travels as JSON (`DocumentState`), pixels as 8-bit sRGB RGBA.
//! No panic may cross into Swift: every call runs inside `guard`, which turns a panic into
//! `EngineError::Panic` and writes it to `effector.log`.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Instant;

use crate::gpu::T;
use crate::imageio::SourceImage;
use crate::model::{CropRect, DocumentState};
use crate::renderer::{Extras, Renderer};

#[derive(Debug, uniffi::Error)]
pub enum EngineError {
    Failed { msg: String },
    Panic { msg: String },
}

impl std::fmt::Display for EngineError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EngineError::Failed { msg } => write!(f, "{msg}"),
            EngineError::Panic { msg } => write!(f, "internal error: {msg}"),
        }
    }
}

impl std::error::Error for EngineError {}

fn fail(msg: impl Into<String>) -> EngineError { EngineError::Failed { msg: msg.into() } }

fn guard<R>(what: &str, f: impl FnOnce() -> Result<R, EngineError>) -> Result<R, EngineError> {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Err(e)) => {
            crate::settings::log_error(&format!("{what}: {e}"));
            Err(e)
        }
        Ok(ok) => ok,
        Err(p) => {
            let msg = p.downcast_ref::<&str>().map(|s| s.to_string()).or_else(|| p.downcast_ref::<String>().cloned()).unwrap_or_else(|| "panic".into());
            crate::settings::log_error(&format!("{what}: panic: {msg}"));
            Err(EngineError::Panic { msg })
        }
    }
}

#[derive(uniffi::Record)]
pub struct EngineInfo {
    pub adapter: String,
    pub max_texture_side: u32,
    pub f32_filterable: bool,
    pub kernels: u32,
    /// Time to create the GPU device.
    pub init_ms: f64,
}

/// Starts the engine: folders (data, read-only assets) and the GPU (Metal).
#[uniffi::export]
pub fn engine_init(support_dir: String, assets_dir: String) -> Result<EngineInfo, EngineError> {
    guard("engine_init", || {
        crate::settings::set_dirs(PathBuf::from(support_dir), PathBuf::from(assets_dir));
        let t0 = Instant::now();
        crate::gpu::init_headless().map_err(fail)?;
        let g = crate::gpu::gpu();
        Ok(EngineInfo {
            adapter: crate::gpu::adapter_name(),
            max_texture_side: g.max_dim,
            f32_filterable: g.f32_filterable,
            kernels: crate::gpu::kernel_names().len() as u32,
            init_ms: t0.elapsed().as_secs_f64() * 1000.0,
        })
    })
}

/// Compiles every GPU kernel now (instead of on first use). Returns the time in ms.
#[uniffi::export]
pub fn engine_warm_up() -> Result<f64, EngineError> {
    guard("engine_warm_up", || {
        let t0 = Instant::now();
        crate::gpu::gpu().warm_up();
        Ok(t0.elapsed().as_secs_f64() * 1000.0)
    })
}

#[derive(uniffi::Record)]
pub struct PresetInfo {
    pub name: String,
    pub category: String,
    /// `DocumentState` JSON with only this preset's layers.
    pub document_json: String,
}

/// The factory presets, in the desktop's order.
#[uniffi::export]
pub fn factory_presets() -> Result<Vec<PresetInfo>, EngineError> {
    guard("factory_presets", || {
        crate::presets::factory()
            .iter()
            .map(|p| {
                let doc = DocumentState { layers: p.layers.clone(), ..Default::default() };
                Ok(PresetInfo {
                    name: p.name.clone(),
                    category: p.category.clone().unwrap_or_default(),
                    document_json: serde_json::to_string(&doc).map_err(|e| fail(e.to_string()))?,
                })
            })
            .collect()
    })
}

/// A rendered image: 8-bit straight-alpha RGBA, sRGB.
#[derive(uniffi::Record)]
pub struct Frame {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
    /// GPU render time (ms).
    pub render_ms: f64,
    /// Read-back to RGBA8 (ms).
    pub readback_ms: f64,
}

/// Capture date for date-stamp effects.
#[derive(uniffi::Record)]
pub struct CaptureDate {
    pub year: i32,
    pub month: u32,
    pub day: u32,
    pub hour: u32,
    pub minute: u32,
    pub second: u32,
}

struct Prepared {
    crop: CropRect,
    max_side: u32,
    tex: T,
}

/// One open photo: its pixels, the scaled source texture and the preview renderer (with its
/// per-layer cache). Calls on one session are serialised.
#[derive(uniffi::Object)]
pub struct PhotoSession {
    src: SourceImage,
    taken: Option<crate::exif::DateTaken>,
    preview: Mutex<(Renderer, Option<Prepared>)>,
}

#[uniffi::export]
impl PhotoSession {
    /// `rgba` is the photo decoded by iOS: 8-bit RGBA, sRGB, orientation applied.
    #[uniffi::constructor]
    pub fn new(rgba: Vec<u8>, width: u32, height: u32, taken: Option<CaptureDate>) -> Result<Arc<PhotoSession>, EngineError> {
        guard("PhotoSession::new", || {
            let (w, h) = (width as usize, height as usize);
            if w == 0 || h == 0 || rgba.len() != w * h * 4 {
                return Err(fail(format!("bad image: {w}x{h}, {} bytes", rgba.len())));
            }
            let src = crate::imageio::from_rgba8(rgba, w, h, "photo");
            let taken = taken.map(|d| crate::exif::DateTaken { year: d.year, month: d.month, day: d.day, hour: d.hour, minute: d.minute, second: d.second });
            Ok(Arc::new(PhotoSession { src, taken, preview: Mutex::new((Renderer::new(true), None)) }))
        })
    }

    pub fn width(&self) -> u32 { self.src.width as u32 }
    pub fn height(&self) -> u32 { self.src.height as u32 }

    /// Preview of `document_json` with the long side at most `max_side` (cached per layer).
    pub fn render_preview(&self, document_json: String, max_side: u32) -> Result<Frame, EngineError> {
        guard("render_preview", || {
            let doc = parse_doc(&document_json)?;
            let mut guard = self.preview.lock().unwrap_or_else(|e| e.into_inner());
            let (renderer, prepared) = &mut *guard;
            let reuse = prepared.as_ref().is_some_and(|p| p.crop == doc.crop && p.max_side == max_side);
            if !reuse {
                *prepared = Some(Prepared { crop: doc.crop, max_side, tex: self.source_texture(&doc.crop, max_side) });
            }
            let tex = prepared.as_ref().map(|p| p.tex.clone()).ok_or_else(|| fail("no source"))?;
            Ok(self.render_with(renderer, &doc, &tex, false))
        })
    }

    /// Full render for export: the long side at most `max_side` (0 = original size), no cache.
    pub fn render_export(&self, document_json: String, max_side: u32) -> Result<Frame, EngineError> {
        guard("render_export", || {
            let doc = parse_doc(&document_json)?;
            let tex = self.source_texture(&doc.crop, max_side);
            let mut r = Renderer::new(false);
            Ok(self.render_with(&mut r, &doc, &tex, true))
        })
    }
}

impl PhotoSession {
    /// The cropped photo as a GPU texture, scaled so its long side is at most `max_side` (never up).
    fn source_texture(&self, crop: &CropRect, max_side: u32) -> T {
        let (cw, ch) = self.src.cropped_size(crop);
        let long = cw.max(ch).max(1) as f64;
        let scale = if max_side == 0 { 1.0 } else { (max_side as f64 / long).min(1.0) };
        self.src.make_texture(crop, scale)
    }

    fn render_with(&self, r: &mut Renderer, doc: &DocumentState, tex: &T, is_export: bool) -> Frame {
        let layers = doc.render_layers();
        let mut extras = Extras::for_render(&self.src, &doc.crop, &layers, is_export);
        extras.taken = self.taken;
        let key = crate::worker::content_key(self.src.id, &doc.crop);
        let t0 = Instant::now();
        let out = r.render(&layers, tex, key, is_export, doc.active_canvas(), extras);
        // the GPU works asynchronously: wait for it so the two times are separate
        let _ = crate::gpu::gpu().device.poll(wgpu::PollType::wait_indefinitely());
        let render_ms = t0.elapsed().as_secs_f64() * 1000.0;
        let t1 = Instant::now();
        let rgba = crate::imageio::read_rgba8(&out);
        let readback_ms = t1.elapsed().as_secs_f64() * 1000.0;
        Frame { rgba, width: out.width() as u32, height: out.height() as u32, render_ms, readback_ms }
    }
}

fn parse_doc(json: &str) -> Result<DocumentState, EngineError> { serde_json::from_str(json).map_err(|e| fail(format!("document: {e}"))) }
