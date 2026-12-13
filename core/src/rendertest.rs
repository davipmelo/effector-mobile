//! Headless rendering used for automated checks:
//! effector --render-test <image> <outdir> [effect[:key=value,...][+effect...] | presets[=Category]] [--check-neutral] [--full]
//! effector --lint | --dump-params

use std::path::Path;

use crate::effects;
use crate::imageio::{self, Format, SourceImage};
use crate::model::*;
use crate::renderer::Renderer;

pub fn dump_params() {
    for e in effects::all() {
        println!("== {} [{:?}] {}", e.id, e.category, e.name);
        for d in &e.params {
            let k = match &d.kind {
                ParamKind::Slider { min, max, def, unit, .. } => format!("slider {min}…{max} def {def}{unit}"),
                ParamKind::Toggle(def) => format!("toggle def {def}{}", if d.is_section_switch { " (section switch)" } else { "" }),
                ParamKind::Choice(o, def) | ParamKind::Segmented(o, def) => {
                    format!("choice def {def} [{}]", o.iter().map(|x| x.id.as_str()).collect::<Vec<_>>().join(","))
                }
                ParamKind::Color(c) => format!("color def {}", c.to_hex()),
                ParamKind::Gradient(_) => "gradient".into(),
                ParamKind::Palette(_) => "palette".into(),
                ParamKind::Text(t) => format!("text def '{t}'"),
                ParamKind::Curves => "curves".into(),
                ParamKind::Lut => "lut".into(),
                ParamKind::LrPreset => "lrPreset".into(),
                ParamKind::Image(r) => format!("image def {}", r.id),
                ParamKind::Seed => "seed".into(),
                ParamKind::Wheel(p) => format!("wheel {p}"),
                ParamKind::WheelRow(v) => format!("wheels {}", v.join(",")),
            };
            println!("  {}: {k}{}", d.key, d.section.as_ref().map(|s| format!("  §{s}")).unwrap_or_default());
        }
        if !e.looks.is_empty() {
            println!("  looks: {}", e.looks.iter().map(|l| l.id.as_str()).collect::<Vec<_>>().join(", "));
        }
    }
}

pub fn lint() {
    let mut problems: Vec<String> = vec![];
    for e in effects::all() {
        let mut keys = std::collections::HashSet::new();
        for d in &e.params {
            if !keys.insert(d.key.clone()) {
                problems.push(format!("{}: duplicate key {}", e.id, d.key));
            }
            match &d.kind {
                ParamKind::Slider { min, max, def, .. } if def < min || def > max => {
                    problems.push(format!("{}.{}: default {def} outside {min}…{max}", e.id, d.key))
                }
                ParamKind::Choice(o, def) | ParamKind::Segmented(o, def) if !o.iter().any(|x| &x.id == def) => {
                    problems.push(format!("{}.{}: default {def} not an option", e.id, d.key))
                }
                _ => {}
            }
        }
        for l in &e.looks {
            for (k, _) in &l.values {
                if !keys.contains(k) && k != "_look" {
                    problems.push(format!("{} look {}: unknown key {k}", e.id, l.id));
                }
            }
        }
    }
    fn check(nodes: &[LayerNode], w: &str, problems: &mut Vec<String>) {
        for n in nodes {
            if n.is_group {
                check(&n.children, w, problems);
                continue;
            }
            let Some(e) = effects::effect(&n.effect_id) else {
                problems.push(format!("{w}: missing effect {}", n.effect_id));
                continue;
            };
            for k in n.params.values.keys() {
                if k != "_look" && !e.params.iter().any(|d| &d.key == k) {
                    problems.push(format!("{w} / {}: unknown key {k}", e.id));
                }
            }
        }
    }
    for p in crate::presets::factory() {
        check(&p.layers, &format!("preset {}", p.name), &mut problems);
    }
    // every kernel compiles
    for k in crate::gpu::kernel_names() {
        let src = crate::gpu::kernel_source(k).unwrap();
        let mut fe = naga::front::glsl::Frontend::default();
        if let Err(e) = fe.parse(&naga::front::glsl::Options::from(naga::ShaderStage::Compute), &src) {
            problems.push(format!("kernel {k}: {}", e.emit_to_string(&src)));
        }
    }
    println!("{}", if problems.is_empty() { "lint: OK".to_string() } else { problems.join("\n") });
    println!("effects: {}, presets: {}", effects::all().len(), crate::presets::factory().len());
}

