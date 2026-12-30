//! Island-wide passes. The order is part of the generator version. A grove
//! or a settlement may cross any number of storage and rendering chunks.
use crate::{
    forest::Forest,
    landscape::stage,
    noise::{Noise, mix, smooth},
    random::hash,
    region::*,
    sites,
    world::{Cell, EMPTY},
};
use glam::{IVec2, Vec2};
use std::{
    borrow::Cow,
    f64::consts::{PI, TAU},
    sync::{Mutex, MutexGuard},
};

pub struct Paint {
    pub tradition: u8,
    pub cells: Vec<Cell>,
    pub sites: Vec<sites::Site>,
    // Only an island with actual earthworks needs an alternate height field.
    earthworks: Option<Vec<f32>>,
}
#[derive(Clone, Copy)]
pub(crate) enum Pass {
    Survey,
    Original,
    Ports,
    Regional,
    Settled, // Generation 59, before the second building phase.
    Current,
    Exhibit(&'static str),
}
impl Pass {
    // Chart surveys run the same search as newly visited islands.
    pub(crate) fn streets(self) -> bool {
        matches!(self, Self::Settled | Self::Current | Self::Survey)
    }
    fn districts(self) -> bool {
        self.streets() || matches!(self, Self::Regional)
    }
}

pub struct Terrain<'a> {
    pub(crate) pass: Pass,
    pub seed: i64,
    pub(crate) history: Option<crate::stories::History>,
    pub island: Cow<'a, Island>,
    pub side: i32,
    pub h: Cow<'a, [f32]>,
    pub ocean: &'a [u8],
    pub coast: Vec<u8>,
    pub pool: Vec<u8>,
    pub moisture: Vec<f64>,
    pub center: IVec2,
    pub cells: Vec<Cell>,
    pub dry: Vec<usize>,
    pub clear: i32,
    pub climate: Climate,
}
pub struct Climate {
    pub band: u8,
    pub wet: f64,
    pub forest: f64,
    pub(crate) period: i32,
}
impl Climate {
    pub fn at(p: IVec2, seed: i64) -> Self {
        let lat = -p.y as f64 / crate::region::HALF_HEIGHT as f64 * 90.;
        let angle = p.x as f64 / crate::region::CIRCUMFERENCE as f64 * TAU;
        let phase = seed.rem_euclid(997) as f64 / 997. * TAU;
        let wet =
            (0.61 + (lat * PI / 30.).cos() * 0.19 + (angle * 5. + phase + lat * 0.04).sin() * 0.16)
                .clamp(0.12, 0.98);
        let current = (angle * 3. + lat * 0.031 + phase).sin() * (angle - lat * 0.023).cos() * 3.2;
        let temp = 28. - 57. * (lat.abs() / 90.).powf(1.4) + current;
        let forest = smooth(-12., -2., temp)
            * mix(0.28, 1., (wet / 0.75).min(1.))
            * (1. - smooth(66., 70., lat.abs()));
        Self {
            band: [15., 35., 55., 70.].partition_point(|&v| v <= lat.abs()) as u8,
            wet,
            forest,
            period: crate::region::CIRCUMFERENCE,
        }
    }
}
impl Paint {
    pub fn new(seed: i64, a: &Island, h: &[f32], ocean: &[u8]) -> Self {
        Self::build(seed, a, h, ocean, Pass::Current)
    }
    pub fn survey(seed: i64, a: &Island, h: &[f32], ocean: &[u8]) -> Vec<sites::Site> {
        Self::build(seed, a, h, ocean, Pass::Survey).sites
    }
    pub fn heights<'a>(&'a self, base: &'a [f32]) -> &'a [f32] {
        self.earthworks.as_deref().unwrap_or(base)
    }
    pub(crate) fn build(seed: i64, a: &Island, h: &[f32], ocean: &[u8], pass: Pass) -> Self {
        let (mut t, mut forest, sites, tradition) = Self::prepare(seed, a, h, ocean, pass);
        if let Some(ref mut f) = forest {
            f.fill(&mut t, IVec2::ZERO, IVec2::splat(a.side));
        }
        Self {
            tradition,
            sites,
            cells: t.cells,
            earthworks: match t.h {
                Cow::Owned(v) => Some(v),
                _ => None,
            },
        }
    }
    fn prepare<'a>(
        seed: i64,
        a: &'a Island,
        h: &'a [f32],
        ocean: &'a [u8],
        pass: Pass,
    ) -> (Terrain<'a>, Option<Forest>, Vec<sites::Site>, u8) {
        let side = a.side;
        let n = h.len();
        let dry: Vec<_> = (0..n).filter(|&i| h[i] > 0.).collect();
        let pos = a.origin + IVec2::splat(side / 2);
        let climate = if matches!(pass, Pass::Original) {
            // Preserve both the climate band and the district noise lattice
            // of an already occupied island after expanding the chart.
            let mut original = Climate::at(pos * 2, seed);
            original.period /= 2;
            original
        } else {
            Climate::at(pos, seed)
        };
        let mut t = Terrain {
            pass,
            history: None,
            seed,
            island: Cow::Borrowed(a),
            side,
            h: Cow::Borrowed(h),
            ocean,
            dry,
            coast: vec![255; n],
            pool: vec![255; n],
            moisture: vec![0.; n],
            center: a.home - a.origin,
            cells: vec![EMPTY; n],
            clear: if a.domain > 0 { 12 } else { 0 },
            climate,
        };
        t.bank_distance(true);
        t.bank_distance(false);
        t.soil();
        let regional = matches!(pass, Pass::Regional | Pass::Settled | Pass::Current);
        let survey = pass.districts();
        let capacity = if survey {
            sites::capacity(&t)
        } else {
            sites::Settlement::Permanent
        };
        let sites = match pass {
            Pass::Exhibit(name) => vec![sites::exhibit(&mut t, name)],
            _ => sites::place(&mut t, capacity, survey),
        };
        if regional || matches!(pass, Pass::Ports) {
            // Seasonal camps leave no quays, old temples or work districts.
            let settled = matches!(pass, Pass::Ports)
                || (capacity == sites::Settlement::Permanent
                    && sites.iter().any(|site| site.kind != "camp"));
            if settled && regional {
                crate::traditions::furnish(&mut t, &sites);
            }
            crate::stories::place(&mut t, if settled { &sites } else { &[] }, regional);
            if !settled {
                t.history.get_or_insert(crate::stories::History::Wild);
            } else if regional {
                sites::fields::plant(&mut t, &sites);
                if pass.streets() {
                    sites::settle(&mut t, &sites);
                }
            }
            if matches!(t.h, Cow::Owned(_)) {
                // Ponds and channels must influence the same bank distances and
                // growth exclusions as a natural lake. No new ocean is carved.
                t.dry.retain(|&i| t.h[i] > 0.);
                t.pool.fill(255);
                t.bank_distance(false);
            }
            if matches!(pass, Pass::Ports) {
                crate::traditions::prior_furnish(&mut t, &sites);
            }
        }
        let mut forest = None;
        if !matches!(pass, Pass::Survey) {
            forest = Forest::new(&mut t, regional && !sites.is_empty());
            sites::details(&mut t, forest.as_mut());
        }
        let tradition = if regional && sites.is_empty() {
            0
        } else {
            a.traditions[0]
        };
        (t, forest, sites, tradition)
    }
}

