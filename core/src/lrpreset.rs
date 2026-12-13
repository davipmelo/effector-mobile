// Mobile: kept so stacks that hold a Lightroom preset (LUT & Presets effect) still load and render.
// Importing Lightroom presets is not part of v1 (no preset library).
//! Lightroom / Camera Raw presets (0.9.2): `.xmp` (Lightroom Classic 7.3+, Lightroom, ACR) and
//! the older `.lrtemplate`. A preset is read into its raw settings and rebuilt with EFFECTOR's own
//! effects, in Lightroom's order:
//!
//! Calibration → Basic (white balance, tone, presence colour) → Detail (texture, clarity, dehaze)
//! → Tone Curve (parametric + point, per channel) → HSL → B&W mix → Color Grading / Split Toning
//! → Vignette → Grain.
//!
//! It is an approximation: Lightroom's profiles (Adobe Color, creative / camera-matching LUTs),
//! local masks, lens corrections, sharpening and noise reduction are left out.

use std::collections::BTreeMap;
use std::hash::{Hash, Hasher};
use std::path::Path;

use serde::{Deserialize, Serialize};

use crate::model::{CurvePoint, CurveSet, LayerNode, ParamValue, Params};

/// A parsed preset: its name and the `crs:` settings, as text (numbers keep their sign: "+12").
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LrPreset {
    pub name: String,
    #[serde(default)]
    pub settings: BTreeMap<String, String>,
    /// Point curves: `ToneCurvePV2012`, `…Red`, `…Green`, `…Blue` → (input, output) in 0…255.
    #[serde(default)]
    pub curves: BTreeMap<String, Vec<[f64; 2]>>,
}

impl LrPreset {
    pub fn is_empty(&self) -> bool { self.settings.is_empty() && self.curves.is_empty() }

    pub fn hash_into<H: Hasher>(&self, h: &mut H) {
        self.name.hash(h);
        for (k, v) in &self.settings {
            k.hash(h);
            v.hash(h);
        }
        for (k, v) in &self.curves {
            k.hash(h);
            for p in v {
                p[0].to_bits().hash(h);
                p[1].to_bits().hash(h);
            }
        }
    }

    fn num(&self, k: &str) -> f64 { self.settings.get(k).and_then(|v| v.trim().trim_start_matches('+').parse::<f64>().ok()).unwrap_or(0.0) }
    fn num_or(&self, k: &str, d: f64) -> f64 { self.settings.get(k).and_then(|v| v.trim().trim_start_matches('+').parse::<f64>().ok()).unwrap_or(d) }
    fn has(&self, k: &str) -> bool { self.settings.contains_key(k) }
    fn flag(&self, k: &str) -> bool { self.settings.get(k).map(|v| v.eq_ignore_ascii_case("true") || v == "1").unwrap_or(false) }
    /// The 2012 process name of a setting, falling back to the older one.
    fn pv(&self, k: &str) -> f64 { if self.has(&format!("{k}2012")) { self.num(&format!("{k}2012")) } else { self.num(k) } }
}

// MARK: - Reading

pub const EXTS: [&str; 2] = ["xmp", "lrtemplate"];

pub fn is_preset_path(p: &Path) -> bool { p.extension().map(|e| EXTS.iter().any(|x| e.eq_ignore_ascii_case(x))).unwrap_or(false) }

pub fn read_file(path: &Path) -> Result<LrPreset, String> {
    let text = std::fs::read(path).map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&text).to_string();
    let stem = path.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    let ext = path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    let mut p = if ext == "lrtemplate" { parse_lrtemplate(&text) } else { parse_xmp(&text) }.ok_or_else(|| String::from("This is not a Lightroom preset."))?;
    if p.name.trim().is_empty() {
        p.name = stem;
    }
    Ok(p)
}