fn parse_spec(spec: &str) -> Vec<LayerNode> {
    let mut layers = vec![];
    for part in spec.split('+') {
        let mut it = part.splitn(2, ':');
        let id = it.next().unwrap();
        let mut node = LayerNode::effect(id, None, None);
        if let Some(kvs) = it.next() {
            for kv in kvs.split(',') {
                let mut p = kv.splitn(2, '=');
                let (Some(k), Some(v)) = (p.next(), p.next()) else { continue };
                // look=<id>: start from one of the effect's Looks
                if k == "look" {
                    if let Some(l) = effects::effect(id).and_then(|e| e.looks.iter().find(|l| l.id == v)) {
                        for (lk, lv) in &l.values {
                            node.params.set(lk, lv.clone());
                        }
                    }
                    continue;
                }
                // mask=subject|background|linear|radial|brush[/inv]: limits the layer with a test mask
                if k == "mask" {
                    let parts: Vec<&str> = v.split('/').collect();
                    if let Some(shape) = test_mask_shape(parts[0]) {
                        let m = Mask { id: uuid::Uuid::new_v4(), name: "test".into(), parts: vec![MaskPart::new(shape, MaskMode::Add)] };
                        node.resolved_mask = Some(ResolvedMask { mask: m, invert: parts.contains(&"inv") });
                    }
                    continue;
                }
                let val = if let Ok(d) = v.parse::<f64>() {
                    ParamValue::Number(d)
                } else if v == "true" || v == "false" {
                    ParamValue::Bool(v == "true")
                } else {
                    ParamValue::Choice(v.into())
                };
                node.params.set(k, val);
            }
        }
        layers.insert(0, node);
    }
    layers
}

/// Mask shapes for `mask=<kind>` in render-test specs.
pub fn test_mask_shape(kind: &str) -> Option<MaskShape> {
    Some(match kind {
        "subject" => MaskShape::subject_default(),
        "background" => MaskShape::background_default(),
        "linear" => MaskShape::linear_default(),
        "radial" => MaskShape::radial_default(),
        "luminance" => MaskShape::luminance_default(),
        "brush" => MaskShape::Brush {
            strokes: vec![BrushStroke { erase: false, size: 0.06, feather: 0.6, flow: 0.8, points: (0..=40).map(|i| [0.15 + i as f32 * 0.0175, 0.3 + (i as f32 * 0.25).sin() * 0.15]).collect() }],
        },
        _ => return None,
    })
}

/// `--subject-view <image> <out.png>`: writes the subject matte at render size (dev/test).
pub fn subject_view(args: &[String]) {
    let Some(i) = args.iter().position(|a| a == "--subject-view") else { return };
    crate::gpu::init_headless().expect("gpu");
    let src = SourceImage::load_path(Path::new(&args[i + 1])).expect("image");
    let t0 = std::time::Instant::now();
    let Some(map) = crate::subject::get_blocking(&src) else {
        println!("subject detection unavailable: model at {:?}", crate::subject::model_candidates().iter().map(|c| c.0.clone()).collect::<Vec<_>>());
        return;
    };
    println!("subject {}x{} in {:?}", map.w, map.h, t0.elapsed());
    let tex = src.make_texture(&CropRect::default(), (1200.0 / src.width.max(src.height) as f64).min(1.0));
    let mut ctx = crate::gpu::Ctx::new(1.0, tex.clone(), true);
    ctx.subject_src = Some(crate::subject::SubjectSrc { map, crop: CropRect::default() });
    let d = ctx.subject().unwrap();
    let v = ctx.apply("k_copy", &[&d], &[]);
    ctx.flush();
    let _ = imageio::write(&v, Path::new(&args[i + 2]), imageio::Format::Png, 1.0, false);
}