// Retain the cross-chunk decisions once. The lock protects a single island's
// growing set of resolved cells, never the world LRU or another island.
pub(crate) struct Plan {
    pub sites: Vec<sites::Site>,
    pub tradition: u8,
    growth: Mutex<Growth>,
    bytes: usize,
}
pub(crate) struct Growth {
    pub terrain: Terrain<'static>,
    forest: Option<Forest>,
}
impl Plan {
    pub(crate) fn new(seed: i64, a: &Island, h: &[f32], ocean: &[u8], pass: Pass) -> Self {
        let (t, forest, sites, tradition) = Paint::prepare(seed, a, h, ocean, pass);
        let mut terrain = Terrain {
            island: Cow::Owned(a.clone()),
            h: Cow::Owned(t.h.into_owned()),
            // Only used while siting roads, banks and fixtures.
            ocean: &[],
            dry: Vec::new(),
            ..t
        };
        if forest.is_none() {
            terrain.moisture = vec![];
            terrain.coast = vec![];
            terrain.pool = vec![];
        }
        let bytes = terrain.cells.len() * (if forest.is_some() { 26 } else { 13 });
        Self {
            sites,
            tradition,
            bytes,
            growth: Mutex::new(Growth { terrain, forest }),
        }
    }
    pub(crate) fn bytes(&self) -> usize {
        self.bytes
    }
    pub(crate) fn area(&self, lo: IVec2, hi: IVec2) -> MutexGuard<'_, Growth> {
        let mut guard = self.growth.lock().unwrap();
        let Growth { terrain, forest } = &mut *guard;
        if let Some(f) = forest {
            f.fill(terrain, lo, hi);
        }
        guard
    }
}
impl Terrain<'_> {
    pub fn noise(&self, k: i32, scale: f32, octaves: i32) -> Noise {
        Noise::new(stage(self.island.seed, k), scale, octaves)
    }
    pub(crate) fn flood(&mut self, i: usize, depth: f32, fixture: u8) {
        debug_assert!(self.cells[i][8] <= 1 && depth > 0.);
        self.h.to_mut()[i] = -depth;
        self.cells[i] = EMPTY;
        self.cells[i][8] = fixture;
    }

    fn bank_distance(&mut self, marine: bool) {
        let (dist, limit) = if marine {
            (&mut self.coast, 12)
        } else {
            (&mut self.pool, 10)
        };
        let mut queue = vec![];
        for &i in &self.dry {
            if neighbors(i, self.side).any(|j| self.h[j] <= 0. && (self.ocean[j] != 0) == marine) {
                dist[i] = 0;
                queue.push(i);
            }
        }
        let mut cursor = 0;
        while cursor < queue.len() {
            let i = queue[cursor];
            cursor += 1;
            if dist[i] >= limit {
                break;
            }
            for j in neighbors(i, self.side) {
                if self.h[j] > 0. && dist[j] == 255 {
                    dist[j] = dist[i] + 1;
                    queue.push(j)
                }
            }
        }
    }
    fn shelter(&self, p: IVec2) -> f64 {
        let mut exposed = 0;
        for d in square(1).filter(|&d| d != IVec2::ZERO) {
            for step in if d.length_squared() == 1 {
                [6, 12, 20]
            } else {
                [4, 8, 14]
            } {
                let q = p + d * step;
                if !inside(q, self.side) {
                    exposed += 1;
                    continue;
                }
                let i = index(q, self.side);
                if self.h[i] > 0. {
                    break;
                }
                exposed += self.ocean[i] as i32;
            }
        }
        ((0.375 - exposed as f64 / 24.) / 0.25).clamp(0., 1.)
    }
    fn soil(&mut self) {
        let n = self.noise(24, 28., 3);
        let detail = self.noise(25, 7., 2);
        let sand = self.noise(27, 96., 2);
        let width = self.noise(28, 32., 2);
        let s = self.side;
        let cells = self.dry.len() as f64;
        let reach = (cells.sqrt() * 0.06).clamp(2., 8.);
        let wet = self.climate.wet;
        let gain = match self.climate.band {
            0 => mix(0.8, 1.65, wet),
            1 => mix(0.12, 1., smooth(0.38, 0.68, wet)),
            2 => 1.,
            3 => 0.65,
            _ => 0.3,
        };
        let lo = self
            .dry
            .iter()
            .map(|&i| xy(i, s))
            .fold(IVec2::splat(s), IVec2::min);
        let marsh = hash(lo.x, lo.y, stage(self.island.seed, 26)) % 1000 < 60;
        let limit = 0.44 - (gain - 1.) * 0.12
            + if marsh {
                -0.11
            } else {
                0.1 * (1. - smooth(700., 5000., cells))
            };
        let mut mud = vec![false; self.h.len()];
        let mut beaches = vec![];
        let mut cliff = vec![false; self.h.len()];
        for &i in &self.dry {
            let p = xy(i, s);
            let v = p.as_vec2();
            self.cells[i][0] = 0;
            let cover = if self.coast[i] < 6 {
                self.shelter(p)
            } else {
                0.
            };
            let m = n.at(v) as f64
                + detail.at(v) as f64 * 0.08
                + (1. - smooth(0., reach, self.pool[i] as f64)) * 0.45
                + (1. - smooth(0., 6., self.coast[i] as f64)) * (-0.18 + 0.5 * cover);
            self.moisture[i] = m;
            if (p - self.center).length_squared() <= (self.clear + 4).pow(2) {
                continue;
            }
            mud[i] = m >= limit;
            if self.coast[i] != 0 {
                continue;
            }
            let grade = survey(p, s, &self.h);
            if grade <= 0. || self.pool[i] <= 2 {
                cliff[i] = true;
                continue;
            }
            let radius = (4.5 + width.at(v) as f64 * 3. + cover).clamp(3., 6.) - 0.5;
            let size = radius * mix(0.65, 1., grade) * smooth(-0.32, -0.04, sand.at(v) as f64);
            if size >= 1.5 {
                beaches.push((p, size))
            }
        }
        for &i in &self.dry {
            if !mud[i] {
                continue;
            }
            let mut patch = vec![i];
            mud[i] = false;
            let mut k = 0;
            while k < patch.len() {
                for j in neighbors(patch[k], s) {
                    if mud[j] {
                        mud[j] = false;
                        patch.push(j)
                    }
                }
                k += 1;
            }
            if patch.len() >= 8 {
                for j in patch {
                    self.cells[j][0] = 13
                }
            }
        }
        for (p, mut size) in beaches {
            for d in square(8) {
                if inside(p + d, s) && cliff[index(p + d, s)] {
                    size = size.min(d.as_vec2().length() as f64 * 0.75 - 0.5)
                }
            }
            if size < 1.5 {
                continue;
            }
            for d in square(size.ceil() as i32) {
                let q = p + d;
                if !inside(q, s) || d.length_squared() as f64 > size * size {
                    continue;
                }
                let i = index(q, s);
                if self.coast[i] < 6
                    && self.pool[i] > 2
                    && (q - self.center).length_squared() > (self.clear + 4).pow(2)
                {
                    self.cells[i][0] = 18
                }
            }
        }
    }
}
fn survey(p: IVec2, s: i32, h: &[f32]) -> f64 {
    let dir = square(1)
        .filter(|&d| inside(d + p, s) && h[index(d + p, s)] <= 0.)
        .sum::<IVec2>()
        .as_vec2()
        .normalize_or_zero();
    if dir == Vec2::ZERO {
        return 0.;
    }
    let mut drop = 0.;
    let mut depth = 0.;
    let mut grade = 0.;
    let mut n = 0.;
    for shift in [-3., 0., 3.] {
        let center = p.as_vec2() + dir.perp() * shift + dir * 0.5;
        let [a, b, c, d] = [1.5, 5.5, -0.5, 0.5].map(|delta| {
            let q = (center + dir * delta)
                .round()
                .as_ivec2()
                .clamp(IVec2::ZERO, IVec2::splat(s - 1));
            h[index(q, s)] as f64
        });
        if a > 0. || b > 0. || c <= 0. || d > 0. {
            continue;
        }
        drop += c - d;
        depth -= a;
        grade += (a - b).abs() / 4.;
        n += 1.;
    }
    if n == 0. {
        return 0.;
    }
    (1. - smooth(1.8, 3., drop / n))
        * (1. - smooth(2., 4., depth / n))
        * (1. - smooth(0.6, 1.1, grade / n))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{World, landscape::Landscape};
    use glam::ivec2;
    #[test]
    fn reverse_windows_match_complete_planting() {
        let w = World::new(12345);
        let r = w.region(IVec2::ZERO).unwrap();
        let a = &r.islands[0];
        let f = Landscape::streamed(&r, a);
        let plan = Plan::new(12345, a, &f.heights, &f.ocean, Pass::Current);
        let home = a.home - a.origin;
        let area = plan.area(home - IVec2::splat(16), home + IVec2::splat(16));
        let pending = area.forest.as_ref().unwrap().pending();
        assert!(
            pending > 1024,
            "only {pending} pending offers after one chunk"
        );
        drop(area);
        let full = Paint::new(12345, a, &f.heights, &f.ocean);
        for y in (0..a.side as usize).step_by(32).rev().map(|i| i as i32) {
            for x in (0..a.side as usize).step_by(32).rev().map(|i| i as i32) {
                let lo = ivec2(x, y);
                let hi = (lo + IVec2::splat(32)).min(IVec2::splat(a.side));
                let window = plan.area(lo, hi);
                for row in y..hi.y {
                    let at = index(ivec2(x, row), a.side);
                    let range = at..at + (hi.x - x) as usize;
                    assert!(
                        window.terrain.cells[range.clone()] == full.cells[range],
                        "order changed row {row}"
                    );
                }
            }
        }
    }
}
