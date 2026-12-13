//! The API the iOS app calls (UniFFI generates the Swift side). Small and high level: documents,
//! layers and params travel as JSON in the engine's own serde format (`DocumentState`,
//! `LayerNode`, `Params`); pixels as 8-bit sRGB RGBA.
//!
//! All GPU work runs on one engine thread (`on_gpu`), like the desktop's render worker: wgpu's
//! texture pool is per thread, and one thread keeps renders in order.
//! No panic may cross into Swift: every call runs inside `guard`, which turns a panic into
//! `EngineError::Panic` and writes it to `effector.log`.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::PathBuf;
use std::sync::mpsc;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Instant;

use serde_json::{Value, json};

use crate::gpu::T;
use crate::imageio::SourceImage;
use crate::model::{BlendMode, CANVAS_RATIOS, CropRect, DocumentState, LayerNode, ParamKind, Params};
use crate::renderer::{Extras, Renderer};

// MARK: - Errors and the engine thread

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

type Job = Box<dyn FnOnce() + Send>;

fn gpu_thread() -> &'static Mutex<mpsc::Sender<Job>> {
    static T: OnceLock<Mutex<mpsc::Sender<Job>>> = OnceLock::new();
    T.get_or_init(|| {
        let (tx, rx) = mpsc::channel::<Job>();
        std::thread::Builder::new()
            .name("effector-gpu".into())
            .stack_size(8 << 20)
            .spawn(move || {
                for job in rx {
                    job();
                }
            })
            .expect("engine thread");
        Mutex::new(tx)
    })
}

/// Runs `f` on the engine thread and waits for it (panics are caught there).
fn on_gpu<R: Send + 'static>(what: &'static str, f: impl FnOnce() -> Result<R, EngineError> + Send + 'static) -> Result<R, EngineError> {
    let (tx, rx) = mpsc::sync_channel(1);
    let job: Job = Box::new(move || {
        let _ = tx.send(guard(what, f));
    });
    gpu_thread().lock().unwrap_or_else(|e| e.into_inner()).send(job).map_err(|_| fail("engine thread stopped"))?;
    rx.recv().map_err(|_| fail("engine thread stopped"))?
}

fn to_json<S: serde::Serialize>(v: &S) -> Result<String, EngineError> { serde_json::to_string(v).map_err(|e| fail(e.to_string())) }