pub fn run(args: &[String]) {
    let Some(i) = args.iter().position(|a| a == "--render-test") else { return };
    if args.len() < i + 3 {
        println!("usage: --render-test <image> <outdir> [effect[:k=v,...]]");
        return;
    }
    if let Err(e) = crate::gpu::init_headless() {
        println!("error: {e}");
        return;
    }
    let input = Path::new(&args[i + 1]);
    let out_dir = Path::new(&args[i + 2]);
    let _ = std::fs::create_dir_all(out_dir);
    if args.iter().any(|a| a == "--project-roundtrip") {
        project_roundtrip(input, out_dir);
        return;
    }
    let specs: Vec<&String> = args[i + 3..].iter().filter(|a| !a.starts_with("--")).collect();
    let src = match SourceImage::load_path(input) {
        Ok(s) => s,
        Err(e) => {
            println!("error: {e}");
            return;
        }
    };
    if args.iter().any(|a| a == "--parity") {
        parity(&src, &specs);
        return;
    }
    let full = args.iter().any(|a| a == "--full");
    let scale = if args.iter().any(|a| a == "--full2x") {
        2.0
    } else if full {
        1.0
    } else {
        (1200.0 / src.width.max(src.height) as f64).min(1.0)
    };
    let tex = src.make_texture(&CropRect::default(), scale);
    let mut r = Renderer::new(false);
    let list: Vec<String> = if specs.is_empty() { effects::all().iter().map(|e| e.id.to_string()).collect() } else { specs.iter().map(|s| s.to_string()).collect() };
    let mut sheet: Vec<(String, Vec<u8>, usize, usize)> = vec![("original".into(), imageio::read_rgba8(&tex), tex.width(), tex.height())];
    for spec in &list {
        if spec == "presets" || spec.starts_with("presets=") {
            let cat = spec.strip_prefix("presets=").map(|c| c.replace('_', " "));
            for pr in crate::presets::factory() {
                if cat.as_ref().map(|c| pr.category.as_deref() == Some(c.as_str())).unwrap_or(true) {
                    let t0 = std::time::Instant::now();
                    let extras = crate::renderer::Extras::for_render(&src, &CropRect::default(), &pr.layers, true);
                    let out = r.render(&pr.layers, &tex, 0, false, None, extras);
                    println!("ok preset {} {}ms", pr.name, t0.elapsed().as_millis());
                    sheet.push((pr.name.clone(), imageio::read_rgba8(&out), out.width(), out.height()));
                }
            }
            continue;
        }
        // `xmpsteps=<file>`: the preset's layers added one at a time (for tuning the mapping)
        if let Some(f) = spec.strip_prefix("xmpsteps=") {
            let Ok(pr) = crate::lrpreset::read_file(Path::new(f)) else { continue };
            let all = crate::lrpreset::layers(&pr);
            for k in 1..=all.len() {
                let mut v: Vec<_> = all[..k].to_vec();
                v.reverse();
                let extras = crate::renderer::Extras::for_render(&src, &CropRect::default(), &v, true);
                let out = r.render(&v, &tex, 0, false, None, extras);
                let label = format!("+{}", all[k - 1].effect_id);
                println!("ok step {label}");
                sheet.push((label, imageio::read_rgba8(&out), out.width(), out.height()));
            }
            continue;
        }
        // `xmp=<file>`: a Lightroom preset through the LUT & Presets effect; `xmplayers=<file>`: the
        // same preset converted to editable layers (both should look the same)
        let layers = if let Some(f) = spec.strip_prefix("xmp=").or_else(|| spec.strip_prefix("xmplayers=")) {
            let pr = match crate::lrpreset::read_file(Path::new(f)) {
                Ok(p) => p,
                Err(e) => {
                    println!("error: {e}");
                    continue;
                }
            };
            if spec.starts_with("xmplayers=") {
                let mut v = crate::lrpreset::layers(&pr);
                v.reverse();
                v
            } else {
                let mut p = crate::model::Params::default();
                p.set("preset", crate::model::ParamValue::Preset(pr));
                vec![crate::model::LayerNode::effect("lut", None, Some(p))]
            }
        } else {
            parse_spec(spec)
        };
        let t0 = std::time::Instant::now();
        let extras = crate::renderer::Extras::for_render(&src, &CropRect::default(), &layers, true);
        let out = r.render(&layers, &tex, 0, false, None, extras);
        let ms = t0.elapsed().as_millis();
        let rgba8 = imageio::read_rgba8(&out);
        if args.iter().any(|a| a == "--check-neutral") {
            let mut c = crate::gpu::Ctx::new(1.0, out.clone(), true);
            let f = c.read_floats(&out);
            let mut max_diff = 0f32;
            for px in f.chunks(4) {
                max_diff = max_diff.max((px[0] - px[1]).abs()).max((px[1] - px[2]).abs());
            }
            println!("neutral-check {spec}: max channel difference = {max_diff}");
        }
        let spec_name = match spec.split_once('=') {
            Some((k, f)) if k == "xmp" || k == "xmplayers" => format!("{k}-{}", Path::new(f).file_stem().map(|x| x.to_string_lossy().to_string()).unwrap_or_default()),
            _ => spec.clone(),
        };
        let name: String = spec_name.replace(':', "_").replace(',', "_").replace('=', "-").replace('+', "__").chars().take(120).collect();
        let path = out_dir.join(format!("{name}.jpg"));
        if let Ok(b) = imageio::encode(&rgba8, out.width(), out.height(), Format::Jpg, 0.85, false) {
            let _ = std::fs::write(&path, b);
        }
        if !full {
            sheet.push((spec.clone(), rgba8, out.width(), out.height()));
        }
        println!("ok {spec} {ms}ms -> {}", path.display());
    }
    write_sheet(&sheet, &out_dir.join("_sheet.jpg"));
}

