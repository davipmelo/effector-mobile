//! Document model: parameter values, layer tree, crop and canvas. JSON layout matches the
//! macOS app's Swift `Codable` output, so projects, presets and sessions are interchangeable.

use std::collections::BTreeMap;
use std::hash::{Hash, Hasher};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use uuid::Uuid;

// MARK: - Basic value types

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Rgba {
    pub r: f64,
    pub g: f64,
    pub b: f64,
    #[serde(default = "one")]
    pub a: f64,
}

fn one() -> f64 { 1.0 }
fn yes() -> bool { true }

impl Default for Rgba {
    fn default() -> Self { Rgba::BLACK }
}

impl Rgba {
    pub const BLACK: Rgba = Rgba { r: 0.0, g: 0.0, b: 0.0, a: 1.0 };
    pub const WHITE: Rgba = Rgba { r: 1.0, g: 1.0, b: 1.0, a: 1.0 };

    pub const fn new(r: f64, g: f64, b: f64) -> Rgba { Rgba { r, g, b, a: 1.0 } }

    pub fn hex(s: &str) -> Rgba {
        let s = s.trim().trim_start_matches('#');
        if s.len() >= 6 {
            if let Ok(v) = u64::from_str_radix(&s[..s.len().min(8)], 16) {
                let v = if s.len() >= 8 { v >> 8 } else { v };
                return Rgba::new(((v >> 16) & 0xFF) as f64 / 255.0, ((v >> 8) & 0xFF) as f64 / 255.0, (v & 0xFF) as f64 / 255.0);
            }
        }
        Rgba::BLACK
    }

    pub fn to_hex(&self) -> String {
        let c = |v: f64| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
        format!("#{:02X}{:02X}{:02X}", c(self.r), c(self.g), c(self.b))
    }

    pub fn floats(&self) -> [f32; 3] { [self.r as f32, self.g as f32, self.b as f32] }
    pub fn luma(&self) -> f64 { 0.2126 * self.r + 0.7152 * self.g + 0.0722 * self.b }