// MARK: - Engine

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
    crate::settings::set_dirs(PathBuf::from(support_dir), PathBuf::from(assets_dir));
    on_gpu("engine_init", || {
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
    on_gpu("engine_warm_up", || {
        let t0 = Instant::now();
        crate::gpu::gpu().warm_up();
        Ok(t0.elapsed().as_secs_f64() * 1000.0)
    })
}

// MARK: - Catalog: effects, looks, blend modes, canvas, textures

fn kind_json(k: &ParamKind) -> Option<Value> {
    let options = |o: &[crate::model::ChoiceOption]| -> Value {
        o.iter().map(|c| json!({"id": c.id, "label": c.label, "group": c.group})).collect()
    };
    Some(match k {
        ParamKind::Slider { min, max, def, step, unit, curve } => json!({"type": "slider", "min": min, "max": max, "def": def, "step": step, "unit": unit, "curve": curve}),
        ParamKind::Toggle(d) => json!({"type": "toggle", "def": d}),
        ParamKind::Choice(o, d) => json!({"type": "choice", "options": options(o), "def": d}),
        ParamKind::Segmented(o, d) => json!({"type": "segmented", "options": options(o), "def": d}),
        ParamKind::Color(c) => json!({"type": "color", "def": serde_json::to_value(c).ok()?}),
        ParamKind::Curves => json!({"type": "curves"}),
        ParamKind::Gradient(g) => json!({"type": "gradient", "def": serde_json::to_value(g).ok()?}),
        ParamKind::Palette(p) => json!({"type": "palette", "def": serde_json::to_value(p).ok()?}),
        ParamKind::Text(d) => json!({"type": "text", "def": d}),
        ParamKind::Image(r) => json!({"type": "image", "def": r.id}),
        ParamKind::Seed => json!({"type": "seed"}),
        ParamKind::Wheel(prefix) => json!({"type": "wheel", "prefix": prefix}),
        ParamKind::WheelRow(prefixes) => json!({"type": "wheelRow", "prefixes": prefixes}),
        // outside v1 (LUT files, Lightroom presets)
        ParamKind::Lut | ParamKind::LrPreset => return None,
    })
}

/// Everything the app shows about effects, as JSON:
/// `{categories: [{id, label, symbol}], effects: [{id, name, category, symbol, summary, params, looks}],
///   blendModes: [{id, label}], canvasRatios: [{id, label, w, h, group}]}`.
/// Hidden effects (kept for old projects and used by some factory presets) come with `hidden: true`:
/// the app leaves them out of its effect list but shows their settings inside a preset.
#[uniffi::export]
pub fn engine_catalog_json() -> Result<String, EngineError> {
    guard("engine_catalog_json", || {
        use crate::effects::{Category, all};
        let cat_id = |c: Category| format!("{c:?}").to_lowercase();
        let categories: Vec<Value> = Category::ALL.iter().map(|c| json!({"id": cat_id(*c), "label": c.label(), "symbol": c.symbol()})).collect();
        let effects: Vec<Value> = all()
            .iter()
            .map(|e| {
                let params: Vec<Value> = e
                    .params
                    .iter()
                    .filter_map(|d| {
                        let kind = kind_json(&d.kind)?;
                        Some(json!({"key": d.key, "label": d.label, "section": d.section, "sectionSwitch": d.is_section_switch, "kind": kind}))
                    })
                    .collect();
                let looks: Vec<Value> = e.looks.iter().map(|l| json!({"id": l.id, "name": l.name, "group": l.group})).collect();
                json!({"id": e.id, "name": e.name, "category": cat_id(e.category), "symbol": e.symbol, "summary": e.summary,
                       "defaultBlend": e.default_blend, "params": params, "looks": looks, "hidden": e.hidden})
            })
            .collect();
        let blends: Vec<Value> = BlendMode::MENU_ORDER.iter().map(|b| json!({"id": b, "label": b.label()})).collect();
        let ratios: Vec<Value> = CANVAS_RATIOS.iter().map(|r| json!({"id": r.id, "label": r.label, "w": r.w, "h": r.h, "group": r.group})).collect();
        to_json(&json!({"categories": categories, "effects": effects, "blendModes": blends, "canvasRatios": ratios}))
    })
}

/// Keys of the params of `effect_id` that are visible with these values (`params_json`: `Params`).
#[uniffi::export]
pub fn visible_params(effect_id: String, params_json: String) -> Result<Vec<String>, EngineError> {
    guard("visible_params", || {
        let e = crate::effects::effect(&effect_id).ok_or_else(|| fail(format!("unknown effect {effect_id}")))?;
        let p: Params = serde_json::from_str(&params_json).map_err(|e| fail(format!("params: {e}")))?;
        Ok(e.params.iter().filter(|d| d.is_visible(&p)).map(|d| d.key.clone()).collect())
    })
}

/// A new layer of `effect_id` with its default params and blend mode (`LayerNode` JSON).
#[uniffi::export]
pub fn new_layer_json(effect_id: String) -> Result<String, EngineError> {
    guard("new_layer_json", || {
        let e = crate::effects::effect(&effect_id).ok_or_else(|| fail(format!("unknown effect {effect_id}")))?;
        let mut n = LayerNode::effect(&effect_id, None, None);
        n.blend = e.default_blend;
        to_json(&n)
    })
}

/// `layer_json` with the look applied (defaults + the look's values, seed kept), like the desktop.
#[uniffi::export]
pub fn apply_look_json(layer_json: String, look_id: String) -> Result<String, EngineError> {
    guard("apply_look_json", || {
        let mut n: LayerNode = serde_json::from_str(&layer_json).map_err(|e| fail(format!("layer: {e}")))?;
        let e = crate::effects::effect(&n.effect_id).ok_or_else(|| fail("unknown effect"))?;
        let look = e.looks.iter().find(|l| l.id == look_id).ok_or_else(|| fail("unknown look"))?;
        let mut p = LayerNode::effect(&n.effect_id, None, None).params;
        for (k, v) in &look.values {
            p.set(k, v.clone());
        }
        if let Some(seed) = n.params.get("seed") {
            p.set("seed", seed.clone());
        }
        p.set("_look", crate::model::ParamValue::Text(look.id.clone()));
        n.params = p;
        to_json(&n)
    })
}

/// The built-in textures (Image Overlay), as the manifest's categories JSON.
#[uniffi::export]
pub fn textures_json() -> Result<String, EngineError> { guard("textures_json", || to_json(&*crate::textures::library())) }

// MARK: - Presets

#[derive(uniffi::Record)]
pub struct PresetInfo {
    pub id: String,
    pub name: String,
    pub category: String,
    pub is_factory: bool,
    /// `DocumentState` JSON with only this preset's layers (renders its thumbnail).
    pub document_json: String,
    /// The group of layers to put on top of a stack when the preset is applied (`LayerNode` JSON,
    /// new ids each call), as the desktop does.
    pub group_json: String,
}

fn preset_info(p: &crate::presets::Preset) -> Result<PresetInfo, EngineError> {
    let doc = DocumentState { layers: p.layers.clone(), ..Default::default() };
    let mut g = LayerNode::group(&p.display_name(), p.layers.iter().map(|l| l.reidentified()).collect());
    g.expanded = false;
    Ok(PresetInfo {
        id: p.id.to_string(),
        name: p.display_name(),
        category: p.category.clone().unwrap_or_default(),
        is_factory: p.is_factory,
        document_json: to_json(&doc)?,
        group_json: to_json(&g)?,
    })
}

/// The factory presets, in the desktop's order.
#[uniffi::export]
pub fn factory_presets() -> Result<Vec<PresetInfo>, EngineError> {
    guard("factory_presets", || crate::presets::factory().iter().map(preset_info).collect())
}

/// The user's own presets (stored in `<support>/presets.json`, the desktop's format).
#[uniffi::export]
pub fn user_presets() -> Result<Vec<PresetInfo>, EngineError> {
    guard("user_presets", || {
        let v = crate::presets::user().lock().unwrap_or_else(|e| e.into_inner()).clone();
        v.iter().map(preset_info).collect()
    })
}

/// Saves `layers_json` (`[LayerNode]`) as a new preset of the user.
#[uniffi::export]
pub fn save_user_preset(name: String, layers_json: String) -> Result<(), EngineError> {
    guard("save_user_preset", || {
        let layers: Vec<LayerNode> = serde_json::from_str(&layers_json).map_err(|e| fail(format!("layers: {e}")))?;
        crate::presets::add(name.trim(), &layers, None);
        Ok(())
    })
}

#[uniffi::export]
pub fn rename_user_preset(id: String, name: String) -> Result<(), EngineError> {
    guard("rename_user_preset", || {
        crate::presets::rename(uuid::Uuid::parse_str(&id).map_err(|e| fail(e.to_string()))?, name.trim());
        Ok(())
    })
}

#[uniffi::export]
pub fn delete_user_preset(id: String) -> Result<(), EngineError> {
    guard("delete_user_preset", || {
        crate::presets::delete(uuid::Uuid::parse_str(&id).map_err(|e| fail(e.to_string()))?);
        Ok(())
    })
}

// MARK: - Photo sessions

/// A rendered image read back to the CPU: 8-bit straight-alpha RGBA, sRGB.
#[derive(uniffi::Record)]
pub struct Frame {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
    /// Render + read-back time (ms).
    pub render_ms: f64,
}

/// Size of the image kept on the GPU for the screen.
#[derive(uniffi::Record)]
pub struct PreviewInfo {
    pub width: u32,
    pub height: u32,
    /// Size of the original (cropped, no effects, no canvas) shown by "before".
    pub original_width: u32,
    pub original_height: u32,
    pub render_ms: f64,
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

#[derive(Default)]
struct PreviewState {
    renderer: Renderer,
    source: Option<Prepared>,
    result: Option<T>,
    thumb_source: Option<Prepared>,
}

/// One open photo: its pixels, the scaled source on the GPU and the preview renderer (with its
/// per-layer cache), plus the last preview kept on the GPU for `PreviewSurface`.
#[derive(uniffi::Object)]
pub struct PhotoSession {
    src: SourceImage,
    taken: Option<crate::exif::DateTaken>,
    state: Mutex<PreviewState>,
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
            Ok(Arc::new(PhotoSession { src, taken, state: Mutex::new(PreviewState { renderer: Renderer::new(true), ..Default::default() }) }))
        })
    }

    pub fn width(&self) -> u32 { self.src.width as u32 }
    pub fn height(&self) -> u32 { self.src.height as u32 }

    /// Renders `document_json` (long side at most `max_side`) and keeps it on the GPU for the
    /// screen. Unchanged layers come from the cache.
    pub fn render_preview(self: Arc<Self>, document_json: String, max_side: u32) -> Result<PreviewInfo, EngineError> {
        on_gpu("render_preview", move || {
            let doc = parse_doc(&document_json)?;
            let mut st = self.state.lock().unwrap_or_else(|e| e.into_inner());
            let st = &mut *st;
            let tex = self.prepared(&mut st.source, &doc.crop, max_side);
            let t0 = Instant::now();
            let out = self.render_with(&mut st.renderer, &doc, &tex, false);
            crate::gpu::gpu().trim_pool(192 << 20);
            let info = PreviewInfo {
                width: out.w,
                height: out.h,
                original_width: tex.w,
                original_height: tex.h,
                render_ms: t0.elapsed().as_secs_f64() * 1000.0,
            };
            st.result = Some(out);
            Ok(info)
        })
    }

    /// A small render read back to the CPU (preset and gallery thumbnails). Does not touch the
    /// preview's cache.
    pub fn render_thumbnail(self: Arc<Self>, document_json: String, max_side: u32) -> Result<Frame, EngineError> {
        on_gpu("render_thumbnail", move || {
            let doc = parse_doc(&document_json)?;
            let tex = {
                let mut st = self.state.lock().unwrap_or_else(|e| e.into_inner());
                self.prepared(&mut st.thumb_source, &doc.crop, max_side)
            };
            let t0 = Instant::now();
            let out = self.render_with(&mut Renderer::new(false), &doc, &tex, false);
            let rgba = crate::imageio::read_rgba8(&out);
            crate::gpu::gpu().trim_pool(192 << 20);
            Ok(Frame { rgba, width: out.w, height: out.h, render_ms: t0.elapsed().as_secs_f64() * 1000.0 })
        })
    }

    /// Full render for export: the long side at most `max_side` (0 = full size), read back.
    /// Leaves no GPU memory behind.
    pub fn render_export(self: Arc<Self>, document_json: String, max_side: u32) -> Result<Frame, EngineError> {
        on_gpu("render_export", move || {
            let doc = parse_doc(&document_json)?;
            let t0 = Instant::now();
            let tex = self.source_texture(&doc.crop, max_side);
            let out = self.render_with(&mut Renderer::new(false), &doc, &tex, true);
            drop(tex);
            let rgba = crate::imageio::read_rgba8(&out);
            let (w, h) = (out.w, out.h);
            drop(out);
            crate::gpu::gpu().trim_pool(0);
            Ok(Frame { rgba, width: w, height: h, render_ms: t0.elapsed().as_secs_f64() * 1000.0 })
        })
    }

    /// Frees the preview's GPU memory (cache, source, last image): call before a big export or
    /// when the photo is closed.
    pub fn release_gpu(self: Arc<Self>) -> Result<(), EngineError> {
        on_gpu("release_gpu", move || {
            *self.state.lock().unwrap_or_else(|e| e.into_inner()) = PreviewState { renderer: Renderer::new(true), ..Default::default() };
            crate::gpu::gpu().trim_pool(0);
            Ok(())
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

    fn prepared(&self, slot: &mut Option<Prepared>, crop: &CropRect, max_side: u32) -> T {
        if let Some(p) = slot.as_ref().filter(|p| p.crop == *crop && p.max_side == max_side) {
            return p.tex.clone();
        }
        let tex = self.source_texture(crop, max_side);
        *slot = Some(Prepared { crop: *crop, max_side, tex: tex.clone() });
        tex
    }

    fn render_with(&self, r: &mut Renderer, doc: &DocumentState, tex: &T, is_export: bool) -> T {
        let layers = doc.render_layers();
        let mut extras = Extras::for_render(&self.src, &doc.crop, &layers, is_export);
        extras.taken = self.taken;
        let key = crate::worker::content_key(self.src.id, &doc.crop);
        r.render(&layers, tex, key, is_export, doc.active_canvas(), extras)
    }
}

fn parse_doc(json: &str) -> Result<DocumentState, EngineError> { serde_json::from_str(json).map_err(|e| fail(format!("document: {e}"))) }

// MARK: - Showing the preview (CAMetalLayer)

#[derive(uniffi::Record)]
pub struct DrawRect {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

/// Draws a session's preview on the app's `CAMetalLayer` (no read-back).
#[derive(uniffi::Object)]
pub struct PreviewSurface {
    presenter: Arc<Mutex<crate::present::Presenter>>,
}

/// The layer pointer as a number, so it can be sent to the engine thread.
struct LayerPtr(u64);

#[uniffi::export]
impl PreviewSurface {
    /// `layer` is the address of a `CAMetalLayer` that lives as long as this object.
    #[uniffi::constructor]
    pub fn new(layer: u64, width: u32, height: u32) -> Result<Arc<PreviewSurface>, EngineError> {
        let ptr = LayerPtr(layer);
        on_gpu("PreviewSurface::new", move || {
            if ptr.0 == 0 {
                return Err(fail("no layer"));
            }
            // SAFETY: the app passes a live CAMetalLayer and keeps it while this object exists.
            let p = unsafe { crate::present::Presenter::new(ptr.0 as *mut std::ffi::c_void, width, height) }.map_err(fail)?;
            Ok(Arc::new(PreviewSurface { presenter: Arc::new(Mutex::new(p)) }))
        })
    }

    pub fn resize(&self, width: u32, height: u32) -> Result<(), EngineError> {
        let p = self.presenter.clone();
        on_gpu("PreviewSurface::resize", move || {
            p.lock().unwrap_or_else(|e| e.into_inner()).resize(width, height);
            Ok(())
        })
    }

    /// Draws the session's last preview (or its original, cropped, when `original`) into `rect`
    /// (layer pixels). With no session, just the background.
    pub fn draw(&self, session: Option<Arc<PhotoSession>>, original: bool, rect: DrawRect) -> Result<(), EngineError> {
        let p = self.presenter.clone();
        on_gpu("PreviewSurface::draw", move || {
            let tex = session.and_then(|s| {
                let st = s.state.lock().unwrap_or_else(|e| e.into_inner());
                if original { st.source.as_ref().map(|p| p.tex.clone()) } else { st.result.clone() }
            });
            p.lock().unwrap_or_else(|e| e.into_inner()).draw(tex.as_ref(), [rect.x, rect.y, rect.width, rect.height], [0.0, 0.0, 0.0]).map_err(fail)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalog_layers_and_looks() {
        let cat: Value = serde_json::from_str(&engine_catalog_json().unwrap()).unwrap();
        let effects = cat["effects"].as_array().unwrap();
        assert!(effects.len() >= 45, "effects: {}", effects.len());
        assert_eq!(cat["blendModes"].as_array().unwrap().len(), 18);
        let mut looks = 0;
        for e in effects {
            let id = e["id"].as_str().unwrap().to_string();
            let layer = new_layer_json(id.clone()).unwrap();
            let n: LayerNode = serde_json::from_str(&layer).unwrap();
            let vis = visible_params(id.clone(), to_json(&n.params).unwrap()).unwrap();
            assert!(!vis.is_empty() || e["params"].as_array().unwrap().is_empty(), "{id}");
            for l in e["looks"].as_array().unwrap() {
                let out = apply_look_json(layer.clone(), l["id"].as_str().unwrap().into()).unwrap();
                let n: LayerNode = serde_json::from_str(&out).unwrap();
                assert_eq!(n.params.text("_look"), l["id"].as_str().unwrap());
                looks += 1;
            }
        }
        assert!(looks > 100, "looks: {looks}");
    }

    #[test]
    fn presets_roundtrip() {
        let f = factory_presets().unwrap();
        assert_eq!(f.len(), 100);
        let g: LayerNode = serde_json::from_str(&f[0].group_json).unwrap();
        assert!(g.is_group && !g.children.is_empty());
        let _: DocumentState = serde_json::from_str(&f[0].document_json).unwrap();
    }
}