/// `--parity`: renders each spec like the app does (preview at ~900 px, then the full-size export
/// of the same image) and prints how far the export, scaled down, is from the preview.
/// "shared" uses the preview/export content key (what the app does), "fresh" renders the export
/// without it (analysis effects such as Blob Tracker redo their work at full size).
fn parity(src: &SourceImage, specs: &[&String]) {
    let crop = CropRect::default();
    let key = crate::worker::content_key(src.id, &crop);
    let ps = (900.0 / src.width.max(src.height) as f64).min(1.0);
    let ptex = src.make_texture(&crop, ps);
    let ftex = src.make_texture(&crop, 1.0);
    for spec in specs {
        let layers = parse_spec(spec);
        let extras = || crate::renderer::Extras::for_render(src, &crop, &layers, true);
        let preview = Renderer::new(false).render(&layers, &ptex, key, false, None, extras());
        let mut diff = |k: u64| {
            let out = Renderer::new(false).render(&layers, &ftex, k, true, None, extras());
            let mut c = crate::gpu::Ctx::new(1.0, out.clone(), true);
            let small = c.resize(&out, preview.width(), preview.height(), false);
            let (a, b) = (c.read_floats(&preview), c.read_floats(&small));
            let n = (a.len() / 4).max(1) as f32;
            let mean = a.chunks(4).zip(b.chunks(4)).map(|(x, y)| ((x[0] - y[0]).abs() + (x[1] - y[1]).abs() + (x[2] - y[2]).abs()) / 3.0).sum::<f32>() / n;
            let big = a.chunks(4).zip(b.chunks(4)).filter(|(x, y)| (x[0] - y[0]).abs() + (x[1] - y[1]).abs() + (x[2] - y[2]).abs() > 0.3).count() as f32 / n;
            (mean, big)
        };
        let (m1, b1) = diff(key);
        let (m0, b0) = diff(0);
        println!("parity {spec}: shared mean {:.4} far-off {:.3}%   fresh mean {:.4} far-off {:.3}%", m1, b1 * 100.0, m0, b0 * 100.0);
    }
}

