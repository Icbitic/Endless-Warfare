//! Regional building traditions follow coastal geography and climate.
use crate::{
    archipelago::distance_squared,
    decoration::{Climate, Terrain},
    random::Rng,
    region::*,
    sites::{
        Site,
        streets::{self, Frontage},
    },
    world::Cell,
};
mod districts;
mod plans;
use glam::{IVec2, ivec2};
use plans::{Plan, frontage};
use serde::Deserialize;
use std::{collections::HashMap, sync::LazyLock};

#[derive(Clone, Copy, Deserialize)]
#[serde(rename_all = "lowercase")]
enum Setting {
    Tropic,
    River,
    Sun,
    Mild,
    High,
    Cold,
}
#[derive(Deserialize)]
struct Tradition {
    id: String,
    industry: String,
    climate: Setting,
    latitude: [i32; 2],
    plan: Plan,
}

// IDs are one-based row numbers, shared with the client's fixture table.
static STYLES: LazyLock<Vec<Tradition>> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../data/traditions.json")).expect("building traditions")
});

mod previous;
mod regions;
pub(super) use districts::{courts, extend, furnish, industry, market, neighbourhoods};
pub(super) use previous::prior_furnish;
pub(crate) use previous::saved_routes;
pub(super) use regions::{assign, border};

// The first six nonzero finishes are the common building materials.
// The existing finish byte selects a complete set of matching surfaces.
// Fixture IDs, layer IDs, collision and the nine-byte cell remain unchanged.
const COMMON: u8 = 6;

fn finish(t: &mut Terrain, site: &Site, id: u8) {
    for pos in site.positions() {
        let c = &mut t.cells[index(pos, t.side)];
        if c[4] == 9 || matches!(c[2], 5..=7) {
            c[7] = COMMON + id;
        }
    }
}

#[cfg(test)]
mod tests;