    fn hash_into<H: Hasher>(&self, h: &mut H) {
        for v in [self.r, self.g, self.b, self.a] { v.to_bits().hash(h); }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct CurvePoint {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CurveSet {
    #[serde(default = "CurveSet::identity")]
    pub master: Vec<CurvePoint>,
    #[serde(default = "CurveSet::identity")]
    pub red: Vec<CurvePoint>,
    #[serde(default = "CurveSet::identity")]
    pub green: Vec<CurvePoint>,
    #[serde(default = "CurveSet::identity")]
    pub blue: Vec<CurvePoint>,
}

impl Default for CurveSet {
    fn default() -> Self {
        CurveSet { master: Self::identity(), red: Self::identity(), green: Self::identity(), blue: Self::identity() }
    }
}

impl CurveSet {
    pub fn identity() -> Vec<CurvePoint> { vec![CurvePoint { x: 0.0, y: 0.0 }, CurvePoint { x: 1.0, y: 1.0 }] }
    pub fn channel(&self, i: usize) -> &Vec<CurvePoint> {
        match i { 0 => &self.master, 1 => &self.red, 2 => &self.green, _ => &self.blue }
    }
    pub fn channel_mut(&mut self, i: usize) -> &mut Vec<CurvePoint> {
        match i { 0 => &mut self.master, 1 => &mut self.red, 2 => &mut self.green, _ => &mut self.blue }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GradientStop {
    #[serde(default = "Uuid::new_v4")]
    pub id: Uuid,
    pub position: f64,
    pub color: Rgba,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GradientSpec {
    #[serde(default = "custom_name")]
    pub name: String,
    pub stops: Vec<GradientStop>,
}

fn custom_name() -> String { "Custom".into() }

impl GradientSpec {
    pub fn sample(&self, t: f64) -> Rgba {
        let mut s = self.stops.clone();
        s.sort_by(|a, b| a.position.partial_cmp(&b.position).unwrap_or(std::cmp::Ordering::Equal));
        let Some(first) = s.first() else { return Rgba::BLACK };
        if t <= first.position { return first.color; }
        for i in 0..s.len().saturating_sub(1) {
            let (a, b) = (&s[i], &s[i + 1]);
            if t >= a.position && t <= b.position {
                let f = if (b.position - a.position) > 1e-6 { (t - a.position) / (b.position - a.position) } else { 0.0 };
                return Rgba::new(
                    a.color.r + (b.color.r - a.color.r) * f,
                    a.color.g + (b.color.g - a.color.g) * f,
                    a.color.b + (b.color.b - a.color.b) * f,
                );
            }
        }
        s.last().unwrap().color
    }

    pub fn from(name: &str, hexes: &[&str]) -> GradientSpec {
        let n = (hexes.len().max(2) - 1) as f64;
        GradientSpec {
            name: name.into(),
            stops: hexes
                .iter()
                .enumerate()
                .map(|(i, h)| GradientStop { id: Uuid::new_v4(), position: i as f64 / n, color: Rgba::hex(h) })
                .collect(),
        }
    }

    fn hash_into<H: Hasher>(&self, h: &mut H) {
        self.name.hash(h);
        for s in &self.stops {
            s.position.to_bits().hash(h);
            s.color.hash_into(h);
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PaletteSpec {
    #[serde(default = "custom_name")]
    pub name: String,
    pub colors: Vec<Rgba>,
}

impl PaletteSpec {
    pub fn from(name: &str, hexes: &[&str]) -> PaletteSpec {
        PaletteSpec { name: name.into(), colors: hexes.iter().map(|h| Rgba::hex(h)).collect() }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LutData {
    pub name: String,
    pub size: usize,
    /// r,g,b triplets, r fastest
    pub values: Arc<Vec<f32>>,
}

impl LutData {
    pub fn is_empty(&self) -> bool { self.size == 0 }
}

/// An image used by an effect (Image Overlay, 0.9.1). Built-in textures are referenced by id
/// (`tex:<category>/<name>`, downloaded once into the texture library); the user's own images
/// travel inside the value (`user:<hash>` + the encoded file), so presets, projects and copied
/// layers carry them along.
#[derive(Clone, Default)]
pub struct ImageRef {
    pub id: String,
    pub name: String,
    /// Encoded image (JPEG / PNG) for `user:` images.
    pub data: Option<Arc<Vec<u8>>>,
}

impl ImageRef {
    pub fn builtin(id: &str, name: &str) -> ImageRef { ImageRef { id: format!("tex:{id}"), name: name.into(), data: None } }
    pub fn is_empty(&self) -> bool { self.id.is_empty() }
    /// `category/name` of a built-in texture.
    pub fn builtin_id(&self) -> Option<&str> { self.id.strip_prefix("tex:") }
}

impl PartialEq for ImageRef {
    fn eq(&self, o: &Self) -> bool { self.id == o.id && self.name == o.name && self.data.is_some() == o.data.is_some() }
}

impl std::fmt::Debug for ImageRef {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "ImageRef({}, {}, {} bytes)", self.id, self.name, self.data.as_ref().map(|d| d.len()).unwrap_or(0))
    }
}

#[derive(Serialize, Deserialize)]
struct ImageRefRepr {
    id: String,
    #[serde(default)]
    name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    data: Option<String>,
}

impl Serialize for ImageRef {
    fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        use base64::Engine;
        ImageRefRepr {
            id: self.id.clone(),
            name: self.name.clone(),
            data: self.data.as_ref().map(|d| base64::engine::general_purpose::STANDARD.encode(d.as_slice())),
        }
        .serialize(s)
    }
}

impl<'de> Deserialize<'de> for ImageRef {
    fn deserialize<D: serde::Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        use base64::Engine;
        let r = ImageRefRepr::deserialize(d)?;
        let data = r.data.and_then(|b| base64::engine::general_purpose::STANDARD.decode(b).ok()).map(Arc::new);
        Ok(ImageRef { id: r.id, name: r.name, data })
    }
}

// MARK: - Parameter values

#[derive(Clone, Debug, PartialEq)]
pub enum ParamValue {
    Number(f64),
    Bool(bool),
    Choice(String),
    Color(Rgba),
    Curves(CurveSet),
    Gradient(GradientSpec),
    Palette(PaletteSpec),
    Text(String),
    Lut(LutData),
    Image(ImageRef),
    /// A Lightroom / Camera Raw preset (LUT & Presets effect, 0.9.2).
    Preset(crate::lrpreset::LrPreset),
}

/// Swift encodes `case number(Double)` as `{"number":{"_0":1.5}}`.
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
enum ParamValueRepr {
    Number { #[serde(rename = "_0")] v: f64 },
    Bool { #[serde(rename = "_0")] v: bool },
    Choice { #[serde(rename = "_0")] v: String },
    Color { #[serde(rename = "_0")] v: Rgba },
    Curves { #[serde(rename = "_0")] v: CurveSet },
    Gradient { #[serde(rename = "_0")] v: GradientSpec },
    Palette { #[serde(rename = "_0")] v: PaletteSpec },
    Text { #[serde(rename = "_0")] v: String },
    Lut { #[serde(rename = "_0")] v: LutData },
    Image { #[serde(rename = "_0")] v: ImageRef },
    Preset { #[serde(rename = "_0")] v: crate::lrpreset::LrPreset },
}

impl Serialize for ParamValue {
    fn serialize<S: serde::Serializer>(&self, s: S) -> Result<S::Ok, S::Error> {
        let r = match self.clone() {
            ParamValue::Number(v) => ParamValueRepr::Number { v },
            ParamValue::Bool(v) => ParamValueRepr::Bool { v },
            ParamValue::Choice(v) => ParamValueRepr::Choice { v },
            ParamValue::Color(v) => ParamValueRepr::Color { v },
            ParamValue::Curves(v) => ParamValueRepr::Curves { v },
            ParamValue::Gradient(v) => ParamValueRepr::Gradient { v },
            ParamValue::Palette(v) => ParamValueRepr::Palette { v },
            ParamValue::Text(v) => ParamValueRepr::Text { v },
            ParamValue::Lut(v) => ParamValueRepr::Lut { v },
            ParamValue::Image(v) => ParamValueRepr::Image { v },
            ParamValue::Preset(v) => ParamValueRepr::Preset { v },
        };
        r.serialize(s)
    }
}

impl<'de> Deserialize<'de> for ParamValue {
    fn deserialize<D: serde::Deserializer<'de>>(d: D) -> Result<Self, D::Error> {
        Ok(match ParamValueRepr::deserialize(d)? {
            ParamValueRepr::Number { v } => ParamValue::Number(v),
            ParamValueRepr::Bool { v } => ParamValue::Bool(v),
            ParamValueRepr::Choice { v } => ParamValue::Choice(v),
            ParamValueRepr::Color { v } => ParamValue::Color(v),
            ParamValueRepr::Curves { v } => ParamValue::Curves(v),
            ParamValueRepr::Gradient { v } => ParamValue::Gradient(v),
            ParamValueRepr::Palette { v } => ParamValue::Palette(v),
            ParamValueRepr::Text { v } => ParamValue::Text(v),
            ParamValueRepr::Lut { v } => ParamValue::Lut(v),
            ParamValueRepr::Image { v } => ParamValue::Image(v),
            ParamValueRepr::Preset { v } => ParamValue::Preset(v),
        })
    }
}

impl ParamValue {
    fn hash_into<H: Hasher>(&self, h: &mut H) {
        std::mem::discriminant(self).hash(h);
        match self {
            ParamValue::Number(v) => v.to_bits().hash(h),
            ParamValue::Bool(v) => v.hash(h),
            ParamValue::Choice(v) | ParamValue::Text(v) => v.hash(h),
            ParamValue::Color(c) => c.hash_into(h),
            ParamValue::Curves(c) => {
                for ch in 0..4 {
                    for p in c.channel(ch) {
                        p.x.to_bits().hash(h);
                        p.y.to_bits().hash(h);
                    }
                    0xFFu8.hash(h);
                }
            }
            ParamValue::Gradient(g) => g.hash_into(h),
            ParamValue::Palette(p) => {
                p.name.hash(h);
                for c in &p.colors { c.hash_into(h); }
            }
            ParamValue::Lut(l) => {
                l.name.hash(h);
                l.size.hash(h);
                (Arc::as_ptr(&l.values) as usize).hash(h);
                l.values.len().hash(h);
            }
            // the id names the content (built-in name / hash of the user's file)
            ParamValue::Image(i) => {
                i.id.hash(h);
                crate::textures::is_available(i).hash(h);
            }
            ParamValue::Preset(p) => p.hash_into(h),
        }
    }
}

/// Bag of parameter values with typed getters that fall back to defaults.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Params {
    #[serde(default)]
    pub values: BTreeMap<String, ParamValue>,
}

impl Params {
    pub fn get(&self, k: &str) -> Option<&ParamValue> { self.values.get(k) }
    pub fn set(&mut self, k: &str, v: ParamValue) { self.values.insert(k.to_string(), v); }

    pub fn num(&self, k: &str, d: f64) -> f64 {
        if let Some(ParamValue::Number(v)) = self.values.get(k) { *v } else { d }
    }
    /// `num(k, 0)` as f32 (Swift `p.f(k)`).
    pub fn f(&self, k: &str) -> f32 { self.num(k, 0.0) as f32 }
    pub fn fd(&self, k: &str, d: f64) -> f32 { self.num(k, d) as f32 }
    pub fn n(&self, k: &str) -> f64 { self.num(k, 0.0) }
    pub fn bool(&self, k: &str) -> bool { self.bool_or(k, false) }
    pub fn bool_or(&self, k: &str, d: bool) -> bool {
        if let Some(ParamValue::Bool(v)) = self.values.get(k) { *v } else { d }
    }
    /// 1.0 / 0.0 for shader uniforms.
    pub fn b(&self, k: &str) -> f32 { if self.bool(k) { 1.0 } else { 0.0 } }
    pub fn choice(&self, k: &str) -> String { self.choice_or(k, "") }
    pub fn choice_or(&self, k: &str, d: &str) -> String {
        if let Some(ParamValue::Choice(v)) = self.values.get(k) { v.clone() } else { d.to_string() }
    }
    pub fn is(&self, k: &str, v: &str) -> bool { matches!(self.values.get(k), Some(ParamValue::Choice(c)) if c == v) }
    pub fn color(&self, k: &str) -> Rgba { self.color_or(k, Rgba::BLACK) }
    pub fn color_or(&self, k: &str, d: Rgba) -> Rgba {
        if let Some(ParamValue::Color(v)) = self.values.get(k) { *v } else { d }
    }
    pub fn curves(&self, k: &str) -> CurveSet {
        if let Some(ParamValue::Curves(v)) = self.values.get(k) { v.clone() } else { CurveSet::default() }
    }
    pub fn gradient(&self, k: &str) -> Option<GradientSpec> {
        if let Some(ParamValue::Gradient(v)) = self.values.get(k) { Some(v.clone()) } else { None }
    }
    pub fn palette(&self, k: &str) -> Option<PaletteSpec> {
        if let Some(ParamValue::Palette(v)) = self.values.get(k) { Some(v.clone()) } else { None }
    }
    pub fn text(&self, k: &str) -> String { self.text_or(k, "") }
    pub fn text_or(&self, k: &str, d: &str) -> String {
        if let Some(ParamValue::Text(v)) = self.values.get(k) { v.clone() } else { d.to_string() }
    }
    pub fn lut(&self, k: &str) -> Option<LutData> {
        if let Some(ParamValue::Lut(v)) = self.values.get(k) { Some(v.clone()) } else { None }
    }
    pub fn lr_preset(&self, k: &str) -> Option<crate::lrpreset::LrPreset> {
        if let Some(ParamValue::Preset(v)) = self.values.get(k) { Some(v.clone()) } else { None }
    }
    pub fn image(&self, k: &str) -> Option<ImageRef> {
        if let Some(ParamValue::Image(v)) = self.values.get(k) { Some(v.clone()) } else { None }
    }

    pub fn hash_into<H: Hasher>(&self, h: &mut H) {
        self.values.len().hash(h);
        for (k, v) in &self.values {
            k.hash(h);
            v.hash_into(h);
        }
    }
}

// MARK: - Parameter definitions (drive the inspector UI)

#[derive(Clone, Debug, PartialEq)]
pub struct ChoiceOption {
    pub id: String,
    pub label: String,
    /// Optional section title used to group long lists in pickers.
    pub group: Option<String>,
}

pub fn opt(id: &str, label: &str) -> ChoiceOption { ChoiceOption { id: id.into(), label: label.into(), group: None } }
pub fn opts(pairs: &[(&str, &str)]) -> Vec<ChoiceOption> { pairs.iter().map(|(a, b)| opt(a, b)).collect() }

#[derive(Clone)]
pub enum ParamKind {
    Slider { min: f64, max: f64, def: f64, step: f64, unit: String, curve: f64 },
    Toggle(bool),
    Choice(Vec<ChoiceOption>, String),
    Segmented(Vec<ChoiceOption>, String),
    Color(Rgba),
    Curves,
    Gradient(GradientSpec),
    Palette(PaletteSpec),
    Text(String),
    Lut,
    /// A Lightroom preset; edited by the LUT control (`Lut`), never drawn on its own.
    LrPreset,
    /// An image (built-in texture or the user's own file); the value is the default.
    Image(ImageRef),
    Seed,
    /// Colour wheel driving `{prefix}Hue` / `{prefix}Sat` (degrees / %), drawn large.
    Wheel(String),
    /// Several small wheels side by side, each with its `{prefix}Lum` slider below.
    WheelRow(Vec<String>),
}

pub type Visible = Arc<dyn Fn(&Params) -> bool + Send + Sync>;

#[derive(Clone)]
pub struct ParamDef {
    pub key: String,
    pub label: String,
    pub kind: ParamKind,
    pub section: Option<String>,
    pub visible: Option<Visible>,
    /// Optional colours drawn on the slider track (e.g. hue ramps).
    pub track: Option<Vec<Rgba>>,
    /// A boolean shown as an on/off switch in its section header.
    pub is_section_switch: bool,
}

impl ParamDef {
    pub fn default_value(&self) -> Option<ParamValue> {
        Some(match &self.kind {
            ParamKind::Slider { def, .. } => ParamValue::Number(*def),
            ParamKind::Toggle(d) => ParamValue::Bool(*d),
            ParamKind::Choice(_, d) | ParamKind::Segmented(_, d) => ParamValue::Choice(d.clone()),
            ParamKind::Color(d) => ParamValue::Color(*d),
            ParamKind::Curves => ParamValue::Curves(CurveSet::default()),
            ParamKind::Gradient(d) => ParamValue::Gradient(d.clone()),
            ParamKind::Palette(d) => ParamValue::Palette(d.clone()),
            ParamKind::Text(d) => ParamValue::Text(d.clone()),
            ParamKind::Image(d) => ParamValue::Image(d.clone()),
            ParamKind::Lut | ParamKind::LrPreset | ParamKind::Wheel(_) | ParamKind::WheelRow(_) => return None,
            ParamKind::Seed => ParamValue::Number(1.0),
        })
    }

    fn base(key: &str, label: &str, kind: ParamKind) -> ParamDef {
        ParamDef { key: key.into(), label: label.into(), kind, section: None, visible: None, track: None, is_section_switch: false }
    }

    /// Slider. Chain `.step()`, `.unit()`, `.curve()`, `.sec()`, `.track()`, `.vis()`.
    pub fn slider(key: &str, label: &str, min: f64, max: f64, def: f64) -> ParamDef {
        Self::base(key, label, ParamKind::Slider { min, max, def, step: 0.0, unit: String::new(), curve: 1.0 })
    }
    pub fn toggle(key: &str, label: &str, def: bool) -> ParamDef { Self::base(key, label, ParamKind::Toggle(def)) }
    pub fn choice(key: &str, label: &str, options: &[(&str, &str)], def: &str) -> ParamDef {
        Self::base(key, label, ParamKind::Choice(opts(options), def.into()))
    }
    pub fn choice_opts(key: &str, label: &str, options: Vec<ChoiceOption>, def: &str) -> ParamDef {
        Self::base(key, label, ParamKind::Choice(options, def.into()))
    }
    pub fn segmented(key: &str, label: &str, options: &[(&str, &str)], def: &str) -> ParamDef {
        Self::base(key, label, ParamKind::Segmented(opts(options), def.into()))
    }
    pub fn color(key: &str, label: &str, def: Rgba) -> ParamDef { Self::base(key, label, ParamKind::Color(def)) }
    pub fn curves(key: &str, label: &str) -> ParamDef { Self::base(key, label, ParamKind::Curves) }
    pub fn gradient(key: &str, label: &str, def: GradientSpec) -> ParamDef { Self::base(key, label, ParamKind::Gradient(def)) }
    pub fn palette(key: &str, label: &str, def: PaletteSpec) -> ParamDef { Self::base(key, label, ParamKind::Palette(def)) }
    pub fn text(key: &str, label: &str, def: &str) -> ParamDef { Self::base(key, label, ParamKind::Text(def.into())) }
    pub fn lut(key: &str, label: &str) -> ParamDef { Self::base(key, label, ParamKind::Lut) }
    pub fn lr_preset(key: &str, label: &str) -> ParamDef { Self::base(key, label, ParamKind::LrPreset) }
    pub fn image(key: &str, label: &str, def: ImageRef) -> ParamDef { Self::base(key, label, ParamKind::Image(def)) }
    /// On/off switch for a whole section, drawn in the section header.
    pub fn section_switch(key: &str, section: &str, def: bool) -> ParamDef {
        let mut d = Self::base(key, section, ParamKind::Toggle(def));
        d.section = Some(section.into());
        d.is_section_switch = true;
        d
    }
    pub fn seed(key: &str) -> ParamDef { Self::base(key, "Seed", ParamKind::Seed) }
    pub fn wheel(key: &str, label: &str, prefix: &str) -> ParamDef { Self::base(key, label, ParamKind::Wheel(prefix.into())) }
    pub fn wheel_row(key: &str, prefixes: &[&str]) -> ParamDef {
        Self::base(key, "", ParamKind::WheelRow(prefixes.iter().map(|s| s.to_string()).collect()))
    }

    pub fn step(mut self, s: f64) -> Self {
        if let ParamKind::Slider { step, .. } = &mut self.kind { *step = s; }
        self
    }
    pub fn unit(mut self, u: &str) -> Self {
        if let ParamKind::Slider { unit, .. } = &mut self.kind { *unit = u.into(); }
        self
    }
    pub fn curve(mut self, c: f64) -> Self {
        if let ParamKind::Slider { curve, .. } = &mut self.kind { *curve = c; }
        self
    }
    pub fn sec(mut self, s: &str) -> Self { self.section = Some(s.into()); self }
    pub fn sec_opt(mut self, s: Option<&str>) -> Self { self.section = s.map(|s| s.into()); self }
    pub fn track(mut self, t: Vec<Rgba>) -> Self { self.track = Some(t); self }
    /// Adds an eyedropper that sets this 0..100 slider from the depth at a clicked point.
    pub fn vis(mut self, v: Visible) -> Self { self.visible = Some(v); self }
    pub fn is_visible(&self, p: &Params) -> bool { self.visible.as_ref().map(|f| f(p)).unwrap_or(true) }
}

/// Visibility helpers for param defs.
pub fn when(key: &str, value: &str) -> Visible {
    let (k, v) = (key.to_string(), value.to_string());
    Arc::new(move |p| p.choice(&k) == v)
}
pub fn when_not(key: &str, value: &str) -> Visible {
    let (k, v) = (key.to_string(), value.to_string());
    Arc::new(move |p| p.choice(&k) != v)
}
pub fn when_on(key: &str) -> Visible {
    let k = key.to_string();
    Arc::new(move |p| p.bool(&k))
}
pub fn when_any(key: &str, values: &[&str]) -> Visible {
    let k = key.to_string();
    let vs: Vec<String> = values.iter().map(|s| s.to_string()).collect();
    Arc::new(move |p| vs.contains(&p.choice(&k)))
}
pub fn when_all(fs: Vec<Visible>) -> Visible { Arc::new(move |p| fs.iter().all(|f| f(p))) }

// MARK: - Blend modes

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub enum BlendMode {
    #[default]
    Normal,
    Multiply,
    Screen,
    Overlay,
    SoftLight,
    HardLight,
    Darken,
    Lighten,
    Difference,
    Color,
    Luminosity,
    // appended later (shader indices follow declaration order)
    ColorDodge,
    ColorBurn,
    Add,
    LinearBurn,
    Exclusion,
    Hue,
    Saturation,
}

impl BlendMode {
    pub const ALL: [BlendMode; 18] = [
        BlendMode::Normal, BlendMode::Multiply, BlendMode::Screen, BlendMode::Overlay, BlendMode::SoftLight, BlendMode::HardLight,
        BlendMode::Darken, BlendMode::Lighten, BlendMode::Difference, BlendMode::Color, BlendMode::Luminosity, BlendMode::ColorDodge,
        BlendMode::ColorBurn, BlendMode::Add, BlendMode::LinearBurn, BlendMode::Exclusion, BlendMode::Hue, BlendMode::Saturation,
    ];
    pub const MENU_ORDER: [BlendMode; 18] = [
        BlendMode::Normal, BlendMode::Multiply, BlendMode::Darken, BlendMode::ColorBurn, BlendMode::LinearBurn, BlendMode::Screen,
        BlendMode::Lighten, BlendMode::ColorDodge, BlendMode::Add, BlendMode::Overlay, BlendMode::SoftLight, BlendMode::HardLight,
        BlendMode::Difference, BlendMode::Exclusion, BlendMode::Hue, BlendMode::Saturation, BlendMode::Color, BlendMode::Luminosity,
    ];
    pub fn label(&self) -> &'static str {
        match self {
            BlendMode::Normal => "Normal",
            BlendMode::Multiply => "Multiply",
            BlendMode::Screen => "Screen",
            BlendMode::Overlay => "Overlay",
            BlendMode::SoftLight => "Soft Light",
            BlendMode::HardLight => "Hard Light",
            BlendMode::Darken => "Darken",
            BlendMode::Lighten => "Lighten",
            BlendMode::Difference => "Difference",
            BlendMode::Color => "Color",
            BlendMode::Luminosity => "Luminosity",
            BlendMode::ColorDodge => "Color Dodge",
            BlendMode::ColorBurn => "Color Burn",
            BlendMode::Add => "Add (Linear Dodge)",
            BlendMode::LinearBurn => "Linear Burn",
            BlendMode::Exclusion => "Exclusion",
            BlendMode::Hue => "Hue",
            BlendMode::Saturation => "Saturation",
        }
    }
    pub fn group(&self) -> &'static str {
        use BlendMode::*;
        match self {
            Normal => "Normal",
            Multiply | Darken | ColorBurn | LinearBurn => "Darken",
            Screen | Lighten | ColorDodge | Add => "Lighten",
            Overlay | SoftLight | HardLight => "Contrast",
            Difference | Exclusion => "Inversion",
            Color | Luminosity | Hue | BlendMode::Saturation => "Component",
        }
    }
    pub fn id(&self) -> String { serde_json::to_value(self).unwrap().as_str().unwrap().to_string() }
    pub fn from_id(s: &str) -> Option<BlendMode> { serde_json::from_value(serde_json::Value::String(s.into())).ok() }
    pub fn shader_index(&self) -> f32 { BlendMode::ALL.iter().position(|b| b == self).unwrap() as f32 }
}

// MARK: - Layer tree

/// A node in the layer tree. `children` is ordered top-first (index 0 = applied last).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", from = "LayerNodeWire")]
pub struct LayerNode {
    #[serde(default = "Uuid::new_v4")]
    pub id: Uuid,
    pub name: String,
    #[serde(default)]
    pub is_group: bool,
    #[serde(default, rename = "effectID")]
    pub effect_id: String,
    #[serde(default)]
    pub params: Params,
    #[serde(default = "yes")]
    pub enabled: bool,
    #[serde(default = "one")]
    pub opacity: f64,
    #[serde(default)]
    pub blend: BlendMode,
    #[serde(default = "yes")]
    pub expanded: bool,
    #[serde(default)]
    pub children: Vec<LayerNode>,
    /// Legacy (<= 0.8.1) per-layer depth mask. Read from old projects / presets and turned into a
    /// document mask (`DocumentState::adopt_masks`); never written by this version.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub depth_mask: Option<DepthMask>,
    /// The document mask this layer is limited to (0.8.2).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mask: Option<MaskRef>,
    /// A copy of the mask travelling with the layer (presets, copied layers, synced settings), so it
    /// can be recreated in another image. Adopted into the document on paste / apply.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub embedded_mask: Option<Mask>,
    /// Render-time only: the mask looked up in the document (`resolve_masks`).
    #[serde(skip)]
    pub resolved_mask: Option<ResolvedMask>,
    /// Colour label of a group (0.9.2): "red", "orange", "yellow", "green", "blue", "purple",
    /// "gray"; paints its guide line in the layers list.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
}


/// What projects, sessions and presets store; read through `From` so retired effects are
/// converted on load (Split Tone → Color Grading in "Split Tone" mode, 0.8.1).
#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct LayerNodeWire {
    #[serde(default = "Uuid::new_v4")]
    pub id: Uuid,
    pub name: String,
    #[serde(default)]
    pub is_group: bool,
    #[serde(default, rename = "effectID")]
    pub effect_id: String,
    #[serde(default)]
    pub params: Params,
    #[serde(default = "yes")]
    pub enabled: bool,
    #[serde(default = "one")]
    pub opacity: f64,
    #[serde(default)]
    pub blend: BlendMode,
    #[serde(default = "yes")]
    pub expanded: bool,
    #[serde(default)]
    pub children: Vec<LayerNode>,
    #[serde(default)]
    pub depth_mask: Option<DepthMask>,
    #[serde(default)]
    pub mask: Option<MaskRef>,
    #[serde(default)]
    pub embedded_mask: Option<Mask>,
    #[serde(default)]
    pub label: Option<String>,
}

impl From<LayerNodeWire> for LayerNode {
    fn from(w: LayerNodeWire) -> LayerNode {
        let mut n = LayerNode {
            id: w.id,
            name: w.name,
            is_group: w.is_group,
            effect_id: w.effect_id,
            params: w.params,
            enabled: w.enabled,
            opacity: w.opacity,
            blend: w.blend,
            expanded: w.expanded,
            children: w.children,
            depth_mask: w.depth_mask,
            mask: w.mask,
            embedded_mask: w.embedded_mask,
            resolved_mask: None,
            label: w.label,
        };
        if n.effect_id == "splittone" {
            n.effect_id = "colorgrade".into();
            n.params.set("mode", ParamValue::Choice("split".into()));
        }
        n
    }
}

/// Per-layer depth mask: the layer only shows between `from` and `to` (0 = farthest, 1 = nearest).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct DepthMask {
    pub enabled: bool,
    pub from: f64,
    pub to: f64,
    pub feather: f64,
    pub invert: bool,
}

impl Default for DepthMask {
    fn default() -> Self { DepthMask { enabled: true, from: 0.0, to: 0.45, feather: 0.12, invert: false } }
}

impl DepthMask {
    pub fn hash_into<H: Hasher>(&self, h: &mut H) {
        self.enabled.hash(h);
        self.invert.hash(h);
        for v in [self.from, self.to, self.feather] { v.to_bits().hash(h); }
    }
}

// MARK: - Masks (0.8.2)

/// How a mask part combines with the parts above it (the first part is always the base).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum MaskMode {
    #[default]
    Add,
    Subtract,
    Intersect,
}

impl MaskMode {
    pub fn shader_index(&self) -> f32 {
        match self {
            MaskMode::Add => 0.0,
            MaskMode::Subtract => 1.0,
            MaskMode::Intersect => 2.0,
        }
    }
    pub fn label(&self) -> &'static str {
        match self {
            MaskMode::Add => "Add",
            MaskMode::Subtract => "Subtract",
            MaskMode::Intersect => "Intersect",
        }
    }
}

/// One brush stroke of a Brush mask part. Points are in image coordinates (0..1 of the whole,
/// uncropped photo); sizes are relative to the long side of the photo.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct BrushStroke {
    #[serde(default)]
    pub erase: bool,
    /// Radius (fraction of the long side).
    pub size: f32,
    /// 0 = hard edge … 1 = all soft.
    pub feather: f32,
    /// Opacity of each dab (strokes build up).
    pub flow: f32,
    /// x, y pairs.
    pub points: Vec<[f32; 2]>,
}

/// What a mask part selects. Positions are in image coordinates (0..1 of the whole, uncropped
/// photo), lengths relative to the photo's long side, angles in degrees.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "camelCase")]
pub enum MaskShape {
    /// Old (0.8.0–0.8.2) depth range; turned into Subject / Background when a document loads.
    #[serde(rename_all = "camelCase")]
    Depth { from: f64, to: f64, feather: f64 },
    /// Linear gradient: fully selected before the centre line, fading out over `width` along `angle`.
    #[serde(rename_all = "camelCase")]
    Linear { x: f64, y: f64, angle: f64, width: f64 },
    /// Radial gradient: an ellipse, fully selected inside, soft over `feather` (0..1 of the radius).
    #[serde(rename_all = "camelCase")]
    Radial { x: f64, y: f64, rx: f64, ry: f64, angle: f64, feather: f64 },
    /// Painted with the brush.
    #[serde(rename_all = "camelCase")]
    Brush { strokes: Vec<BrushStroke> },
    /// The main subject (AI). `grow` expands (+) or shrinks (−) the edge, `softness` feathers it.
    #[serde(rename_all = "camelCase")]
    Subject { softness: f64, grow: f64 },
    /// Everything but the subject (AI).
    #[serde(rename_all = "camelCase")]
    Background { softness: f64, grow: f64 },
    /// Luminance range (0.9.3): the original photo's tones between `low` and `high` (0..1), fading
    /// out over `smooth` on both sides.
    #[serde(rename_all = "camelCase")]
    Luminance { low: f64, high: f64, smooth: f64 },
}

impl MaskShape {
    pub fn kind_label(&self) -> &'static str {
        match self {
            MaskShape::Depth { .. } | MaskShape::Subject { .. } => "Subject",
            MaskShape::Linear { .. } => "Linear Gradient",
            MaskShape::Radial { .. } => "Radial Gradient",
            MaskShape::Brush { .. } => "Brush",
            MaskShape::Background { .. } => "Background",
            MaskShape::Luminance { .. } => "Luminance Range",
        }
    }
    pub fn symbol(&self) -> &'static str {
        match self {
            MaskShape::Depth { .. } | MaskShape::Subject { .. } => "mask.subject",
            MaskShape::Linear { .. } => "mask.linear",
            MaskShape::Radial { .. } => "mask.radial",
            MaskShape::Brush { .. } => "paintbrush",
            MaskShape::Background { .. } => "mask.background",
            MaskShape::Luminance { .. } => "sun.max",
        }
    }
    /// Uses the AI subject matte.
    pub fn needs_subject(&self) -> bool { matches!(self, MaskShape::Depth { .. } | MaskShape::Subject { .. } | MaskShape::Background { .. }) }
    pub fn linear_default() -> MaskShape { MaskShape::Linear { x: 0.5, y: 0.5, angle: 90.0, width: 0.3 } }
    pub fn radial_default() -> MaskShape { MaskShape::Radial { x: 0.5, y: 0.5, rx: 0.25, ry: 0.18, angle: 0.0, feather: 0.5 } }
    pub fn subject_default() -> MaskShape { MaskShape::Subject { softness: 0.15, grow: 0.0 } }
    pub fn background_default() -> MaskShape { MaskShape::Background { softness: 0.15, grow: 0.0 } }
    /// Starts on the highlights, like Lightroom.
    pub fn luminance_default() -> MaskShape { MaskShape::Luminance { low: 0.6, high: 1.0, smooth: 0.15 } }
    pub fn hash_into<H: Hasher>(&self, h: &mut H) {
        let f = |h: &mut H, v: &[f64]| v.iter().for_each(|x| x.to_bits().hash(h));
        match self {
            MaskShape::Depth { from, to, feather } => {
                0u8.hash(h);
                f(h, &[*from, *to, *feather]);
            }
            MaskShape::Linear { x, y, angle, width } => {
                1u8.hash(h);
                f(h, &[*x, *y, *angle, *width]);
            }
            MaskShape::Radial { x, y, rx, ry, angle, feather } => {
                2u8.hash(h);
                f(h, &[*x, *y, *rx, *ry, *angle, *feather]);
            }
            MaskShape::Brush { strokes } => {
                3u8.hash(h);
                strokes.len().hash(h);
                for s in strokes {
                    s.erase.hash(h);
                    for v in [s.size, s.feather, s.flow] {
                        v.to_bits().hash(h);
                    }
                    s.points.len().hash(h);
                    for p in &s.points {
                        p[0].to_bits().hash(h);
                        p[1].to_bits().hash(h);
                    }
                }
            }
            MaskShape::Subject { softness, grow } => {
                4u8.hash(h);
                f(h, &[*softness, *grow]);
            }
            MaskShape::Background { softness, grow } => {
                5u8.hash(h);
                f(h, &[*softness, *grow]);
            }
            MaskShape::Luminance { low, high, smooth } => {
                6u8.hash(h);
                f(h, &[*low, *high, *smooth]);
            }
        }
    }
    /// The 0.8.2 depth ranges as subject / background selections.
    pub fn migrated(&self) -> Option<MaskShape> {
        match self {
            MaskShape::Depth { from, to, .. } => Some(if *to < 0.9 && *from <= 0.1 { MaskShape::background_default() } else { MaskShape::subject_default() }),
            _ => None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MaskPart {
    #[serde(default = "Uuid::new_v4")]
    pub id: Uuid,
    #[serde(default)]
    pub mode: MaskMode,
    #[serde(default)]
    pub invert: bool,
    #[serde(default = "yes")]
    pub enabled: bool,
    pub shape: MaskShape,
}

impl MaskPart {
    pub fn new(shape: MaskShape, mode: MaskMode) -> MaskPart { MaskPart { id: Uuid::new_v4(), mode, invert: false, enabled: true, shape } }
}

/// A named selection of the image, kept in the document. Effects point to it (`LayerNode::mask`),
/// so one mask can limit several effects, Lightroom-style.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Mask {
    #[serde(default = "Uuid::new_v4")]
    pub id: Uuid,
    pub name: String,
    #[serde(default)]
    pub parts: Vec<MaskPart>,
}

impl Mask {
    pub fn hash_into<H: Hasher>(&self, h: &mut H) {
        for p in self.parts.iter().filter(|p| p.enabled) {
            p.mode.hash(h);
            p.invert.hash(h);
            p.shape.hash_into(h);
        }
    }
    /// Same selection (ignores ids and the name).
    pub fn same_selection(&self, o: &Mask) -> bool {
        self.parts.len() == o.parts.len()
            && self.parts.iter().zip(&o.parts).all(|(a, b)| a.mode == b.mode && a.invert == b.invert && a.enabled == b.enabled && a.shape == b.shape)
    }
    pub fn is_active(&self) -> bool { self.parts.iter().any(|p| p.enabled) }
    pub fn needs_subject(&self) -> bool { self.parts.iter().any(|p| p.enabled && p.shape.needs_subject()) }
    /// Replaces old depth parts with subject / background parts.
    pub fn migrate(&mut self) -> bool {
        let mut changed = false;
        for p in self.parts.iter_mut() {
            if let Some(n) = p.shape.migrated() {
                p.shape = n;
                changed = true;
            }
        }
        changed
    }
    pub fn from_depth(dm: &DepthMask) -> Mask {
        let mut p = MaskPart::new(MaskShape::Depth { from: dm.from, to: dm.to, feather: dm.feather }, MaskMode::Add);
        p.invert = dm.invert;
        Mask { id: Uuid::new_v4(), name: String::new(), parts: vec![p] }
    }
}

/// A layer's link to a document mask; `invert` uses everything outside it.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MaskRef {
    pub id: Uuid,
    #[serde(default)]
    pub invert: bool,
}

/// The mask a layer renders with (filled in by `resolve_masks`).
#[derive(Clone, Debug, PartialEq)]
pub struct ResolvedMask {
    pub mask: Mask,
    pub invert: bool,
}

/// Copies of `nodes` with each layer's mask looked up in `masks` (or taken from the copy it
/// carries), ready for the renderer.
pub fn resolve_masks(nodes: &[LayerNode], masks: &[Mask]) -> Vec<LayerNode> {
    nodes
        .iter()
        .map(|n| {
            let mut c = n.clone();
            let invert = n.mask.map(|r| r.invert).unwrap_or(false);
            let doc = n.mask.and_then(|r| masks.iter().find(|m| m.id == r.id));
            c.resolved_mask = if let Some(m) = doc {
                Some(ResolvedMask { mask: m.clone(), invert })
            } else if let Some(e) = &n.embedded_mask {
                Some(ResolvedMask { mask: e.clone(), invert })
            } else {
                n.depth_mask.as_ref().filter(|d| d.enabled).map(|d| ResolvedMask { mask: Mask::from_depth(d), invert: false })
            }
            .filter(|r| r.mask.is_active());
            c.children = resolve_masks(&n.children, masks);
            c
        })
        .collect()
}

impl LayerNode {
    pub fn effect(id: &str, name: Option<String>, params: Option<Params>) -> LayerNode {
        let eff = crate::effects::effect(id);
        let mut p = params.unwrap_or_default();
        if let Some(e) = eff {
            for def in &e.params {
                if p.get(&def.key).is_none() {
                    if let Some(d) = def.default_value() { p.set(&def.key, d); }
                }
            }
        }
        let name = name.unwrap_or_else(|| eff.map(|e| crate::l10n::tr(e.name())).unwrap_or_else(|| id.to_string()));
        LayerNode {
            id: Uuid::new_v4(),
            name,
            is_group: false,
            effect_id: id.into(),
            params: p,
            enabled: true,
            opacity: 1.0,
            blend: eff.map(|e| e.default_blend).unwrap_or_default(),
            expanded: true,
            children: vec![],
            depth_mask: None,
            mask: None,
            embedded_mask: None,
            resolved_mask: None,
            label: None,
        }
    }

    pub fn group(name: &str, children: Vec<LayerNode>) -> LayerNode {
        LayerNode {
            id: Uuid::new_v4(),
            name: name.into(),
            is_group: true,
            effect_id: String::new(),
            params: Params::default(),
            enabled: true,
            opacity: 1.0,
            blend: BlendMode::Normal,
            expanded: true,
            children,
            depth_mask: None,
            mask: None,
            embedded_mask: None,
            resolved_mask: None,
            label: None,
        }
    }

    /// Hash of the rendering-relevant state (ignores name / expansion).
    /// What the effect's own output depends on (not its mask, opacity or blend): lets the
    /// renderer reuse it while only the mask changes (painting, dragging a gradient).
    pub fn effect_hash<H: Hasher>(&self, h: &mut H) {
        self.effect_id.hash(h);
        self.params.hash_into(h);
    }

    pub fn render_hash<H: Hasher>(&self, h: &mut H) {
        self.is_group.hash(h);
        self.effect_id.hash(h);
        self.params.hash_into(h);
        self.enabled.hash(h);
        self.opacity.to_bits().hash(h);
        self.blend.hash(h);
        if let Some(m) = &self.depth_mask { m.hash_into(h); }
        if let Some(m) = &self.mask { m.id.hash(h); m.invert.hash(h); }
        if let Some(m) = &self.embedded_mask { m.hash_into(h); }
        if let Some(r) = &self.resolved_mask { r.mask.hash_into(h); r.invert.hash(h); }
        for c in &self.children { c.render_hash(h); }
    }

    /// Fresh copy with new ids everywhere (used for duplicate / presets).
    pub fn reidentified(&self) -> LayerNode {
        let mut n = self.clone();
        n.id = Uuid::new_v4();
        n.children = self.children.iter().map(|c| c.reidentified()).collect();
        n
    }
}

/// Read-only tree queries (work on slices and vectors).
pub trait LayerTreeRead {
    fn find(&self, id: Uuid) -> Option<&LayerNode>;
    fn location(&self, id: Uuid) -> Option<(Option<Uuid>, usize)>;
    fn contains_inside(&self, id: Uuid, ancestor: Uuid) -> bool;
    fn flattened(&self) -> Vec<(LayerNode, usize)>;
    fn all_effect_ids(&self) -> Vec<String>;
}

/// Tree edits.
pub trait LayerTree: LayerTreeRead {
    fn update(&mut self, id: Uuid, body: &mut dyn FnMut(&mut LayerNode)) -> bool;
    fn remove_node(&mut self, id: Uuid) -> Option<LayerNode>;
    fn insert_node(&mut self, node: LayerNode, parent: Option<Uuid>, index: usize);
}

fn location_in(nodes: &[LayerNode], id: Uuid, parent: Option<Uuid>) -> Option<(Option<Uuid>, usize)> {
    if let Some(i) = nodes.iter().position(|n| n.id == id) { return Some((parent, i)); }
    for n in nodes {
        if let Some(l) = location_in(&n.children, id, Some(n.id)) { return Some(l); }
    }
    None
}

fn flatten_into(nodes: &[LayerNode], depth: usize, out: &mut Vec<(LayerNode, usize)>) {
    for n in nodes {
        out.push((n.clone(), depth));
        if n.is_group && n.expanded { flatten_into(&n.children, depth + 1, out); }
    }
}

impl LayerTreeRead for [LayerNode] {
    fn find(&self, id: Uuid) -> Option<&LayerNode> {
        for n in self {
            if n.id == id { return Some(n); }
            if let Some(f) = n.children.find(id) { return Some(f); }
        }
        None
    }
    fn location(&self, id: Uuid) -> Option<(Option<Uuid>, usize)> { location_in(self, id, None) }
    fn contains_inside(&self, id: Uuid, ancestor: Uuid) -> bool {
        self.find(ancestor).map(|a| a.children.find(id).is_some()).unwrap_or(false)
    }
    fn flattened(&self) -> Vec<(LayerNode, usize)> {
        let mut v = vec![];
        flatten_into(self, 0, &mut v);
        v
    }
    fn all_effect_ids(&self) -> Vec<String> {
        self.iter().flat_map(|n| if n.is_group { n.children.all_effect_ids() } else { vec![n.effect_id.clone()] }).collect()
    }
}

impl LayerTreeRead for Vec<LayerNode> {
    fn find(&self, id: Uuid) -> Option<&LayerNode> { self.as_slice().find(id) }
    fn location(&self, id: Uuid) -> Option<(Option<Uuid>, usize)> { self.as_slice().location(id) }
    fn contains_inside(&self, id: Uuid, ancestor: Uuid) -> bool { self.as_slice().contains_inside(id, ancestor) }
    fn flattened(&self) -> Vec<(LayerNode, usize)> { self.as_slice().flattened() }
    fn all_effect_ids(&self) -> Vec<String> { self.as_slice().all_effect_ids() }
}

impl LayerTree for Vec<LayerNode> {
    fn update(&mut self, id: Uuid, body: &mut dyn FnMut(&mut LayerNode)) -> bool {
        for n in self.iter_mut() {
            if n.id == id { body(n); return true; }
            if n.children.update(id, body) { return true; }
        }
        false
    }
    fn remove_node(&mut self, id: Uuid) -> Option<LayerNode> {
        if let Some(i) = self.iter().position(|n| n.id == id) { return Some(self.remove(i)); }
        for n in self.iter_mut() {
            if let Some(r) = n.children.remove_node(id) { return Some(r); }
        }
        None
    }
    fn insert_node(&mut self, node: LayerNode, parent: Option<Uuid>, index: usize) {
        match parent {
            Some(p) => {
                let mut node = Some(node);
                self.update(p, &mut |pn| {
                    let i = index.min(pn.children.len());
                    if let Some(n) = node.take() { pn.children.insert(i, n); }
                });
            }
            None => {
                let i = index.min(self.len());
                self.insert(i, node);
            }
        }
    }
}

// MARK: - Document

/// Normalized crop rect (0..1 in source image space, origin top-left).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct CropRect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Default for CropRect {
    fn default() -> Self { CropRect { x: 0.0, y: 0.0, w: 1.0, h: 1.0 } }
}

impl CropRect {
    pub fn is_full(&self) -> bool { self.x <= 0.0001 && self.y <= 0.0001 && self.w >= 0.9999 && self.h >= 0.9999 }
    /// (x, y, w, h) in pixels.
    pub fn pixel_rect(&self, width: usize, height: usize) -> (f64, f64, f64, f64) {
        (
            (self.x * width as f64).round(),
            (self.y * height as f64).round(),
            (self.w * width as f64).round().max(1.0),
            (self.h * height as f64).round().max(1.0),
        )
    }
    fn hash_into<H: Hasher>(&self, h: &mut H) {
        for v in [self.x, self.y, self.w, self.h] { v.to_bits().hash(h); }
    }
}

pub struct CanvasRatio {
    pub id: &'static str,
    pub label: &'static str,
    pub w: f64,
    pub h: f64,
    pub group: &'static str,
}

/// Fits the (processed) image into a canvas of another aspect ratio, adding borders.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct CanvasSpec {
    pub enabled: bool,
    pub ratio: String,
    pub custom_w: f64,
    pub custom_h: f64,
    pub fill: String,
    pub color: Rgba,
    pub color2: Rgba,
    pub padding: f64,
    pub offset_x: f64,
    pub offset_y: f64,
    pub radius: f64,
    pub shadow: f64,
    pub blur: f64,
}

impl Default for CanvasSpec {
    fn default() -> Self {
        CanvasSpec {
            enabled: true,
            ratio: "4:5".into(),
            custom_w: 4.0,
            custom_h: 5.0,
            fill: "color".into(),
            color: Rgba::hex("#FFFFFF"),
            color2: Rgba::hex("#E9E6DF"),
            padding: 4.0,
            offset_x: 0.0,
            offset_y: 0.0,
            radius: 0.0,
            shadow: 0.0,
            blur: 60.0,
        }
    }
}

pub const CANVAS_RATIOS: &[CanvasRatio] = &[
    CanvasRatio { id: "4:5", label: "4:5 · Instagram Portrait", w: 4.0, h: 5.0, group: "Social" },
    CanvasRatio { id: "1:1", label: "1:1 · Square", w: 1.0, h: 1.0, group: "Social" },
    CanvasRatio { id: "9:16", label: "9:16 · Story / Reels", w: 9.0, h: 16.0, group: "Social" },
    CanvasRatio { id: "3:4", label: "3:4 · Instagram (new)", w: 3.0, h: 4.0, group: "Social" },
    CanvasRatio { id: "1.91:1", label: "1.91:1 · Landscape Post", w: 1.91, h: 1.0, group: "Social" },
    CanvasRatio { id: "16:9", label: "16:9 · Widescreen", w: 16.0, h: 9.0, group: "Screen" },
    CanvasRatio { id: "4:3", label: "4:3", w: 4.0, h: 3.0, group: "Screen" },
    CanvasRatio { id: "21:9", label: "21:9 · Ultrawide", w: 21.0, h: 9.0, group: "Screen" },
    CanvasRatio { id: "2:3", label: "2:3 · Print Portrait", w: 2.0, h: 3.0, group: "Print" },
    CanvasRatio { id: "3:2", label: "3:2 · Print Landscape", w: 3.0, h: 2.0, group: "Print" },
    CanvasRatio { id: "5:7", label: "5:7 · Print", w: 5.0, h: 7.0, group: "Print" },
    CanvasRatio { id: "8:10", label: "8:10 · Print", w: 8.0, h: 10.0, group: "Print" },
    CanvasRatio { id: "A4", label: "A4 · Paper", w: 210.0, h: 297.0, group: "Print" },
    CanvasRatio { id: "custom", label: "Custom…", w: 0.0, h: 0.0, group: "Custom" },
];

impl CanvasSpec {
    pub fn aspect(&self) -> f64 {
        if self.ratio == "custom" { return self.custom_w.max(0.05) / self.custom_h.max(0.05); }
        match CANVAS_RATIOS.iter().find(|r| r.id == self.ratio) {
            Some(r) if r.h > 0.0 => r.w / r.h,
            _ => 0.8,
        }
    }

    /// Canvas size and the image rect (x, y, w, h) inside it, for an image of w×h pixels.
    pub fn layout(&self, w: f64, h: f64) -> ((f64, f64), (f64, f64, f64, f64)) {
        let a = self.aspect();
        let m = self.padding / 100.0 * w.max(h);
        let mut ww = (w + 2.0 * m).max((h + 2.0 * m) * a);
        let mut hh = ww / a;
        if hh < h + 2.0 * m {
            hh = h + 2.0 * m;
            ww = hh * a;
        }
        ww = ww.round();
        hh = hh.round();
        let (fx, fy) = ((ww - w) / 2.0, (hh - h) / 2.0);
        let (x, y) = (fx + fx * self.offset_x / 100.0, fy + fy * self.offset_y / 100.0);
        ((ww, hh), (x.round(), y.round(), w, h))
    }

    pub fn hash_into<H: Hasher>(&self, h: &mut H) {
        self.enabled.hash(h);
        self.ratio.hash(h);
        self.fill.hash(h);
        for v in [self.custom_w, self.custom_h, self.padding, self.offset_x, self.offset_y, self.radius, self.shadow, self.blur] {
            v.to_bits().hash(h);
        }
        self.color.hash_into(h);
        self.color2.hash_into(h);
    }
}

/// The editable state of a document. Value type so undo is a snapshot.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(from = "DocumentStateWire")]
pub struct DocumentState {
    #[serde(default)]
    pub layers: Vec<LayerNode>,
    #[serde(default)]
    pub crop: CropRect,
    /// Aspect-ratio canvas with borders (None = off).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub canvas: Option<CanvasSpec>,
    /// Masks of this image (Masks tool); layers point to them.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub masks: Vec<Mask>,
    /// Picked (flag, P / U) and star rating 0–5 (0.9.3, filmstrip filters).
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub flag: bool,
    #[serde(default, skip_serializing_if = "is_zero_u8")]
    pub rating: u8,
    /// Rejected (X, 1.0). Picking clears it and the other way round.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub reject: bool,
    /// Color label (1.0): "red", "yellow", "green", "blue", "purple" or empty.
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub label: String,
}

fn is_zero_u8(v: &u8) -> bool { *v == 0 }

#[derive(Deserialize)]
struct DocumentStateWire {
    #[serde(default)]
    layers: Vec<LayerNode>,
    #[serde(default)]
    crop: CropRect,
    #[serde(default)]
    canvas: Option<CanvasSpec>,
    #[serde(default)]
    masks: Vec<Mask>,
    #[serde(default)]
    flag: bool,
    #[serde(default)]
    rating: u8,
    #[serde(default)]
    reject: bool,
    #[serde(default)]
    label: String,
}

impl From<DocumentStateWire> for DocumentState {
    fn from(w: DocumentStateWire) -> DocumentState {
        let mut s = DocumentState { layers: w.layers, crop: w.crop, canvas: w.canvas, masks: w.masks, flag: w.flag && !w.reject, rating: w.rating.min(5), reject: w.reject, label: w.label };
        s.adopt_masks();
        s
    }
}

impl DocumentState {
    pub fn active_canvas(&self) -> Option<&CanvasSpec> { self.canvas.as_ref().filter(|c| c.enabled) }
    /// Has edits that change the picture (flags, stars and labels don't count).
    pub fn is_edited(&self) -> bool { !self.layers.is_empty() || !self.crop.is_full() || self.active_canvas().is_some() }
    /// Flag as stored in the album: 1 picked, -1 rejected, 0 none.
    pub fn flag_value(&self) -> i64 { if self.flag { 1 } else if self.reject { -1 } else { 0 } }
    pub fn hash_value(&self) -> u64 {
        let mut h = std::collections::hash_map::DefaultHasher::new();
        self.layers.len().hash(&mut h);
        for l in &self.render_layers() {
            l.render_hash(&mut h);
        }
        self.crop.hash_into(&mut h);
        if let Some(c) = &self.canvas {
            c.hash_into(&mut h);
        }
        h.finish()
    }

    /// The layers with their masks resolved, for rendering.
    pub fn render_layers(&self) -> Vec<LayerNode> { resolve_masks(&self.layers, &self.masks) }

    pub fn mask(&self, id: Uuid) -> Option<&Mask> { self.masks.iter().find(|m| m.id == id) }

    /// Layers (anywhere in the tree) limited by mask `id`.
    pub fn layers_using(&self, id: Uuid) -> Vec<Uuid> {
        fn walk(nodes: &[LayerNode], id: Uuid, out: &mut Vec<Uuid>) {
            for n in nodes {
                if n.mask.map(|m| m.id == id).unwrap_or(false) {
                    out.push(n.id);
                }
                walk(&n.children, id, out);
            }
        }
        let mut v = vec![];
        walk(&self.layers, id, &mut v);
        v
    }

    /// A name no other mask uses ("Mask 1", "Mask 2"…).
    pub fn new_mask_name(&self, base: &str) -> String {
        (1..1000).map(|i| format!("{base} {i}")).find(|n| !self.masks.iter().any(|m| &m.name == n)).unwrap_or_else(|| base.to_string())
    }

    /// Adds `m` (or finds a mask with the same selection) and returns its id.
    fn intern_mask(&mut self, mut m: Mask) -> Uuid {
        if let Some(e) = self.masks.iter().find(|e| e.same_selection(&m)) {
            return e.id;
        }
        if m.id.is_nil() || self.masks.iter().any(|e| e.id == m.id) {
            m.id = Uuid::new_v4();
        }
        if m.name.trim().is_empty() || self.masks.iter().any(|e| e.name == m.name) {
            let base = if m.name.trim().is_empty() { crate::l10n::tr("Mask") } else { m.name.clone() };
            m.name = self.new_mask_name(&base);
        }
        let id = m.id;
        self.masks.push(m);
        id
    }

    /// Turns masks that layers carry (old per-layer depth masks, copies inside presets / pasted
    /// layers) into document masks, and drops links to masks that no longer exist.
    pub fn adopt_masks(&mut self) {
        strip_removed(&mut self.layers);
        fn needs(nodes: &[LayerNode], masks: &[Mask]) -> bool {
            nodes.iter().any(|n| {
                n.embedded_mask.is_some()
                    || n.depth_mask.is_some()
                    || n.params.values.contains_key("depthBias")
                    || n.mask.map(|r| !masks.iter().any(|m| m.id == r.id)).unwrap_or(false)
                    || needs(&n.children, masks)
            })
        }
        fn walk(nodes: &mut [LayerNode], s: &mut DocumentState) {
            for n in nodes.iter_mut() {
                let known = n.mask.map(|r| s.masks.iter().any(|m| m.id == r.id)).unwrap_or(false);
                if !known {
                    let invert = n.mask.map(|r| r.invert).unwrap_or(false);
                    n.mask = None;
                    if let Some(e) = n.embedded_mask.take() {
                        let mut e = e;
                        e.migrate();
                        let id = s.intern_mask(e);
                        n.mask = Some(MaskRef { id, invert });
                    } else if let Some(d) = n.depth_mask.clone().filter(|d| d.enabled) {
                        let mut m = Mask::from_depth(&d);
                        m.migrate();
                        m.name = crate::l10n::tr(m.parts.first().map(|p| p.shape.kind_label()).unwrap_or("Mask"));
                        let id = s.intern_mask(m);
                        n.mask = Some(MaskRef { id, invert: false });
                    }
                }
                n.embedded_mask = None;
                n.depth_mask = None;
                where_to_mask(n, s);
                walk(&mut n.children, s);
            }
        }
        for m in self.masks.iter_mut() {
            m.migrate();
        }
        if !needs(&self.layers, &self.masks) {
            return;
        }
        let mut layers = std::mem::take(&mut self.layers);
        walk(&mut layers, self);
        self.layers = layers;
    }

    /// Copies of `nodes` that carry their masks along (presets, the clipboard and settings synced
    /// to other images).
    pub fn portable(&self, nodes: &[LayerNode]) -> Vec<LayerNode> {
        nodes
            .iter()
            .map(|n| {
                let mut c = n.clone();
                c.embedded_mask = n.mask.and_then(|r| self.mask(r.id).cloned());
                c.children = self.portable(&n.children);
                c
            })
            .collect()
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProjectManifest {
    #[serde(default = "one_i")]
    pub version: i64,
    #[serde(default = "app_name")]
    pub app: String,
    pub original_file_name: String,
    pub state: DocumentState,
}

fn one_i() -> i64 { 1 }
fn app_name() -> String { "EFFECTOR".into() }

#[cfg(test)]
mod migration_tests {
    use super::*;

    #[test]
    fn split_tone_layers_open_as_color_grading() {
        let mut n = LayerNode::group("Split Tone", vec![]);
        n.is_group = false;
        n.effect_id = "splittone".into();
        n.params.set("shadowAmt", ParamValue::Number(42.0));
        let json = serde_json::to_string(&vec![LayerNode::group("g", vec![n])]).unwrap();
        let back: Vec<LayerNode> = serde_json::from_str(&json).unwrap();
        let c = &back[0].children[0];
        assert_eq!(c.effect_id, "colorgrade");
        assert_eq!(c.params.choice("mode"), "split");
        assert_eq!(c.params.num("shadowAmt", 0.0), 42.0);
    }

    #[test]
    fn depth_ranges_become_subject_or_background() {
        let mut m = Mask { id: Uuid::new_v4(), name: "m".into(), parts: vec![
            MaskPart::new(MaskShape::Depth { from: 0.55, to: 1.0, feather: 0.1 }, MaskMode::Add),
            MaskPart::new(MaskShape::Depth { from: 0.0, to: 0.42, feather: 0.1 }, MaskMode::Add),
        ] };
        assert!(m.migrate());
        assert!(matches!(m.parts[0].shape, MaskShape::Subject { .. }));
        assert!(matches!(m.parts[1].shape, MaskShape::Background { .. }));
        assert!(!m.migrate());
    }

    #[test]
    fn brush_paints_and_erases() {
        let crop = CropRect::default();
        let paint = BrushStroke { erase: false, size: 0.1, feather: 0.0, flow: 1.0, points: vec![[0.5, 0.5]] };
        let c = crate::brush::raster(&[paint.clone()], 100, 100, &crop, (1.0, 1.0));
        assert!(c[50 * 100 + 50] > 0.99 && c[5 * 100 + 5] == 0.0);
        let erase = BrushStroke { erase: true, ..paint };
        let c = crate::brush::raster(&[BrushStroke { erase: false, ..erase.clone() }, erase], 100, 100, &crop, (1.0, 1.0));
        assert!(c[50 * 100 + 50] < 0.01);
    }

    #[test]
    fn old_depth_masks_become_document_masks() {
        let mut a = LayerNode::effect("grain", None, None);
        a.depth_mask = Some(DepthMask { enabled: true, from: 0.1, to: 0.5, feather: 0.1, invert: false });
        let mut b = LayerNode::effect("blur", None, None);
        b.depth_mask = Some(DepthMask { enabled: true, from: 0.1, to: 0.5, feather: 0.1, invert: false });
        let mut c = LayerNode::effect("glow", None, None);
        c.depth_mask = Some(DepthMask { enabled: false, ..Default::default() });
        let old = DocumentState { layers: vec![a, b, c], ..Default::default() };
        let json = serde_json::to_string(&old).unwrap();
        let st: DocumentState = serde_json::from_str(&json).unwrap();
        assert_eq!(st.masks.len(), 1, "same selection shares one mask");
        assert_eq!(st.layers[0].mask.map(|r| r.id), Some(st.masks[0].id));
        assert_eq!(st.layers[1].mask.map(|r| r.id), Some(st.masks[0].id));
        assert!(st.layers[2].mask.is_none(), "a disabled old mask is dropped");
        assert!(st.layers.iter().all(|l| l.depth_mask.is_none()));
        let r = st.render_layers();
        assert!(r[0].resolved_mask.is_some() && r[2].resolved_mask.is_none());
        // saving writes the new format only
        let again = serde_json::to_string(&st).unwrap();
        assert!(!again.contains("depthMask") && again.contains("masks"));
    }

    #[test]
    fn masks_travel_with_layers() {
        let mut src = DocumentState::default();
        let mut l = LayerNode::effect("grain", None, None);
        let m = Mask { id: Uuid::new_v4(), name: "Sky".into(), parts: vec![MaskPart::new(MaskShape::Depth { from: 0.0, to: 0.3, feather: 0.1 }, MaskMode::Add)] };
        l.mask = Some(MaskRef { id: m.id, invert: true });
        src.masks.push(m);
        src.layers.push(l);
        // into another image (preset / paste / sync)
        let carried = src.portable(&src.layers);
        let mut dst = DocumentState::default();
        dst.layers = carried.iter().map(|n| n.reidentified()).collect();
        dst.adopt_masks();
        assert_eq!(dst.masks.len(), 1);
        assert_eq!(dst.masks[0].name, "Sky");
        assert_eq!(dst.layers[0].mask.map(|r| r.invert), Some(true));
        assert!(dst.layers[0].embedded_mask.is_none());
        // back into the same image: no duplicate mask
        let mut same = src.clone();
        same.layers.extend(src.portable(&src.layers).iter().map(|n| n.reidentified()));
        same.adopt_masks();
        assert_eq!(same.masks.len(), 1);
    }
}

// MARK: - Removed effects (0.9.1)

/// Effects taken out of the app: (id, name). Layers using them are dropped when a project,
/// preset or session is read, and the app says so once.
pub const REMOVED_EFFECTS: &[(&str, &str)] = &[("fog", "Fog & Haze")];

fn removed_seen() -> &'static std::sync::Mutex<Vec<&'static str>> {
    static S: std::sync::OnceLock<std::sync::Mutex<Vec<&'static str>>> = std::sync::OnceLock::new();
    S.get_or_init(Default::default)
}

/// Drops layers of removed effects (also inside groups). True when something was dropped.
pub fn strip_removed(nodes: &mut Vec<LayerNode>) -> bool {
    let mut any = false;
    nodes.retain(|n| {
        if n.is_group {
            return true;
        }
        match REMOVED_EFFECTS.iter().find(|(id, _)| *id == n.effect_id) {
            Some((_, name)) => {
                let mut seen = removed_seen().lock().unwrap_or_else(|e| e.into_inner());
                if !seen.contains(name) {
                    seen.push(name);
                }
                any = true;
                false
            }
            None => true,
        }
    });
    for n in nodes.iter_mut() {
        if n.is_group {
            any |= strip_removed(&mut n.children);
        }
    }
    any
}

/// Names of removed effects dropped since the last call (for a one-time notice).
pub fn take_removed_notice() -> Vec<&'static str> { std::mem::take(&mut *removed_seen().lock().unwrap_or_else(|e| e.into_inner())) }

/// The per-effect "Where" setting (Subject / Background, removed in 0.9.2) becomes a Subject or
/// Background mask; when the layer already had a mask, the new one is that mask ∩ subject /
/// background. The old "Amount" (how much of the effect stayed on the other side) has no mask
/// equivalent and is dropped.
fn where_to_mask(n: &mut LayerNode, s: &mut DocumentState) {
    let bias = n.params.choice_or("depthBias", "off");
    n.params.values.remove("depthBias");
    n.params.values.remove("depthBiasAmount");
    if n.is_group {
        return;
    }
    let shape = match bias.as_str() {
        "near" => MaskShape::subject_default(),
        "far" => MaskShape::background_default(),
        _ => return,
    };
    let label = crate::l10n::tr(shape.kind_label());
    let existing = n.mask.and_then(|r| s.mask(r.id).cloned().map(|m| (m, r.invert)));
    let m = match existing {
        // an inverted link can't be combined part by part: keep it as it was
        Some((_, true)) => return,
        Some((mut m, false)) => {
            m.id = Uuid::nil();
            m.name = format!("{} ∩ {}", m.name, label);
            m.parts.push(MaskPart::new(shape, MaskMode::Intersect));
            m
        }
        None => Mask { id: Uuid::nil(), name: label, parts: vec![MaskPart::new(shape, MaskMode::Add)] },
    };
    let id = s.intern_mask(m);
    n.mask = Some(MaskRef { id, invert: false });
}

#[cfg(test)]
mod where_tests {
    use super::*;

    #[test]
    fn old_where_setting_becomes_a_mask() {
        let mut p = Params::default();
        p.set("depthBias", ParamValue::Choice("far".into()));
        p.set("depthBiasAmount", ParamValue::Number(80.0));
        let mut s = DocumentState { layers: vec![LayerNode::effect("grain", None, Some(p))], ..Default::default() };
        s.adopt_masks();
        let n = &s.layers[0];
        assert!(!n.params.values.contains_key("depthBias") && !n.params.values.contains_key("depthBiasAmount"));
        let m = s.mask(n.mask.expect("mask").id).expect("document mask");
        assert!(matches!(m.parts[0].shape, MaskShape::Background { .. }));
        // "everywhere" just loses the setting
        let mut p = Params::default();
        p.set("depthBias", ParamValue::Choice("off".into()));
        let mut s = DocumentState { layers: vec![LayerNode::effect("grain", None, Some(p))], ..Default::default() };
        s.adopt_masks();
        assert!(s.layers[0].mask.is_none() && s.masks.is_empty());
    }
}
