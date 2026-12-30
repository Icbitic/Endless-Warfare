//! Cache identities describe input dependencies, not a player's revision.
//! The two seabed modes differ everywhere. Within each mode, a coastline
//! depends only on the regional fields contributing to that particular page.
use super::*;
use crate::{SURVEY_VERSION, VERSION};
use sha2::{Digest, Sha256};

pub(super) fn basin(seed: i64, original: bool) -> [u8; 32] {
    Sha256::new()
        .chain_update(b"bed-v1")
        .chain_update(SURVEY_VERSION.to_le_bytes())
        .chain_update(seed.to_le_bytes())
        .chain_update([original as u8])
        .finalize()
        .into()
}

pub(super) fn region(bed: &[u8; 32], p: &Parameters) -> [u8; 32] {
    let mut h = Sha256::new().chain_update(b"field-v1").chain_update(bed);
    for i in [
        p.center.x,
        p.center.y,
        p.reach,
        p.land_seed,
        p.family,
        p.composition,
    ] {
        h.update(i.to_le_bytes());
    }
    for v in [p.bearing.unwrap_or(f64::INFINITY), p.scale, p.erosion] {
        h.update(v.to_le_bytes());
    }
    h.finalize().into()
}

pub(super) fn chunks(bed: &[u8; 32], saved: &BTreeMap<String, i32>) -> Sha256 {
    let mut h = Sha256::new()
        .chain_update(b"base-v1")
        .chain_update(bed)
        .chain_update(VERSION.to_le_bytes())
        .chain_update(crate::content::FINGERPRINT);
    for (key, version) in saved {
        h.update((key.len() as u64).to_le_bytes());
        h.update(key);
        h.update(version.to_le_bytes());
    }
    h
}

impl Page {
    /// Stable order shared by the welcome index and the bundled atlas.
    pub fn archive_addresses() -> impl Iterator<Item = (i32, i32, i32)> {
        const STEP: i32 = 256;
        const SPAN: i32 = 128 * STEP;
        const DX: i32 = CIRCUMFERENCE / (2 * SPAN);
        const DY: i32 = HALF_HEIGHT / SPAN;
        (-DY..DY)
            .flat_map(|y| (-DX..DX).map(move |x| (STEP, x, y)))
            .chain([(0, 0, 0), (-4, 0, 0)])
    }
}

impl World {
    /// Row-major coastline pages, then basin and names. No sampling here.
    pub fn survey_keys(&self) -> &[String] {
        self.survey_keys.get_or_init(|| {
            Page::archive_addresses()
                .map(|(step, x, y)| {
                    if step == 0 {
                        return format!("{:x}", Sha256::digest(self.bed_key));
                    }
                    if step == -4 {
                        return format!("{:x}", Sha256::digest(names::page(&self.layout)));
                    }
                    let span = 128 * step;
                    let mut h = Sha256::new().chain_update(b"coast-v1");
                    for a in self.layout.query(ivec2(x, y) * span, span, 0) {
                        let p = self.layout.get(a).expect("planned region");
                        h.update(region(&self.bed_key, &p));
                    }
                    format!("{:x}", h.finalize())
                })
                .collect()
        })
    }
}
