//! The source image and its GPU upload, and pixel read-back / encoding.
//! Mobile: iOS decodes the photo (HEIC/JPEG, orientation applied, converted to sRGB) and hands the
//! engine 8-bit RGBA (`from_rgba8`). `load_path` decodes JPEG/PNG with the `image` crate, only for
//! the engine's tests and tools on the Mac.

use std::path::Path;
use std::sync::Arc;

use image::{DynamicImage, ImageDecoder};

use crate::gpu::{Ctx, T};
use crate::model::CropRect;

/// Decoded pixels: 8-bit or 16-bit straight-alpha RGBA, sRGB-encoded.
pub enum Pixels {
    Rgba8(Vec<u8>),
    Rgba16(Vec<u16>),
}

/// The original image of a document.
pub struct SourceImage {
    pub pixels: Pixels,
    pub width: usize,
    pub height: usize,
    /// Original file bytes when known (tests read the capture date from them; the app passes it).
    pub data: Arc<Vec<u8>>,
    pub file_name: String,
    pub id: uuid::Uuid,
    pub has_alpha: bool,
    pub kind: String,
}

impl SourceImage {
    /// JPEG / PNG file, orientation applied (tests and tools; the app decodes with iOS).
    pub fn load_path(path: &Path) -> Result<SourceImage, String> {
        let data = std::fs::read(path).map_err(|e| e.to_string())?;
        let reader = image::ImageReader::new(std::io::Cursor::new(&data)).with_guessed_format().map_err(|e| e.to_string())?;
        let mut dec = reader.into_decoder().map_err(|_| String::from("This image could not be opened."))?;
        let orientation = dec.orientation().unwrap_or(image::metadata::Orientation::NoTransforms);
        let mut img = DynamicImage::from_decoder(dec).map_err(|_| String::from("This image could not be opened."))?;
        img.apply_orientation(orientation);
        let (w, h) = (img.width() as usize, img.height() as usize);
        let name = path.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_else(|| "Image".into());
        let mut s = from_rgba8(img.to_rgba8().into_raw(), w, h, &name);
        s.data = Arc::new(data);
        Ok(s)
    }

    /// Cropped size in original pixels.
    pub fn cropped_size(&self, crop: &CropRect) -> (usize, usize) {
        let r = crop.pixel_rect(self.width, self.height);
        (r.2 as usize, r.3 as usize)
    }

    /// Straight-alpha working texture of the cropped image at `scale`.
    pub fn make_texture(&self, crop: &CropRect, scale: f64) -> T {
        let g = crate::gpu::gpu();
        let (rx, ry, rw, rh) = crop.pixel_rect(self.width, self.height);
        let (x0, y0) = ((rx as usize).min(self.width - 1), (ry as usize).min(self.height - 1));
        let (cw, ch) = ((rw as usize).min(self.width - x0).max(1), (rh as usize).min(self.height - y0).max(1));
        let tw = ((rw * scale).round() as usize).max(1);
        let th = ((rh * scale).round() as usize).max(1);
        // keep the upload within the GPU limit (CPU pre-shrink for giant images)
        let max = g.max_dim as usize;
        let step = cw.max(ch).div_ceil(max).max(1);
        let (uw, uh) = (cw.div_ceil(step), ch.div_ceil(step));
        let up = match &self.pixels {
            Pixels::Rgba8(p) => {
                let mut buf = Vec::with_capacity(uw * uh * 4);
                for y in 0..uh {
                    let sy = y0 + (y * step).min(ch - 1);
                    for x in 0..uw {
                        let sx = x0 + (x * step).min(cw - 1);
                        let i = (sy * self.width + sx) * 4;
                        buf.extend_from_slice(&p[i..i + 4]);
                    }
                }
                g.texture_from_rgba8(&buf, uw, uh)
            }
            Pixels::Rgba16(p) => {
                let mut buf: Vec<f32> = Vec::with_capacity(uw * uh * 4);
                for y in 0..uh {
                    let sy = y0 + (y * step).min(ch - 1);
                    for x in 0..uw {
                        let sx = x0 + (x * step).min(cw - 1);
                        let i = (sy * self.width + sx) * 4;
                        for c in 0..4 {
                            buf.push(p[i + c] as f32 / 65535.0);
                        }
                    }
                }
                let mut ctx = Ctx::new(1.0, g.dummy_tex(), false);
                let t = ctx.upload(&buf, uw, uh);
                ctx.flush();
                t
            }
        };
        let mut ctx = Ctx::new(1.0, up.clone(), false);
        let full = ctx.apply("k_copy", &[&up], &[]);
        let out = ctx.resize(&full, tw, th, false);
        ctx.flush();
        out
    }