/// Contact sheet: grid of results with labels.
fn write_sheet(items: &[(String, Vec<u8>, usize, usize)], path: &Path) {
    let Some(first) = items.first() else { return };
    let cols = items.len().min(4);
    let rows = items.len().div_ceil(cols);
    let cw = 600usize;
    let ch = (cw as f64 * first.3 as f64 / first.2 as f64) as usize;
    let label_h = 26;
    let (w, h) = (cols * cw, rows * (ch + label_h));
    let mut ov = crate::overlay::OverlayCanvas::new(w, h);
    ov.set_fill(Rgba::new(0.12, 0.12, 0.12), 1.0);
    ov.fill_rect(0.0, 0.0, w as f64, h as f64);
    for (i, (name, px, iw, ih)) in items.iter().enumerate() {
        let (c, r) = (i % cols, i / cols);
        let img = image::RgbaImage::from_raw(*iw as u32, *ih as u32, px.clone()).unwrap();
        let small = image::imageops::resize(&img, cw as u32, ch as u32, image::imageops::FilterType::Triangle);
        let pm = tiny_skia::Pixmap::from_vec(
            small.into_raw().chunks(4).flat_map(|p| {
                let a = p[3] as u32;
                [(p[0] as u32 * a / 255) as u8, (p[1] as u32 * a / 255) as u8, (p[2] as u32 * a / 255) as u8, p[3]]
            }).collect(),
            tiny_skia::IntSize::from_wh(cw as u32, ch as u32).unwrap(),
        )
        .unwrap();
        ov.pixmap.draw_pixmap((c * cw) as i32, (r * (ch + label_h)) as i32, pm.as_ref(), &Default::default(), tiny_skia::Transform::identity(), None);
        ov.text(name, (c * cw + 8) as f64, (r * (ch + label_h) + ch + 4) as f64, 15.0, Rgba::WHITE, crate::overlay::Weight::Medium, false, false,
            None, 0.0, None, 1.0, None, 0.0);
    }
    let rgba: Vec<u8> = ov.data().to_vec();
    if let Ok(b) = imageio::encode(&rgba, w, h, Format::Jpg, 0.85, false) {
        let _ = std::fs::write(path, b);
    }
}

/// Saves a photo with a preset stack and a crop in a new album, reopens it and compares the state;
/// also times the import of the photo's previews (1.0).
fn project_roundtrip(input: &Path, out_dir: &Path) {
    let mut st = DocumentState::default();
    st.layers = crate::presets::factory().iter().find(|p| p.category.as_deref() == Some("Tracking & HUD")).unwrap().layers.clone();
    st.crop = CropRect { x: 0.1, y: 0.1, w: 0.8, h: 0.6 };
    st.canvas = Some(CanvasSpec { ratio: "1:1".into(), fill: "blur".into(), ..Default::default() });
    st.rating = 4;
    st.label = "green".into();
    let path = out_dir.join(format!("roundtrip-{}.album", uuid::Uuid::new_v4().simple()));
    let album = match crate::catalog::Album::create(&path) {
        Ok(a) => a,
        Err(e) => {
            println!("roundtrip error: {e}");
            return;
        }
    };
    let t = std::time::Instant::now();
    let ing = crate::ingest::ingest(input);
    println!("ingest: {:?} in {} ms", ing.as_ref().map(|r| (r.meta.clone(), r.preview.dimensions())).map_err(|e| e.clone()), t.elapsed().as_millis());
    let id = uuid::Uuid::new_v4();
    let row = crate::catalog::PhotoRow {
        id,
        path: album.store(input),
        file_name: input.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
        state: serde_json::to_string(&st).unwrap(),
        meta: ing.map(|r| r.meta).unwrap_or_default(),
        ..Default::default()
    };
    album.send(crate::catalog::Op::Photos(vec![row]));
    album.flush();
    drop(album);
    match crate::catalog::Album::open(&path) {
        Ok((a, data)) => {
            let back: DocumentState = serde_json::from_str(&data.photos[0].state).unwrap_or_default();
            println!(
                "roundtrip equal: {} layers: {} path ok: {} album size: {} bytes",
                back == st,
                back.layers.len(),
                a.resolve(&data.photos[0].path) == input,
                std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0)
            );
        }
        Err(e) => println!("roundtrip error: {e}"),
    }
}

