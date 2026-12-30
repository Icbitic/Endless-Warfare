//! A history belongs to an island, not a render chunk. Place its traces after
//! authored towns and before the forest so roads, clearings and water agree.
use crate::{
    decoration::Terrain,
    landscape::stage,
    random::{Rng, hash},
    region::*,
    sites::{self, Site},
    world::{Cell, EMPTY},
};
use glam::{IVec2, ivec2};

mod places;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum History {
    Mine,
    Orchard,
    Storm,
    Caldera,
    Sanctuary,
    Wild,
    Port,
}

impl History {
    fn radius(self) -> i32 {
        match self {
            Self::Port | Self::Orchard => 12,
            Self::Mine => 11,
            Self::Storm => 8,
            _ => 10,
        }
    }
}

fn history(t: &Terrain, sites: &[Site], rng: &mut Rng) -> History {
    use History::*;
    let roll = rng.int(0, 99);
    let Some(first) = sites.first() else {
        // An uninhabited island never acquires paths or ruins in this pass.
        return if roll < 23 { Caldera } else { Wild };
    };
    let warm = t.climate.band < 3;
    match first.name {
        "pilgrim_camp" | "way_chapel" | "cloister" | "chapel" | "high_cairn" => Sanctuary,
        "tide_fort" | "storm_watch" | "lightkeepers_hut" | "signal_camp" => Storm,
        "field_press" | "farmstead" | "farm_compound" | "orchard_row" | "fruit_press"
        | "market_garden" | "harvest_croft" | "mill_yard"
            if warm =>
        {
            Orchard
        }
        "workshop_yard" | "kiln_terraces" | "lime_kiln" => Mine,
        "bread_market" | "exchange_square" | "guild_yard" | "timber_wharf" | "palm_market"
        | "netmakers_cove" | "toll_house" | "sail_loft" => Port,
        _ if sites.len() > 1 => Port,
        _ if first.kind == "village" && roll < 50 => Port,
        _ if !warm => [Storm, Mine, Caldera, Sanctuary][roll as usize % 4],
        _ => match roll {
            0..=22 => Mine,
            23..=47 => Orchard,
            48..=65 => Storm,
            66..=88 => Caldera,
            _ => Sanctuary,
        },
    }
}

pub(super) fn place(t: &mut Terrain, sites: &[Site], regional: bool) {
    if t.island.domain == 0 || t.dry.len() < 1024 {
        return;
    }
    let mut rng = Rng::new(stage(t.island.seed, 929) as u64);
    let story = history(t, sites, &mut rng);
    let radius = story.radius();
    let mut used = vec![];
    let count = (1 + t.dry.len() / 8500).min(6);
    for k in 0..count {
        let core = k == 0;
        let r = if core { radius } else { 5 };
        let Some(center) = locate(t, story, r, &used, sites, &mut rng) else {
            if core && let Some(p) = locate(t, story, 5, &used, sites, &mut rng) {
                t.history = Some(story);
                Patch::new(t, p, &mut rng).trace(story, 0);
            }
            break;
        };
        t.history = Some(story);
        if core && story == History::Port && t.pass.streets() {
            used.push(market_site(t, center, sites, &mut rng));
            continue;
        }
        used.push(center);
        let mut patch = Patch::new(t, center, &mut rng);
        if !core {
            patch.trace(story, k);
            continue;
        }
        let Some(streets) = patch.compose(story) else {
            continue;
        };
        if let Some((from, gate)) = sites
            .iter()
            .flat_map(Site::exits)
            .flat_map(|gate| streets.map(|end| (end, gate)))
            .min_by_key(|(end, gate)| (*gate - *end).length_squared())
        {
            if regional {
                if let Some(lane) = sites::streets::path(t, from, gate, None) {
                    sites::streets::pave(&mut t.cells, t.side, &lane, 2, 0);
                }
            } else {
                sites::connect(t, from, gate, true);
            }
        }
    }
}

// A promising piece of flat ground can be on the far side of an inlet or
// above an impassable slope. Try two other plots before settling for a
// small remnant of the trade. Only a connected market gets a full street.
fn market_site(t: &mut Terrain, first: IVec2, sites: &[Site], rng: &mut Rng) -> IVec2 {
    let story = History::Port;
    let radius = story.radius();
    let mut center = first;
    for attempt in 0..3 {
        if attempt > 0 {
            let Some(next) = locate(t, story, radius, &[], sites, rng) else {
                continue;
            };
            center = next;
        }
        let gates = Patch::new(t, center, rng).market();
        if sites::commons::connect_market(t, center, radius, gates, sites) {
            return center;
        }
        // locate requires an empty lot. Neither the market nor a failed
        // route changes elevation, ground material or any neighbouring lot.
        for offset in square(radius) {
            t.cells[index(center + offset, t.side)][1..].copy_from_slice(&EMPTY[1..]);
        }
    }
    Patch::new(t, first, rng).trace(story, 0);
    first
}

