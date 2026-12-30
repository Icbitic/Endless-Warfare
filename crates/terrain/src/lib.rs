//! Engine-independent geography, cell materials and island ownership.
pub mod content;

pub const VERSION: i32 = 60;
/// Last generation to change the archived basin, region names or 256 m survey.
/// Keep MapPages.SURVEY_VERSION in sync when changing any of those pages.
pub const SURVEY_VERSION: i32 = 59;

pub fn profile() -> serde_json::Value {
    serde_json::json!({"pond_density":1.0,"mud_density":1.0,"beach_density":1.0,"ocean_density":1.0,
 "ocean_island_scale":0.5,"ocean_coast_complexity":1.0,"tree_density":0.28,"bush_density":0.035,
 "dead_tree_ratio":0.07,"tree_spacing":2.5,"rainforest_density":1.0,"forest_scale":56,
 "ruin_density":1.0,"starting_clearance":12,"max_ruins":256})
}

mod archipelago;
pub mod noise;
mod random;
pub mod region;
mod relief;
pub mod runtime;
mod seabed;

pub mod landscape;
pub mod surface;
mod world;
pub use world::{Chunk, Page, World};
pub mod decoration;
pub mod domain;
mod forest;
pub mod sites;
mod stories;
mod traditions;