/// `--import-bench <folder> [n]`: imports up to n photos of a folder like the Gallery does (all
/// cores) into a temporary album and prints the time per photo.
pub fn import_bench(args: &[String]) {
    let i = args.iter().position(|a| a == "--import-bench").unwrap();
    let Some(dir) = args.get(i + 1) else { return };
    let n: usize = args.get(i + 2).and_then(|s| s.parse().ok()).unwrap_or(100);
    let t = std::time::Instant::now();
    let files: Vec<std::path::PathBuf> = crate::ingest::collect_photos(&[std::path::PathBuf::from(dir)]).into_iter().take(n).collect();
    println!("listed {} files in {} ms", files.len(), t.elapsed().as_millis());
    let root = std::env::temp_dir().join("effector-import-bench");
    let _ = std::fs::remove_dir_all(&root);
    let t = std::time::Instant::now();
    use rayon::prelude::*;
    let pool = rayon::ThreadPoolBuilder::new().num_threads(std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).saturating_sub(1).clamp(2, 6)).build().unwrap();
    let ok: usize = pool.install(|| {
        files
            .par_iter()
            .map(|p| match crate::ingest::ingest(p) {
                Ok(r) => {
                    let id = uuid::Uuid::new_v4();
                    crate::library::write_cache(&root, crate::library::Kind::Preview, id, &r.preview);
                    crate::library::write_cache(&root, crate::library::Kind::Thumb, id, &r.thumb);
                    1
                }
                Err(e) => {
                    println!("{}: {e}", p.display());
                    0
                }
            })
            .sum()
    });
    let ms = t.elapsed().as_millis();
    println!("imported {ok}/{} in {ms} ms = {:.1} ms per photo", files.len(), ms as f64 / files.len().max(1) as f64);
    if let Some(f) = files.first() {
        let t = std::time::Instant::now();
        let j = crate::ingest::cr3_full_jpeg(f);
        println!("cr3 jpeg read: {} ms ({} bytes)", t.elapsed().as_millis(), j.as_ref().map(|j| j.len()).unwrap_or(0));
        let t = std::time::Instant::now();
        let src = rawler::rawsource::RawSource::new(f).unwrap();
        let dec = rawler::get_decoder(&src).unwrap();
        let _md = dec.raw_metadata(&src, &Default::default());
        println!("rawler metadata: {} ms", t.elapsed().as_millis());
        let t = std::time::Instant::now();
        let r = crate::ingest::ingest(f).unwrap();
        println!("one photo alone: {} ms {:?}", t.elapsed().as_millis(), r.meta);
        let t = std::time::Instant::now();
        let d = std::fs::read(f).unwrap();
        let s = SourceImage::load_data(std::sync::Arc::new(d), &f.file_name().unwrap().to_string_lossy());
        println!("full decode (Lab): {} ms ok={}", t.elapsed().as_millis(), s.is_ok());
    }
    let _ = std::fs::remove_dir_all(&root);
}

/// `--fuzz <image> [iterations]`: renders every effect with random / extreme settings through a
/// cached renderer (like the preview worker) and reports panics and GPU validation errors.
pub fn fuzz(args: &[String]) {
    let Some(i) = args.iter().position(|a| a == "--fuzz") else { return };
    if let Err(e) = crate::gpu::init_headless() {
        println!("error: {e}");
        return;
    }
    let Some(path) = args.get(i + 1) else { return };
    let iters: usize = args.get(i + 2).and_then(|s| s.parse().ok()).unwrap_or(4);
    let src = SourceImage::load_path(Path::new(path)).expect("image");
    let mut rng = crate::swatches::SplitMix::new(7);
    let mut failures = 0;
    for it in 0..iters {
        let scale = [0.25, 0.5, 1.0][it % 3];
        let tex = src.make_texture(&CropRect::default(), scale);
        let mut r = Renderer::new(true);
        for e in effects::all() {
            let mut node = LayerNode::effect(e.id, None, None);
            for d in &e.params {
                match &d.kind {
                    ParamKind::Slider { min, max, .. } => {
                        let v = match rng.next() % 4 { 0 => *min, 1 => *max, _ => min + (max - min) * (rng.next() % 1000) as f64 / 1000.0 };
                        node.params.set(&d.key, ParamValue::Number(v));
                    }
                    ParamKind::Choice(o, _) | ParamKind::Segmented(o, _) if !o.is_empty() => {
                        node.params.set(&d.key, ParamValue::Choice(o[(rng.next() % o.len() as u64) as usize].id.clone()));
                    }
                    ParamKind::Toggle(_) => node.params.set(&d.key, ParamValue::Bool(rng.next() % 2 == 0)),
                    _ => {}
                }
            }
            let layers = vec![node.clone()];
            let res = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                let extras = crate::renderer::Extras::for_render(&src, &CropRect::default(), &layers, true);
                let out = r.render(&layers, &tex, it as u64, false, None, extras);
                let _ = imageio::read_rgba8(&out);
            }));
            if res.is_err() {
                failures += 1;
                println!("PANIC effect={} scale={scale} params={}", e.id, serde_json::to_string(&node.params).unwrap_or_default());
            }
        }
        println!("iteration {it} done");
    }
    println!("fuzz finished: {failures} failures");
}

