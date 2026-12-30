//! Immutable geographic pages. World coordinates are canonical on the wire.
//! Large scales integrate the retained regional grid; smaller scales reuse
//! the same composed islands, including inland water and planted trees.
use super::*;
use crate::noise::smooth;

const HALF: i32 = CIRCUMFERENCE / 2;
const POLE: i32 = HALF_HEIGHT;
const N: i32 = 128;
const BASIN: i32 = 0;
const SITES: i32 = -1;
const EXHIBIT: i32 = -2;
const ISLANDS: i32 = -3;
const NAMES: i32 = -4;
const TOWNS: i32 = -5;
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
            BASIN | NAMES if [x, y] == [0, 0] => {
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
            TOWNS => 4096,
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

pub(super) struct Marker {
    center: IVec2,
    kind: u8,
    area: u16,
    sign: crate::sites::Sign,
    name: [u8; 16],
}

impl Marker {
    fn survey(region: &Region, island: &Island, sites: &[crate::sites::Site]) -> Vec<Self> {
        let mut signs: Vec<_> = sites
            .iter()
            .map(|s| Self {
                center: s.origin + s.size / 2,
                kind: match s.kind {
                    "camp" => 0,
                    "ruin" => 1,
                    "outpost" => 2,
                    _ => 3,
                },
                area: u16::try_from(s.size.x * s.size.y).expect("site area"),
                sign: s.sign(),
                name: [0; 16],
            })
            .collect();
        // Name the largest permanent district once, before clipping a town
        // to a page. The local and regional sheets then agree at seams.
        if let Some((i, main)) = signs
            .iter_mut()
            .enumerate()
            .filter(|(_, s)| s.kind > 0)
            .max_by_key(|(_, s)| (s.kind, s.area, -s.center.x, -s.center.y))
        {
            main.name = names::settlement(region, island, &sites[i]);
        }
        signs
    }

    fn write(&self, p: IVec2, data: &mut Vec<u8>) {
        // Positions are page-relative and neither page exceeds 4096 cells.
        data.extend((p.x as u16).to_le_bytes());
        data.extend((p.y as u16).to_le_bytes());
        data.extend(self.area.to_le_bytes());
        data.extend([self.kind, self.sign as u8]);
        data.extend(self.name);
    }
}

struct Patch {
    origin: IVec2,
    size: IVec2,
    bins: Vec<[u8; 6]>,
    coasts: Vec<(IVec2, [u8; 256])>,
}
pub(super) struct Atlas([Patch; 3]);
impl Atlas {
    pub(super) fn bytes(&self) -> usize {
        self.0
            .iter()
            .map(|p| p.bins.len() * 6 + std::mem::size_of_val(p.coasts.as_slice()))
            .sum()
    }
}

fn div(p: IVec2, step: i32) -> IVec2 {
    p.div_euclid(IVec2::splat(step))
}
impl Patch {
    fn survey(r: &Region, step: i32) -> Self {
        let origin = div(r.center - IVec2::splat(r.reach), step);
        let end = div(r.center + IVec2::splat(r.reach - 1), step) + IVec2::ONE;
        let size = end - origin;
        let bins = (0..(size.x * size.y) as usize)
            .map(|i| reduce(r, origin + xy(i, size.x), step))
            .collect();
        let coasts = if step == 256 {
            shoreline(r)
        } else {
            Vec::new()
        };
        Self {
            origin,
            size,
            bins,
            coasts,
        }
    }
}

// Keep the actual 16-cell vertices, including skerries smaller than a
// single sounding. Only edges crossing sea level need magnitudes (half a
// metre per unit). Constant interior land and sea compress to short runs.
fn shoreline(r: &Region) -> Vec<(IVec2, [u8; 256])> {
    let mut blocks = std::collections::BTreeMap::new();
    let mut store = |i, value| {
        let p = r.origin / STEP + xy(i, r.side);
        let base = div(p, 16);
        let tile = blocks.entry((base.x, base.y)).or_insert([0; 256]);
        tile[index(p - base * 16, 16)] = value;
    };
    let magnitude = |z: f32| (z.abs() * 2.).min(127.) as u8;
    for (i, &z) in r.heights.iter().enumerate() {
        if z <= 0. {
            continue;
        }
        let mut value = 255;
        for j in neighbors(i, r.side) {
            let water = r.heights[j];
            if water <= 0. {
                value = 128 + magnitude(z);
                store(j, 127 - magnitude(water));
            }
        }
        store(i, value);
    }
    blocks
        .into_iter()
        .map(|((x, y), v)| (ivec2(x, y), v))
        .collect()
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
        / r.reach as f64;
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

fn height(z: f32) -> i16 {
    let m = (z * 16.).round() as i16;
    if z > 0. { m.max(1) } else { m.min(-1) }
}

impl World {
    pub fn page(&self, page: Page) -> Vec<u8> {
        let Page { origin, step } = page;
        match step {
            BASIN => self.seabed.soundings(),
            NAMES => names::page(&self.layout),
            SITES => self.markers(origin, 2048, false),
            TOWNS => self.markers(origin, 4096, true),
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
        let mut coasts = Vec::new();
        for addr in self.layout.query(origin, side * step, 0) {
            let atlas;
            let (base, end, patch, region);
            if step >= 256 {
                atlas = self.atlas.get(addr, || {
                    let r = self.region(addr).expect("planned region");
                    Atlas([256, 512, 1024].map(|s| Patch::survey(&r, s)))
                });
                let p = &atlas.0[(step / 256).ilog2() as usize];
                for (cell, heights) in &p.coasts {
                    let local = *cell - start;
                    if inside(local, side) {
                        coasts.extend_from_slice(&(index(local, side) as u16).to_le_bytes());
                        coasts.extend_from_slice(heights);
                    }
                }
                base = p.origin;
                end = base + p.size;
                patch = Some(p);
                region = None;
            } else {
                let Some(r) = self.region(addr) else { continue };
                base = div(r.center - IVec2::splat(r.reach), step);
                end = div(r.center + IVec2::splat(r.reach - 1), step) + IVec2::ONE;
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
        let mut bytes = data.into_flattened();
        bytes.append(&mut coasts);
        bytes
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
        for a in self.layout.query(origin, 8192, 0) {
            let Some(r) = self.region(a) else { continue };
            for i in &r.islands {
                let p = i.home - origin;
                if inside(p, 8192) && i.domain > 0 {
                    for v in [p.x, p.y, identity(a).x, a.y, i.code - 1] {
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
            traditions: [0; 2],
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
        let paint = Paint::build(
            seed as i64,
            &island,
            &h,
            &sea,
            crate::decoration::Pass::Exhibit(name),
        );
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

    fn markers(&self, origin: IVec2, span: i32, permanent: bool) -> Vec<u8> {
        let mut data = Vec::new();
        for a in self.layout.query(origin, span, 0) {
            let Some(r) = self.region(a) else { continue };
            for island in &r.islands {
                let delta = island.origin - origin;
                if delta.max_element() >= span || delta.min_element() <= -island.side {
                    continue;
                }
                // A saved settlement keeps the original siting rules.
                let saved = self.saved_version(r.key, island).is_some();
                if !saved && !crate::sites::may_have_sites(island, permanent) {
                    continue;
                }
                let key = (r.center, island.code);
                // Page edges frequently bisect an island. Retain the signs
                // across scales and pages, without pinning the landscape.
                let signs = self.signs.get(key, || {
                    let f = self.features.get(key, || Landscape::streamed(&r, island));
                    if saved {
                        Marker::survey(&r, island, &self.paint(&r, island, &f).sites)
                    } else {
                        let sites = Paint::survey(self.seed, island, &f.heights, &f.ocean);
                        Marker::survey(&r, island, &sites)
                    }
                });
                for s in signs.iter() {
                    let p = delta + s.center;
                    if (permanent && s.kind == 0) || !inside(p, span) {
                        continue;
                    }
                    s.write(p, &mut data);
                }
            }
        }
        data
    }

    fn island_page(&self, origin: IVec2, step: i32) -> Vec<u8> {
        let mut bins = vec![[0u8; 8]; (N * N) as usize];
        // The whole page fits within the protected belt of at most one field.
        let center = origin + IVec2::splat(N * step / 2);
        let region = self
            .layout
            .covering(center, (N * step * 71 + 99) / 100)
            .and_then(|key| self.region(key));
        let mut surface = Surface::new(&self.seabed, region.as_deref());
        for (i, bin) in bins.iter_mut().enumerate() {
            let p = origin + xy(i, N) * step + IVec2::splat(step / 2);
            bin[..2].copy_from_slice(&height(surface.sample(p, 1.).0.min(-1.)).to_le_bytes());
        }
        if let Some(r) = region.as_deref() {
            for island in &r.islands {
                let delta = island.origin - origin;
                if delta.max_element() >= N * step || delta.min_element() <= -island.side {
                    continue;
                }
                let key = (r.center, island.code);
                let f = self.features.get(key, || Landscape::streamed(r, island));
                let plan = self.paint(r, island, &f);
                let lo = delta.max(IVec2::ZERO);
                let hi = (delta + IVec2::splat(island.side)).min(IVec2::splat(N * step));
                let patch = plan.area(lo - delta, hi - delta);
                let paint = &patch.terrain;
                for y in lo.y..hi.y {
                    for x in lo.x..hi.x {
                        let p = ivec2(x, y);
                        let j = index(p - delta, island.side);
                        let bin = &mut bins[index(p / step, N)];
                        if p % step == IVec2::splat(step / 2) {
                            let z = if f.ocean[j] != 0 {
                                f.depth(&mut surface, island, p - delta)
                            } else {
                                paint.h[j]
                            };
                            let old = i16::from_le_bytes([bin[0], bin[1]]);
                            if f.ocean[j] == 0 || old < 0 && height(z) > old {
                                bin[..2].copy_from_slice(&height(z).to_le_bytes());
                            }
                        }
                        if f.ocean[j] != 0 && paint.cells[j][1] != DECK {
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