// Choose from dry footprints, scoring the actual surrounding relief and coast.
// Scores are evaluated only for a bounded, deterministic sample of candidates.
fn locate(
    t: &Terrain,
    story: History,
    r: i32,
    used: &[IVec2],
    sites: &[Site],
    rng: &mut Rng,
) -> Option<IVec2> {
    let mut best = None;
    let mut score = f32::NEG_INFINITY;
    let pad = IVec2::splat(r + 1);
    let core = used.is_empty();
    for _ in 0..if core { 288 } else { 96 } {
        let i = t.dry[rng.int(0, t.dry.len() as i32 - 1) as usize];
        let p = xy(i, t.side);
        if !inside(p - pad, t.side - 2 * (r + 1))
            || (p - t.center).length_squared() < (t.clear + 2 * r + 4).pow(2)
            || used.iter().any(|q| (*q - p).length_squared() < 32 * 32)
            || sites.iter().any(|s| {
                (s.origin - pad).cmple(p).all() && (s.origin + s.size + pad).cmpge(p).all()
            })
            || t.h[i] <= 0.
        {
            continue;
        }
        let h = t.h[i];
        let corners = [ivec2(-1, -1), ivec2(-1, 1), ivec2(1, -1), ivec2(1, 1)]
            .map(|d| t.h[index(p + d * r, t.side)]);
        if corners.iter().any(|z| *z <= 0.) {
            continue;
        }
        let slope = corners.iter().map(|z| (h - z).abs()).sum::<f32>() * 0.25;
        let coast = t.coast[i].min(16) as f32;
        let pool = t.pool[i].min(14) as f32;
        let wet = t.moisture[i] as f32;
        let mut s = rng.unit() * 4.;
        s += match story {
            History::Storm => -4. * coast + slope + h * 0.08,
            History::Port => -coast - slope * 2. - h * 0.07,
            History::Mine => h * 0.33 + slope * 0.6,
            History::Orchard => -slope * 2. + wet * 4. - h * 0.09 - pool * 0.45,
            History::Wild => wet * 8. - pool * 0.75 - h * 0.15 + coast * 0.6,
            History::Caldera if core => h * 0.21 + slope * 0.45 + coast * 0.35,
            History::Caldera => {
                if used.len() % 2 == 1 {
                    wet * 4. - h * 0.25
                } else {
                    h * 0.27
                }
            }
            History::Sanctuary => h * 0.16 - slope + coast * 0.48,
        };
        // One clue within a short walk of the protected start, with the
        // remaining pockets free to follow the best sites across the island.
        if used.len() == 1 {
            s -= (t.center - p).as_vec2().length() * 0.42;
        }
        if core && let Some(v) = sites.first() {
            let distance = (v.origin + v.size / 2 - p).as_vec2().length();
            s -= distance
                * match story {
                    History::Port => 0.36,
                    History::Orchard | History::Mine => 0.12,
                    _ => 0.02,
                };
        }
        if s <= score
            || square(r).any(|d| {
                let c = t.cells[index(p + d, t.side)];
                c[0] == 1 || c[1..] != EMPTY[1..]
            })
        {
            continue;
        }
        score = s;
        best = Some(p)
    }
    best
}

struct Patch<'t, 'a> {
    terrain: &'t mut Terrain<'a>,
    center: IVec2,
    sign: i32,
    seed: i32,
}

impl<'t, 'a> Patch<'t, 'a> {
    fn new(t: &'t mut Terrain<'a>, center: IVec2, rng: &mut Rng) -> Self {
        Self {
            terrain: t,
            center,
            sign: if rng.unit() < 0.5 { -1 } else { 1 },
            seed: rng.next_u32() as i32,
        }
    }
    fn compose(&mut self, story: History) -> Option<[IVec2; 3]> {
        use History::*;
        match story {
            Mine => self.mine(),
            Orchard => self.orchard(),
            Storm => self.storm(),
            Caldera => self.caldera(),
            Sanctuary => self.sanctuary(),
            Wild => self.wetland(),
            Port => return Some(self.market()),
        }
        None
    }
    fn at(&self, x: i32, y: i32) -> IVec2 {
        self.center + ivec2(self.sign * x, y)
    }
    fn cell(&mut self, x: i32, y: i32) -> &mut Cell {
        let i = index(self.at(x, y), self.terrain.side);
        &mut self.terrain.cells[i]
    }
    fn draw(&self, x: i32, y: i32) -> u32 {
        hash(x, y, self.seed)
    }
    fn prop(&mut self, x: i32, y: i32, id: u8) {
        let c = self.cell(x, y);
        debug_assert!(
            c[0] != 1 && c[8] <= 1 && c[3..6] == [255; 3] && (id < 208 || c[7] == 0),
            "overlap at ({x},{y}) for {id}"
        );
        c[8] = id;
    }
    // Ragged margins around the visible work, leaving room for natural regrowth.
    fn clearing(&mut self, x: i32, y: i32, rx: i32, ry: i32) {
        for j in -ry..=ry {
            for i in -rx..=rx {
                let d = (i as f32 / rx as f32).powi(2) + (j as f32 / ry as f32).powi(2);
                if d < 0.78 + (self.draw(x + i, y + j) % 40) as f32 * 0.01 {
                    let c = self.cell(x + i, y + j);
                    if c[0] != 1 && c[1..] == EMPTY[1..] {
                        c[8] = 1;
                    }
                }
            }
        }
    }
    fn water(&mut self, x: i32, y: i32, depth: f32, keep_clear: bool) {
        let i = index(self.at(x, y), self.terrain.side);
        // Reeds belong in the marsh, not in a hot vent or narrow flume.
        self.terrain.flood(i, depth, u8::from(keep_clear));
    }
}

#[cfg(test)]
mod tests;