/// `--list-looks`: effects and how many Looks each has (dev).
pub fn list_looks() {
    for e in effects::all().iter().filter(|e| !e.hidden) {
        println!("{:3} {:14} {}", e.looks.len(), e.id, e.name);
    }
}

/// `--slider-audit`: every visible slider with its range, step and curve (dev).
pub fn slider_audit() {
    for e in effects::all().iter().filter(|e| !e.hidden) {
        for d in &e.params {
            if let ParamKind::Slider { min, max, def, step, unit, curve } = &d.kind {
                println!("{:12} {:16} {:>8}..{:<8} def {:<7} step {:<5} curve {:<4} {}", e.id, d.key, min, max, def, step, curve, unit);
            }
        }
    }
}

/// `--missing-pt`: UI strings of effects / looks / actions without a Portuguese translation (dev).
pub fn missing_pt() {
    crate::l10n::set_portuguese(true);
    let mut seen = std::collections::BTreeSet::new();
    let mut check = |s: &str| {
        if !s.is_empty() && crate::l10n::tr(s) == s && s.chars().any(|c| c.is_ascii_alphabetic()) {
            seen.insert(s.to_string());
        }
    };
    for e in effects::all().iter().filter(|e| !e.hidden) {
        check(e.name);
        check(e.summary);
        for d in &e.params {
            check(&d.label);
            if let Some(s) = &d.section { check(s); }
            if let ParamKind::Choice(o, _) | ParamKind::Segmented(o, _) = &d.kind {
                for x in o { check(&x.label); }
            }
        }
        for l in &e.looks {
            check(&l.name);
            if let Some(g) = &l.group { check(g); }
        }
        for cs in crate::effects::palettes080::color_sets(e.id) {
            for (g, n, _) in &cs.entries { check(g); check(n); }
        }
    }
    for a in crate::shortcuts::Action::ALL { check(a.label()); }
    for s in &seen { println!("{s}"); }
}

/// `--export-album <album> <out dir> [n]`: exports the first n photos of an album in full size as
/// JPG, the way the Export dialog does (originals read from disk, decoded one ahead).
pub fn export_album(args: &[String]) {
    let i = args.iter().position(|a| a == "--export-album").unwrap();
    let (Some(album), Some(out)) = (args.get(i + 1), args.get(i + 2)) else { return };
    let n: usize = args.get(i + 3).and_then(|s| s.parse().ok()).unwrap_or(3);
    if let Err(e) = crate::gpu::init_headless() {
        println!("gpu: {e}");
        return;
    }
    let (a, data) = match crate::catalog::Album::open(std::path::Path::new(album)) {
        Ok(x) => x,
        Err(e) => {
            println!("album: {e}");
            return;
        }
    };
    let jobs: Vec<crate::export::Job> = data
        .photos
        .iter()
        .take(n)
        .map(|p| crate::export::Job {
            name: p.file_name.clone(),
            data: None,
            source: None,
            state: serde_json::from_str(&p.state).unwrap_or_default(),
            file_path: Some(a.resolve(&p.path)),
            project_path: None,
            full_size: (0, 0),
            taken: None,
        })
        .collect();
    let s = crate::export::ExportSettings { location: crate::export::Location::Folder, folder: out.clone(), format: Format::Jpg, ..Default::default() };
    let planned = match crate::export::plan(&s, &jobs, None) {
        Ok(p) => p,
        Err(e) => {
            println!("plan: {e}");
            return;
        }
    };
    let t = std::time::Instant::now();
    let r = crate::export::run(&s, jobs, planned, crate::export::Existing::Rename, std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0)));
    println!("export: {r:?} in {} ms", t.elapsed().as_millis());
}
