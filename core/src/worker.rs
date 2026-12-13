//! Mobile: the cache keys of the desktop's render worker.

use uuid::Uuid;

use crate::model::CropRect;

/// Cache key of a source image with a crop (changes whenever the photo or the crop changes).
pub fn content_key(id: Uuid, crop: &CropRect) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    id.hash(&mut h);
    crop_key(crop).hash(&mut h);
    h.finish().max(1)
}

fn crop_key(c: &CropRect) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    for v in [c.x, c.y, c.w, c.h] {
        v.to_bits().hash(&mut h);
    }
    h.finish()
}