/// Reads the settings of an XMP preset: `crs:Key="value"` attributes and simple `<crs:Key>value</crs:Key>`
/// elements of the main description (local mask corrections use other names and are ignored).
pub fn parse_xmp(text: &str) -> Option<LrPreset> {
    if !text.contains("camera-raw-settings") && !text.contains("crs:") {
        return None;
    }
    let mut p = LrPreset::default();
    // the masks live in nested descriptions: only read up to the first of them
    let body = match text.find("<crs:MaskGroupBasedCorrections").or_else(|| text.find("<crs:GradientBasedCorrections")).or_else(|| text.find("<crs:PaintBasedCorrections")) {
        Some(i) => &text[..i],
        None => text,
    };
    // attributes
    let b = body.as_bytes();
    let mut i = 0;
    while let Some(off) = body[i..].find("crs:") {
        let s = i + off + 4;
        let mut e = s;
        while e < b.len() && (b[e].is_ascii_alphanumeric() || b[e] == b'_') {
            e += 1;
        }
        let key = &body[s..e];
        let rest = &body[e..];
        let rest_t = rest.trim_start();
        if !key.is_empty() && rest_t.starts_with('=') {
            let after = rest_t[1..].trim_start();
            if let Some(q) = after.chars().next().filter(|c| *c == '"' || *c == '\'')
                && let Some(end) = after[1..].find(q) {
                    p.settings.entry(key.to_string()).or_insert_with(|| xml_unescape(&after[1..1 + end]));
                }
        } else if !key.is_empty() && i + off > 0 && b[i + off - 1] == b'<' && rest.starts_with('>') {
            // <crs:Key>value</crs:Key>
            let close = format!("</crs:{key}>");
            if let Some(end) = rest[1..].find(&close) {
                let v = &rest[1..1 + end];
                if !v.contains('<') {
                    p.settings.entry(key.to_string()).or_insert_with(|| xml_unescape(v.trim()));
                }
            }
        }
        i = e.max(s);
    }
    // the name: <crs:Name><rdf:Alt><rdf:li …>Name</rdf:li>
    if let Some(n) = element(body, "crs:Name").and_then(|n| li_values(n).into_iter().next()) {
        p.name = xml_unescape(n.trim());
    } else if let Some(n) = p.settings.get("Name").cloned() {
        p.name = n;
    }
    for key in ["ToneCurvePV2012", "ToneCurvePV2012Red", "ToneCurvePV2012Green", "ToneCurvePV2012Blue"] {
        if let Some(el) = element(body, &format!("crs:{key}")) {
            let pts: Vec<[f64; 2]> = li_values(el)
                .iter()
                .filter_map(|v| {
                    let mut it = v.split(',').map(|x| x.trim().parse::<f64>());
                    Some([it.next()?.ok()?, it.next()?.ok()?])
                })
                .collect();
            if pts.len() >= 2 {
                p.curves.insert(key.to_string(), pts);
            }
        }
    }
    p.settings.remove("Name");
    (!p.is_empty()).then_some(p)
}

fn element<'a>(text: &'a str, tag: &str) -> Option<&'a str> {
    let open = format!("<{tag}");
    let s = text.find(&open)?;
    let after = &text[s + open.len()..];
    // self-closing: no content
    let gt = after.find('>')?;
    if after[..gt].ends_with('/') {
        return None;
    }
    let close = format!("</{tag}>");
    let e = after.find(&close)?;
    Some(&after[gt + 1..e])
}

fn li_values(el: &str) -> Vec<String> {
    let mut out = vec![];
    let mut rest = el;
    while let Some(s) = rest.find("<rdf:li") {
        let after = &rest[s..];
        let Some(gt) = after.find('>') else { break };
        if after[..gt].ends_with('/') {
            rest = &after[gt + 1..];
            continue;
        }
        let Some(e) = after.find("</rdf:li>") else { break };
        out.push(after[gt + 1..e].to_string());
        rest = &after[e + 9..];
    }
    out
}