    /// Small rgba8 copy (for palette extraction / thumbnails).
    pub fn rgba8_thumbnail(&self, max_side: usize) -> (Vec<u8>, usize, usize) {
        let s = (max_side as f64 / self.width.max(self.height) as f64).min(1.0);
        let (w, h) = (((self.width as f64 * s) as usize).max(1), ((self.height as f64 * s) as usize).max(1));
        let mut out = Vec::with_capacity(w * h * 4);
        for y in 0..h {
            let sy = (y * self.height / h).min(self.height - 1);
            for x in 0..w {
                let sx = (x * self.width / w).min(self.width - 1);
                let i = (sy * self.width + sx) * 4;
                match &self.pixels {
                    Pixels::Rgba8(p) => out.extend_from_slice(&p[i..i + 4]),
                    Pixels::Rgba16(p) => out.extend((0..4).map(|c| (p[i + c] >> 8) as u8)),
                }
            }
        }
        (out, w, h)
    }
}

/// Pixels decoded by the system (8-bit straight-alpha RGBA, sRGB).
pub fn from_rgba8(rgba: Vec<u8>, w: usize, h: usize, file_name: &str) -> SourceImage {
    let has_alpha = rgba.chunks(4).any(|p| p[3] < 255);
    SourceImage {
        pixels: Pixels::Rgba8(rgba),
        width: w,
        height: h,
        data: Arc::new(vec![]),
        file_name: file_name.into(),
        id: uuid::Uuid::new_v4(),
        has_alpha,
        kind: "IMAGE".into(),
    }
}

/// Pixels without an "original file" (cached previews rendered with a photo's edits).
pub fn from_rgba8_light(rgba: Vec<u8>, w: usize, h: usize, file_name: &str) -> SourceImage {
    SourceImage { pixels: Pixels::Rgba8(rgba), width: w, height: h, data: Arc::new(vec![]), file_name: file_name.into(), id: uuid::Uuid::new_v4(), has_alpha: false, kind: "JPEG".into() }
}

// MARK: - Export

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize, Default)]
#[serde(rename_all = "lowercase")]
pub enum Format {
    #[default]
    Png,
    Jpg,
}

impl Format {
    pub fn ext(&self) -> &'static str { match self { Format::Png => "png", Format::Jpg => "jpg" } }
}

/// Straight-alpha rgba8 pixels of a texture.
pub fn read_rgba8(tex: &T) -> Vec<u8> {
    let mut ctx = Ctx::new(1.0, tex.clone(), true);
    let f = ctx.read_floats(tex);
    f.iter().map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8).collect()
}

pub fn encode(rgba: &[u8], w: usize, h: usize, format: Format, quality: f64, keep_alpha: bool) -> Result<Vec<u8>, String> {
    let flatten = |rgba: &[u8]| -> Vec<u8> {
        let mut out = Vec::with_capacity(w * h * 3);
        for p in rgba.chunks(4) {
            let a = p[3] as f32 / 255.0;
            for c in 0..3 {
                out.push((p[c] as f32 * a + 255.0 * (1.0 - a)).round() as u8);
            }
        }
        out
    };
    let mut out = vec![];
    match format {
        Format::Png => {
            let img: DynamicImage = if keep_alpha {
                DynamicImage::ImageRgba8(image::RgbaImage::from_raw(w as u32, h as u32, rgba.to_vec()).ok_or("bad size")?)
            } else {
                DynamicImage::ImageRgb8(image::RgbImage::from_raw(w as u32, h as u32, flatten(rgba)).ok_or("bad size")?)
            };
            img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).map_err(|e| e.to_string())?;
        }
        Format::Jpg => {
            let rgb = flatten(rgba);
            let q = ((quality.clamp(0.0, 1.0) * 100.0).round() as u8).clamp(1, 100);
            let enc = jpeg_encoder::Encoder::new(&mut out, q);
            enc.encode(&rgb, w as u16, h as u16, jpeg_encoder::ColorType::Rgb).map_err(|e| e.to_string())?;
        }
    }
    Ok(out)
}

pub fn write(tex: &T, path: &Path, format: Format, quality: f64, keep_alpha: bool) -> Result<(), String> {
    let rgba = read_rgba8(tex);
    let bytes = encode(&rgba, tex.width(), tex.height(), format, quality, keep_alpha)?;
    std::fs::write(path, bytes).map_err(|e| e.to_string())
}

pub fn png_data(tex: &T) -> Option<Vec<u8>> {
    let rgba = read_rgba8(tex);
    encode(&rgba, tex.width(), tex.height(), Format::Png, 1.0, true).ok()
}
