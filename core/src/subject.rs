//! Mobile v1: no subject detection (the desktop's ONNX model and `tract` are not shipped).
//! The types stay so the renderer and the effects compile unchanged; there is never a matte, and
//! the effects that use the subject fall back to their 2D mode, as on the desktop without a model.
//! A later version can fill the matte with the iOS Vision framework.

use std::sync::Arc;

use crate::imageio::SourceImage;
use crate::model::{CropRect, LayerNode};

/// A computed subject matte (whole image).
pub struct Matte {
    pub w: usize,
    pub h: usize,
    /// row-major, 0..1, 1 = subject
    pub data: Vec<f32>,
}

/// What the renderer needs to use the subject matte for one render.
#[derive(Clone)]
pub struct SubjectSrc {
    pub map: Arc<Matte>,
    pub crop: CropRect,
}

/// Always `None` in v1.
pub fn for_render(_src: &SourceImage, _crop: &CropRect, _layers: &[LayerNode], _blocking: bool) -> Option<SubjectSrc> { None }
