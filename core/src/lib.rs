//! Effector Mobile engine: the layer model, effects and GPU renderer of the Effector desktop app
//! (copied from 1.0.0, commit f70abb5), running on Metal through wgpu.

// Style lints of code kept as on the desktop (same shape there makes porting changes by hand easy).
#![allow(clippy::type_complexity, clippy::too_many_arguments, clippy::should_implement_trait, clippy::needless_range_loop, clippy::field_reassign_with_default)]

pub mod brush;
pub mod canvas;
pub mod effects;
pub mod exif;
pub mod gpu;
pub mod imageio;
pub mod lrpreset;
pub mod model;
pub mod overlay;
pub mod present;
pub mod presets;
pub mod renderer;
pub mod rendertest;
pub mod settings;
pub mod subject;
pub mod swatches;
pub mod textures;
pub mod worker;
pub mod ffi;

uniffi::setup_scaffolding!();
