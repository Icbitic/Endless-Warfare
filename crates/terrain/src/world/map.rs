//! Immutable geographic pages. World coordinates are canonical on the wire.
//! Large scales integrate the retained regional grid; smaller scales reuse
//! the same composed islands, including inland water and planted trees.
use super::*;
use crate::noise::{background, smooth};

const HALF: i32 = 393216;
const POLE: i32 = 98304;
const N: i32 = 128;
const BASIN: i32 = 0;
const SITES: i32 = -1;
const EXHIBIT: i32 = -2;
const ISLANDS: i32 = -3;
const PLACES: [(&str, i32, i32); 10] = [
    ("indigo_yard", 18, 8),
    ("fruit_press", 18, 25),
    ("mill_court", 18, 45),
    ("timber_post", 18, 61),
    ("storm_watch", 41, 76),
    ("orchard_row", 1, 8),
    ("potters_gate", 1, 27),
    ("bread_market", 10, 45),
    ("lantern_row", 1, 60),
    ("chart_camp", 1, 27),
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct Page {
    step: i32,
    origin: IVec2,
}
impl Page {
    pub fn new(step: i32, [x, y]: [i32; 2]) -> Option<Self> {
        let span = match step {
            BASIN if [x, y] == [0, 0] => {
                return Some(Self {
                    step,
                    origin: IVec2::ZERO,
                });
            }
            EXHIBIT if (x as usize) < PLACES.len() && y == 0 => {
                return Some(Self {
                    step,
                    origin: ivec2(x, 0),
                });
            }
            ISLANDS => 8192,
            SITES => 2048,
            1 | 4 | 8 | 16 | 32 | 64 | 128 => N * step,
            256 | 512 => N * step,
            1024 => 64 * step,
            _ => return None,
        };
        let origin = ivec2(x.checked_mul(span)?, y.checked_mul(span)?);
        let ymax = (POLE + span - 1) / span;
        ((-HALF..HALF).contains(&origin.x) && (-ymax..ymax).contains(&y))
            .then_some(Self { step, origin })
    }
    pub fn distant(self) -> bool {
        self.step >= 256
    }
}

struct Patch {
    origin: IVec2,
    size: IVec2,
    bins: Vec<[u8; 6]>,
}
pub(super) struct Atlas([Patch; 3]);
impl Atlas {
    pub(super) fn bytes(&self) -> usize {
        self.0.iter().map(|p| p.bins.len() * 6).sum()
    }
}

fn div(p: IVec2, step: i32) -> IVec2 {
    p.div_euclid(IVec2::splat(step))
}
impl Patch {
    fn survey(r: &Region, step: i32) -> Self {
        let origin = div(r.center - IVec2::splat(REACH), step);
        let end = div(r.center + IVec2::splat(REACH - 1), step) + IVec2::ONE;
        let size = end - origin;
        let bins = (0..(size.x * size.y) as usize)
            .map(|i| reduce(r, origin + xy(i, size.x), step))
            .collect();
        Self { origin, size, bins }
    }
}

// Vertex-centred 16 m samples contribute half at a shared edge, a
// quarter at a shared corner. Never classify a shoal by its colour.
fn reduce(r: &Region, bin: IVec2, step: i32) -> [u8; 6] {
    let start = (bin * step - r.origin) / STEP;
    let n = step / STEP;
    let mut high = 0.;
    let mut deep = 0.;
    let mut dry = 0.;
    let mut total = 0.;
    for j in 0.max(-start.y)..=n.min(r.side - 1 - start.y) {
        let wy = if j == 0 || j == n { 1. } else { 2. };
        for i in 0.max(-start.x)..=n.min(r.side - 1 - start.x) {
            let w = wy * if i == 0 || i == n { 1. } else { 2. };
            let h = r.heights[index(start + ivec2(i, j), r.side)] as f64;
            if h > 0. {
                high += h * w;
                dry += w
            } else {
                deep -= h * w
            }
            total += w;
        }
    }
    if total == 0. {
        return [0; 6];
    }
    let d = (bin * step + IVec2::splat(step / 2) - r.center)
        .as_dvec2()
        .length()
        / REACH as f64;
    let weight = if dry > 0. {
        1.
    } else {
        1. - smooth(0.77, 0.99, d)
    };
    let mut area = dry / total;
    if dry > 0. && dry < total && step < 64 {
        area += (high / (high + deep) - area) * 8. / step as f64
    }
    let [a, b] = ((high / dry.max(1.) * 16.).round() as u16).to_le_bytes();
    let [c, d] = ((deep / total * 16.).round() as u16).to_le_bytes();
    [
        a,
        b,
        c,
        d,
        (area * 255.).round() as u8,
        (weight * 255.).round() as u8,
    ]
}

fn regions(seed: i64, start: IVec2, span: i32) -> impl Iterator<Item = IVec2> {
    let lo = address(start) - IVec2::ONE;
    let hi = address(start + IVec2::splat(span)) + IVec2::ONE;
    (lo.y..=hi.y)
        .flat_map(move |y| (lo.x..=hi.x).map(move |x| ivec2(x, y)))
        .filter(move |&a| {
            plan(a, seed).is_some_and(|(p, _)| {
                (p - start).min_element() >= -REACH && (p - start).max_element() < span + REACH
            })
        })
}

fn height(z: f32) -> i16 {
    let m = (z * 16.).round() as i16;
    if z > 0. { m.max(1) } else { m.min(-1) }
}

impl World {
    pub fn page(&self, page: Page) -> Vec<u8> {
        let Page { origin, step } = page;
        match step {
            BASIN => (0..768 * 192)
                .flat_map(|i| {
                    let p = xy(i, 768) * 1024 - ivec2(HALF, POLE) + IVec2::splat(512);
                    (background(p, self.seed as i32) as f32).to_le_bytes()
                })
                .collect(),
            SITES => self.markers(origin),
            EXHIBIT => self.exhibit(origin.x as usize),
            ISLANDS => self.islands(origin),
            1 => self.detail(origin),
            4 | 8 => self.island_page(origin, step),
            _ => self.chart(origin, step),
        }
    }

    fn chart(&self, origin: IVec2, step: i32) -> Vec<u8> {
        let side = if step == 1024 { 64 } else { N };
        let start = origin / step;
        let mut data = vec![[0; 6]; (side * side) as usize];
        for addr in regions(self.seed, origin, side * step) {
            let atlas;
            let (base, end, patch, region);
            if step >= 256 {
                atlas = self.atlas.get(addr, || {
                    let r = self.region(addr).expect("planned region");
                    Atlas([256, 512, 1024].map(|s| Patch::survey(&r, s)))
                });
                let p = &atlas.0[(step / 256).ilog2() as usize];
                base = p.origin;
                end = base + p.size;
                patch = Some(p);
                region = None;
            } else {
                let Some(r) = self.region(addr) else { continue };
                base = div(r.center - IVec2::splat(REACH), step);
                end = div(r.center + IVec2::splat(REACH - 1), step) + IVec2::ONE;
                region = Some(r);
                patch = None;
            }
            let lo = base.max(start);
            let hi = end.min(start + IVec2::splat(side));
            for y in lo.y..hi.y {
                for x in lo.x..hi.x {
                    let p = ivec2(x, y);
                    let b = match patch {
                        Some(patch) => patch.bins[index(p - base, patch.size.x)],
                        None => reduce(region.as_ref().unwrap(), p, step),
                    };
                    let old = &mut data[index(p - start, side)];
                    if b[5] > old[5] {
                        *old = b
                    }
                }
            }
        }
        data.into_flattened()
    }

    // Chunk-major detail for exact tree roots, architecture and material IDs.
    // Delta coding the bathymetry makes open ocean pages particularly small.
    fn detail(&self, origin: IVec2) -> Vec<u8> {
        let mut data = Vec::with_capacity(12 * 128 * 128);
        for i in 0..16 {
            let c = self.chunk((origin / 32 + xy(i, 4)).to_array());
            let mut prev = 0;
            for z in c.height {
                let h = height(z);
                data.extend(h.wrapping_sub(prev).to_le_bytes());
                prev = h;
            }
            data.extend(c.body);
            for plane in 0..9 {
                data.extend(c.cells.iter().map(|cell| cell[plane]));
            }
        }
        data
    }

    fn islands(&self, origin: IVec2) -> Vec<u8> {
        let mut data = Vec::new();
        for a in regions(self.seed, origin, 8192) {
            let Some(r) = self.region(a) else { continue };
            for i in &r.islands {
                let p = i.home - origin;
                if inside(p, 8192) && i.domain > 0 {
                    for v in [p.x, p.y, (a.x + 16).rem_euclid(32) - 16, a.y, i.code - 1] {
                        data.extend(v.to_le_bytes())
                    }
                }
            }
        }
        data
    }

    fn exhibit(&self, id: usize) -> Vec<u8> {
        let (name, seed, latitude) = PLACES[id];
        let center = ivec2(0, -(latitude * POLE + 45) / 90);
        let island = Island {
            home: center,
            origin: center - IVec2::splat(64),
            side: 128,
            chunks: vec![],
            samples: 0,
            code: 1,
            domain: 1,
            seed,
        };
        let noise = crate::noise::Noise::new(seed + id as i32, 40., 3);
        let h: Vec<_> = (0..128 * 128)
            .map(|i| {
                let p = (xy(i, 128) - IVec2::splat(64)).as_vec2();
                (57. - p.length()) * 0.55 + noise.at(p) * 6.
            })
            .collect();
        let sea: Vec<_> = h.iter().map(|&z| u8::from(z <= 0.)).collect();
        let paint = Paint::build(seed as i64, &island, &h, &sea, true, Some(name));
        let mut data = Vec::new();
        for v in paint.sites[0].size.to_array() {
            data.extend(v.to_le_bytes())
        }
        for i in 0..16 {
            let mut c = Chunk::default();
            for j in 0..1024 {
                let k = index(xy(i, 4) * 32 + xy(j, 32), 128);
                c.cells[j] = paint.cells[k];
                c.height[j] = h[k];
            }
            let bytes = c.bytes();
            data.extend((bytes.len() as u32).to_le_bytes());
            data.extend(bytes);
        }
        data
    }

    fn markers(&self, origin: IVec2) -> Vec<u8> {
        let mut data = Vec::new();
        for a in regions(self.seed, origin, 2048) {
            let Some(r) = self.region(a) else { continue };
            for island in &r.islands {
                let delta = island.origin - origin;
                if delta.max_element() >= 2048 || delta.min_element() <= -island.side {
                    continue;
                }
                let key = (r.center, island.code);
                let f = self
                    .features
                    .get(key, || Landscape::new(self.seed, &r, island, 1., 1., 12));
                for s in Paint::survey(self.seed, island, &f.heights, &f.ocean) {
                    let p = delta + s.origin + s.size / 2;
                    if !inside(p, 2048) {
                        continue;
                    }
                    let kind = match s.kind {
                        "camp" => 0,
                        "ruin" => 1,
                        "outpost" => 2,
                        _ => 3,
                    };
                    for v in [p.x, p.y, kind, s.size.x * s.size.y] {
                        data.extend(v.to_le_bytes())
                    }
                }
            }
        }
        data
    }

    fn island_page(&self, origin: IVec2, step: i32) -> Vec<u8> {
        let mut bins = vec![[0u8; 8]; (N * N) as usize];
        let region = self.near((origin + IVec2::splat(N * step / 2)) / 32, N * step);
        let mut surface = Surface::new(self.seed, region.as_deref());
        for (i, bin) in bins.iter_mut().enumerate() {
            let p = origin + xy(i, N) * step + IVec2::splat(step / 2);
            bin[..2].copy_from_slice(&height(surface.sample(p, 1.).0.min(-1.)).to_le_bytes());
        }
        if let Some(r) = region {
            for island in &r.islands {
                let delta = island.origin - origin;
                if delta.max_element() >= N * step || delta.min_element() <= -island.side {
                    continue;
                }
                let key = (r.center, island.code);
                let f = self
                    .features
                    .get(key, || Landscape::new(self.seed, &r, island, 1., 1., 12));
                let paint = self
                    .decoration
                    .get(key, || Paint::new(self.seed, island, &f.heights, &f.ocean));
                let lo = delta.max(IVec2::ZERO);
                let hi = (delta + IVec2::splat(island.side)).min(IVec2::splat(N * step));
                for y in lo.y..hi.y {
                    for x in lo.x..hi.x {
                        let p = ivec2(x, y);
                        let j = index(p - delta, island.side);
                        let bin = &mut bins[index(p / step, N)];
                        let z = f.heights[j];
                        if p % step == IVec2::splat(step / 2) {
                            let old = i16::from_le_bytes([bin[0], bin[1]]);
                            if f.ocean[j] == 0 || old < 0 && height(z) > old {
                                bin[..2].copy_from_slice(&height(z).to_le_bytes());
                            }
                        }
                        if f.ocean[j] != 0 {
                            continue;
                        }
                        let c = paint.cells[j];
                        bin[2] += u8::from(c[5] == 10);
                        bin[3] += u8::from(c[0] == 18);
                        for (v, k) in bin[4..].iter_mut().zip([4, 2, 1, 6]) {
                            *v += u8::from(c[k] != 255)
                        }
                    }
                }
            }
        }
        bins.into_flattened()
    }
}