fn xml_unescape(s: &str) -> String { s.replace("&quot;", "\"").replace("&apos;", "'").replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&") }

/// Reads an old `.lrtemplate` (a Lua table): `title = "…"` and the `settings = { … }` table.
pub fn parse_lrtemplate(text: &str) -> Option<LrPreset> {
    let mut p = LrPreset::default();
    let toks = lua_tokens(text);
    // title
    for w in toks.windows(3) {
        if let (Tok::Ident(k), Tok::Sym('='), Tok::Str(v)) = (&w[0], &w[1], &w[2])
            && k == "title" {
                p.name = v.clone();
                break;
            }
    }
    let start = toks.windows(3).position(|w| matches!((&w[0], &w[1], &w[2]), (Tok::Ident(k), Tok::Sym('='), Tok::Sym('{')) if k == "settings"))?;
    let mut i = start + 3;
    let mut depth = 1;
    while i < toks.len() && depth > 0 {
        match &toks[i] {
            Tok::Sym('{') => depth += 1,
            Tok::Sym('}') => depth -= 1,
            Tok::Ident(k) if depth == 1 && matches!(toks.get(i + 1), Some(Tok::Sym('='))) => {
                match toks.get(i + 2) {
                    Some(Tok::Num(n)) => {
                        p.settings.insert(k.clone(), n.clone());
                        i += 2;
                    }
                    Some(Tok::Str(s)) => {
                        p.settings.insert(k.clone(), s.clone());
                        i += 2;
                    }
                    Some(Tok::Ident(b)) if b == "true" || b == "false" => {
                        p.settings.insert(k.clone(), if b == "true" { "True".into() } else { "False".into() });
                        i += 2;
                    }
                    Some(Tok::Sym('{')) if k.starts_with("ToneCurvePV2012") => {
                        let mut nums = vec![];
                        let mut j = i + 3;
                        while j < toks.len() && !matches!(toks[j], Tok::Sym('}')) {
                            if let Tok::Num(n) = &toks[j] {
                                nums.push(n.parse::<f64>().unwrap_or(0.0));
                            }
                            j += 1;
                        }
                        let pts: Vec<[f64; 2]> = nums.as_chunks::<2>().0.iter().map(|c| [c[0], c[1]]).collect();
                        if pts.len() >= 2 {
                            p.curves.insert(k.clone(), pts);
                        }
                        i = j;
                    }
                    _ => {}
                }
            }
            _ => {}
        }
        i += 1;
    }
    (!p.is_empty()).then_some(p)
}

#[derive(Debug, Clone, PartialEq)]
enum Tok {
    Ident(String),
    Num(String),
    Str(String),
    Sym(char),
}

fn lua_tokens(text: &str) -> Vec<Tok> {
    let c: Vec<char> = text.chars().collect();
    let mut out = vec![];
    let mut i = 0;
    while i < c.len() {
        let ch = c[i];
        if ch.is_whitespace() || ch == ',' {
            i += 1;
        } else if ch == '-' && c.get(i + 1) == Some(&'-') {
            while i < c.len() && c[i] != '\n' {
                i += 1;
            }
        } else if ch == '"' || ch == '\'' {
            let mut s = String::new();
            i += 1;
            while i < c.len() && c[i] != ch {
                if c[i] == '\\' && i + 1 < c.len() {
                    i += 1;
                }
                s.push(c[i]);
                i += 1;
            }
            i += 1;
            out.push(Tok::Str(s));
        } else if ch.is_ascii_digit() || ((ch == '-' || ch == '+' || ch == '.') && c.get(i + 1).map(|d| d.is_ascii_digit() || *d == '.').unwrap_or(false)) {
            let mut s = String::new();
            while i < c.len() && (c[i].is_ascii_digit() || matches!(c[i], '-' | '+' | '.' | 'e' | 'E')) {
                s.push(c[i]);
                i += 1;
            }
            out.push(Tok::Num(s));
        } else if ch.is_alphabetic() || ch == '_' {
            let mut s = String::new();
            while i < c.len() && (c[i].is_alphanumeric() || c[i] == '_') {
                s.push(c[i]);
                i += 1;
            }
            out.push(Tok::Ident(s));
        } else {
            out.push(Tok::Sym(ch));
            i += 1;
        }
    }
    out
}

// MARK: - Rebuilding the look with EFFECTOR effects

const BANDS: [(&str, &str); 8] = [
    ("Red", "red"),
    ("Orange", "orange"),
    ("Yellow", "yellow"),
    ("Green", "green"),
    ("Aqua", "aqua"),
    ("Blue", "blue"),
    ("Purple", "purple"),
    ("Magenta", "magenta"),
];

const HSL_SAT_SCALE: f64 = 0.6;

fn params(pairs: &[(&str, f64)]) -> Params {
    let mut p = Params::default();
    for (k, v) in pairs {
        p.set(k, ParamValue::Number(*v));
    }
    p
}

fn layer(effect: &str, name: &str, p: Params) -> LayerNode { LayerNode::effect(effect, Some(String::from(name)), Some(p)) }

/// The preset as EFFECTOR layers, in the order they are applied (first = applied first). Steps
/// the preset leaves at their defaults are skipped.
pub fn layers(pr: &LrPreset) -> Vec<LayerNode> {
    let mut out = vec![];
    let nz = |v: f64| v.abs() > 1e-6;

    // Calibration
    let cal = ["ShadowTint", "RedHue", "RedSaturation", "GreenHue", "GreenSaturation", "BlueHue", "BlueSaturation"];
    if cal.iter().any(|k| nz(pr.num(k))) {
        let keys = ["shadowTint", "redHue", "redSat", "greenHue", "greenSat", "blueHue", "blueSat"];
        let pairs: Vec<(&str, f64)> = keys.iter().zip(cal.iter()).map(|(e, l)| (*e, pr.num(l))).collect();
        out.push(layer("calibration", "Calibration", params(&pairs)));
    }

    // Basic
    let (mut temp, mut tint) = (pr.num("IncrementalTemperature"), pr.num("IncrementalTint"));
    if pr.has("Temperature") && !pr.has("IncrementalTemperature") {
        // absolute Kelvin (raw presets): relative to daylight
        let k = pr.num_or("Temperature", 5500.0).max(1000.0);
        temp = ((k / 5500.0).ln() / std::f64::consts::LN_2 * 80.0).clamp(-100.0, 100.0);
        tint = pr.num("Tint") * 0.66;
    }
    let basic = [
        ("temperature", temp.clamp(-100.0, 100.0)),
        ("tint", tint.clamp(-100.0, 100.0)),
        ("exposure", pr.pv("Exposure").clamp(-4.0, 4.0)),
        // EFFECTOR's tone sliders are stronger than Lightroom's: scaled to a similar move of the
        // quarter tones (contrast pivots at mid-grey with no protection of the ends here)
        ("contrast", { let c = pr.pv("Contrast"); (c * if c >= 0.0 { 0.45 } else { 0.6 }).clamp(-100.0, 100.0) }),
        ("highlights", (pr.pv("Highlights") * 0.7).clamp(-100.0, 100.0)),
        ("shadows", (pr.pv("Shadows") * 0.7).clamp(-100.0, 100.0)),
        ("whites", (pr.pv("Whites") * 0.5).clamp(-100.0, 100.0)),
        ("blacks", (pr.pv("Blacks") * 0.5).clamp(-100.0, 100.0)),
        ("vibrance", pr.num("Vibrance").clamp(-100.0, 100.0)),
        ("saturation", pr.num("Saturation").clamp(-100.0, 100.0)),
    ];
    if basic.iter().any(|(_, v)| nz(*v)) {
        out.push(layer("basic", "Basic Adjustments", params(&basic)));
    }

    // Presence (texture / clarity / dehaze); sharpening is left out
    let detail = [("texture", pr.num("Texture")), ("clarity", pr.pv("Clarity")), ("dehaze", pr.num("Dehaze"))];
    if detail.iter().any(|(_, v)| nz(*v)) {
        let mut p = params(&detail);
        p.set("amount", ParamValue::Number(0.0));
        out.push(layer("sharpen", "Presence", p));
    }

    // Tone curve
    if let Some(c) = tone_curves(pr) {
        let mut p = Params::default();
        p.set("curves", ParamValue::Curves(c));
        out.push(layer("curves", "Tone Curve", p));
    }

    let gray = pr.flag("ConvertToGrayscale");
    // HSL (colour) — ignored by Lightroom in black & white
    if !gray {
        let mut pairs = vec![];
        for (lr, ours) in BANDS {
            pairs.push((format!("{ours}_h"), pr.num(&format!("HueAdjustment{lr}"))));
            // Lightroom's HSL saturation is gentler than EFFECTOR's (measured on test presets)
            pairs.push((format!("{ours}_s"), pr.num(&format!("SaturationAdjustment{lr}")) * HSL_SAT_SCALE));
            pairs.push((format!("{ours}_l"), pr.num(&format!("LuminanceAdjustment{lr}"))));
        }
        if pairs.iter().any(|(_, v)| nz(*v)) {
            let refs: Vec<(&str, f64)> = pairs.iter().map(|(k, v)| (k.as_str(), *v)).collect();
            out.push(layer("hsl", "HSL", params(&refs)));
        }
    } else {
        // B&W: the mix lightens / darkens each colour before the colour goes away
        let pairs: Vec<(String, f64)> = BANDS.iter().map(|(lr, ours)| (format!("{ours}_l"), pr.num(&format!("GrayMixer{lr}")))).collect();
        if pairs.iter().any(|(_, v)| nz(*v)) {
            let refs: Vec<(&str, f64)> = pairs.iter().map(|(k, v)| (k.as_str(), *v)).collect();
            out.push(layer("hsl", "B&W Mix", params(&refs)));
        }
        out.push(layer("huesat", "Black & White", params(&[("saturation", -100.0)])));
    }

    // Color grading (split toning in older presets)
    let g = |k: &str| pr.num(k);
    // shadow / highlight hue and saturation keep their split-toning names in every version
    let (sh_h, sh_s) = (g("SplitToningShadowHue"), g("SplitToningShadowSaturation"));
    let grade = [
        ("shHue", sh_h),
        ("shSat", sh_s),
        ("shLum", g("ColorGradeShadowLum")),
        ("midHue", g("ColorGradeMidtoneHue")),
        ("midSat", g("ColorGradeMidtoneSat")),
        ("midLum", g("ColorGradeMidtoneLum")),
        ("hiHue", g("SplitToningHighlightHue")),
        ("hiSat", g("SplitToningHighlightSaturation")),
        ("hiLum", g("ColorGradeHighlightLum")),
        ("glHue", g("ColorGradeGlobalHue")),
        ("glSat", g("ColorGradeGlobalSat")),
        ("glLum", g("ColorGradeGlobalLum")),
    ];
    let active = [sh_s, g("ColorGradeShadowLum"), g("ColorGradeMidtoneSat"), g("ColorGradeMidtoneLum"), g("SplitToningHighlightSaturation"), g("ColorGradeHighlightLum"), g("ColorGradeGlobalSat"), g("ColorGradeGlobalLum")];
    if active.iter().any(|v| nz(*v)) {
        let mut p = params(&grade);
        p.set("mode", ParamValue::Choice("wheels".into()));
        // presets made before Color Grading (only split toning) blend fully, like Lightroom does
        let blending = if pr.has("ColorGradeBlending") { pr.num("ColorGradeBlending") } else { 100.0 };
        p.set("blending", ParamValue::Number(blending.clamp(0.0, 100.0)));
        p.set("balance", ParamValue::Number(pr.num("SplitToningBalance").clamp(-100.0, 100.0)));
        out.push(layer("colorgrade", "Color Grading", p));
    }

    // Vignette (post-crop)
    let va = pr.num("PostCropVignetteAmount");
    if nz(va) {
        let p = params(&[
            ("amount", (-va).clamp(-100.0, 100.0)),
            ("midpoint", pr.num_or("PostCropVignetteMidpoint", 50.0).clamp(0.0, 100.0)),
            ("roundness", ((pr.num("PostCropVignetteRoundness") + 100.0) / 2.0).clamp(0.0, 100.0)),
            ("feather", pr.num_or("PostCropVignetteFeather", 50.0).clamp(5.0, 100.0)),
        ]);
        out.push(layer("vignette", "Vignette", p));
    }

    // Grain
    let ga = pr.num("GrainAmount");
    if nz(ga) {
        let p = params(&[
            ("amount", ga.clamp(0.0, 100.0)),
            ("size", (0.5 + pr.num_or("GrainSize", 25.0) * 0.02).clamp(0.25, 6.0)),
            ("roughness", pr.num_or("GrainFrequency", 50.0).clamp(0.0, 100.0)),
        ]);
        out.push(layer("grain", "Grain", p));
    }
    out
}

/// Parametric curve (shadows / darks / lights / highlights with their splits) followed by the
/// point curves, as one Curves set; None when both are neutral.
fn tone_curves(pr: &LrPreset) -> Option<CurveSet> {
    let par = [pr.num("ParametricShadows"), pr.num("ParametricDarks"), pr.num("ParametricLights"), pr.num("ParametricHighlights")];
    let splits = [pr.num_or("ParametricShadowSplit", 25.0) / 100.0, pr.num_or("ParametricMidtoneSplit", 50.0) / 100.0, pr.num_or("ParametricHighlightSplit", 75.0) / 100.0];
    let has_par = par.iter().any(|v| v.abs() > 1e-6);
    let pts = |k: &str| -> Option<Vec<CurvePoint>> {
        let v = pr.curves.get(k)?;
        let p: Vec<CurvePoint> = v.iter().map(|q| CurvePoint { x: (q[0] / 255.0).clamp(0.0, 1.0), y: (q[1] / 255.0).clamp(0.0, 1.0) }).collect();
        let identity = p.iter().all(|c| (c.x - c.y).abs() < 1e-4);
        (!identity).then_some(p)
    };
    let master = pts("ToneCurvePV2012");
    let (r, gc, b) = (pts("ToneCurvePV2012Red"), pts("ToneCurvePV2012Green"), pts("ToneCurvePV2012Blue"));
    if !has_par && master.is_none() && r.is_none() && gc.is_none() && b.is_none() {
        return None;
    }
    let mut set = CurveSet::default();
    if has_par {
        // sample the parametric curve and run it through the point curve
        let n = 16;
        let point = master.clone().unwrap_or_else(CurveSet::identity);
        set.master = (0..=n)
            .map(|i| {
                let x = i as f64 / n as f64;
                let y = crate::effects::adjust::curve_eval(&point, parametric(x, &par, &splits));
                CurvePoint { x, y }
            })
            .collect();
    } else if let Some(m) = master {
        set.master = m;
    }
    if let Some(v) = r {
        set.red = v;
    }
    if let Some(v) = gc {
        set.green = v;
    }
    if let Some(v) = b {
        set.blue = v;
    }
    Some(set)
}

/// Lightroom's parametric tone curve, approximated: each region gets a smooth bump that lifts
/// (+) or lowers (−) it, ends pinned at 0 and 1, kept monotone.
fn parametric(x: f64, amt: &[f64; 4], splits: &[f64; 3]) -> f64 {
    let edges = [0.0, splits[0], splits[1], splits[2], 1.0];
    let mut y = x;
    for k in 0..4 {
        let (a, b) = (edges[k], edges[k + 1]);
        let c = (a + b) / 2.0;
        let half = ((b - a) * 0.5).max(0.05) * 1.6;
        let d = ((x - c) / half).abs();
        if d < 1.0 {
            let w = 0.5 * (1.0 + (std::f64::consts::PI * d).cos());
            y += amt[k] / 100.0 * 0.16 * w;
        }
    }
    let pin = (x * (1.0 - x) * 4.0).clamp(0.0, 1.0).sqrt();
    (x + (y - x) * pin).clamp(0.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = r#"<x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF><rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   crs:Saturation="-35" crs:RedHue="+32" crs:Vibrance="+9" crs:HueAdjustmentRed="+17"
   crs:SplitToningShadowHue="55" crs:SplitToningShadowSaturation="4"
   crs:PostCropVignetteAmount="-5" crs:GrainAmount="14" crs:Exposure2012="0.00" crs:Highlights2012="-72"
   crs:ConvertToGrayscale="False">
   <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">Sandtrap</rdf:li></rdf:Alt></crs:Name>
   <crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 23</rdf:li><rdf:li>255, 248</rdf:li></rdf:Seq></crs:ToneCurvePV2012>
   <crs:ToneCurvePV2012Red><rdf:Seq><rdf:li>0, 0</rdf:li><rdf:li>255, 255</rdf:li></rdf:Seq></crs:ToneCurvePV2012Red>
   </rdf:Description></rdf:RDF></x:xmpmeta>"#;

    #[test]
    fn reads_xmp_settings_name_and_curves() {
        let p = parse_xmp(SAMPLE).unwrap();
        assert_eq!(p.name, "Sandtrap");
        assert_eq!(p.num("Saturation"), -35.0);
        assert_eq!(p.num("RedHue"), 32.0);
        assert_eq!(p.curves["ToneCurvePV2012"], vec![[0.0, 23.0], [255.0, 248.0]]);
        let ids: Vec<String> = layers(&p).iter().map(|l| l.effect_id.clone()).collect();
        // identity red curve and zero exposure don't add anything; order follows Lightroom
        assert_eq!(ids, ["calibration", "basic", "curves", "hsl", "colorgrade", "vignette", "grain"]);
    }

    #[test]
    fn reads_lrtemplate() {
        let t = r#"s = { id = "X", internalName = "Old", title = "Old Look", type = "Develop",
            value = { settings = { Exposure2012 = 0.5, ConvertToGrayscale = true, GrayMixerRed = -20,
            ToneCurvePV2012 = { 0, 10, 255, 255, }, }, uuid = "Y", }, version = 0, }"#;
        let p = parse_lrtemplate(t).unwrap();
        assert_eq!(p.name, "Old Look");
        assert_eq!(p.num("Exposure2012"), 0.5);
        assert!(p.flag("ConvertToGrayscale"));
        assert_eq!(p.curves["ToneCurvePV2012"].len(), 2);
        let ids: Vec<String> = layers(&p).iter().map(|l| l.effect_id.clone()).collect();
        assert_eq!(ids, ["basic", "curves", "hsl", "huesat"]);
    }

    #[test]
    fn parametric_curve_is_monotone_and_pinned() {
        let amt = [100.0, -100.0, 100.0, -100.0];
        let s = [0.25, 0.5, 0.75];
        assert!(parametric(0.0, &amt, &s).abs() < 1e-9);
        assert!((parametric(1.0, &amt, &s) - 1.0).abs() < 1e-9);
        let mut last = -1.0;
        for i in 0..=100 {
            let y = parametric(i as f64 / 100.0, &[30.0, 20.0, -10.0, -30.0], &s);
            assert!(y >= last - 1e-9);
            last = y;
        }
    }
}
