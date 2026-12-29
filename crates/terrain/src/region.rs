use crate::{
    noise::{background, smooth},
    random::Rng,
    relief::Relief,
};
use glam::{IVec2, Vec2, ivec2};

pub const REACH: i32 = 6400;
pub const SPAN: i32 = 24576;
pub const STEP: i32 = 16;

fn identity(mut a: IVec2) -> IVec2 {
    a.x = (a.x + 16).rem_euclid(32) - 16;
    a
}
fn proposal(addr: IVec2, seed: i64) -> Option<(IVec2, i64)> {
    if addr.y.abs() >= 4 {
        return None;
    }
    let at = identity(addr);
    let mut r = Rng::region(seed, at, "anchors-v2");
    if r.unit() as f64 > 0.72 && at != IVec2::ZERO {
        return None;
    }
    let center = addr * SPAN + ivec2(r.int(-6000, 6000), r.int(-6000, 6000));
    Some((
        center,
        if at == IVec2::ZERO {
            -1
        } else {
            r.next_u32() as i64
        },
    ))
}
pub fn plan(addr: IVec2, seed: i64) -> Option<(IVec2, i32)> {
    let (center, priority) = proposal(addr, seed)?;
    for dy in -1..=1 {
        for dx in -1..=1 {
            let other = addr + ivec2(dx, dy);
            let Some((p, rank)) = proposal(other, seed) else {
                continue;
            };
            if (p - center).as_vec2().length_squared() < 18000. * 18000.
                && (rank, other.x, other.y) < (priority, addr.x, addr.y)
            {
                return None;
            }
        }
    }
    Some((
        center,
        Rng::region(seed, identity(addr), "regional-geography-v3").int(0, i32::MAX),
    ))
}
pub fn address(p: IVec2) -> IVec2 {
    (p + IVec2::splat(SPAN / 2)).div_euclid(IVec2::splat(SPAN))
}
pub fn spiral(index: usize) -> Option<IVec2> {
    std::iter::once(IVec2::ZERO)
        .chain((1..=16).flat_map(|r| {
            (0..8 * r).map(move |n| {
                let t = 8 * r - 1 - n;
                match t / (2 * r) {
                    0 => ivec2(r - t, -r),
                    1 => ivec2(-r, -r + t - 2 * r),
                    2 => ivec2(-r + t - 4 * r, r),
                    _ => ivec2(r, r - t + 6 * r),
                }
            })
        }))
        .filter(|p| p.x < 16 && p.y.abs() < 4)
        .nth(index)
}

#[derive(Clone)]
pub struct Island {
    pub home: IVec2,
    pub origin: IVec2,
    pub side: i32,
    pub chunks: Vec<IVec2>,
    pub samples: usize,
    pub code: i32,
    pub domain: i32,
    pub seed: i32,
}
pub struct Region {
    pub seed: i32,
    pub center: IVec2,
    pub reach: i32,
    pub family: i32,
    pub composition: i32,
    pub origin: IVec2,
    pub side: i32,
    pub heights: Vec<f32>,
    pub features: Vec<i32>,
    pub chunk_origin: IVec2,
    pub chunk_side: i32,
    pub owners: Vec<i32>,
    pub islands: Vec<Island>,
    pub ridges: Vec<Vec<Vec2>>,
    pub waters: Vec<(&'static str, Vec2)>,
    pub components: usize,
    pub rejected: usize,
}
pub struct Parameters {
    pub seed: i64,
    pub center: IVec2,
    pub reach: i32,
    pub land_seed: i32,
    pub scale: f64,
    pub family: i32,
    pub composition: i32,
    pub erosion: f64,
}
impl Parameters {
    pub fn at(seed: i64, addr: IVec2) -> Option<Self> {
        let (center, land_seed) = plan(addr, seed)?;
        Some(Self {
            seed,
            center,
            reach: REACH,
            land_seed,
            scale: 0.5,
            family: -1,
            composition: -1,
            erosion: 1.,
        })
    }
}
pub(crate) fn xy(i: usize, side: i32) -> IVec2 {
    ivec2(i as i32 % side, i as i32 / side)
}
pub(crate) fn index(p: IVec2, side: i32) -> usize {
    (p.x + p.y * side) as usize
}
pub(crate) fn inside(p: IVec2, side: i32) -> bool {
    p.min_element() >= 0 && p.max_element() < side
}
pub(crate) fn neighbors(i: usize, side: i32) -> impl Iterator<Item = usize> {
    let p = xy(i, side);
    [IVec2::NEG_X, IVec2::X, IVec2::NEG_Y, IVec2::Y]
        .into_iter()
        .map(move |delta| p + delta)
        .filter(move |&q| inside(q, side))
        .map(move |q| index(q, side))
}
pub(crate) fn square(d: i32) -> impl Iterator<Item = IVec2> {
    (-d..=d).flat_map(move |y| (-d..=d).map(move |x| ivec2(x, y)))
}
impl Region {
    pub fn new(args: Parameters) -> Self {
        let Parameters {
            seed,
            center,
            reach,
            land_seed,
            scale,
            family,
            composition,
            erosion,
        } = args;
        let form = Relief::new(land_seed, scale, reach as f64, family, composition, erosion);
        let origin = (center - IVec2::splat(reach)).div_euclid(IVec2::splat(STEP)) * STEP;
        let side = (reach * 2 + STEP - 1) / STEP + 2;
        let chunk_side = (side * STEP + 31) / 32 + 2;
        let chunk_origin = origin.div_euclid(IVec2::splat(32));
        let mut heights: Vec<_> = (0..(side * side) as usize)
            .map(|i| {
                let p = origin + xy(i, side) * STEP;
                form.height((p - center).as_vec2(), background(p, seed as i32)) as f32
            })
            .collect();
        // Grow complete connected components before reserving chunks. A
        // non-habitable skerry never displaces a larger island's domain.
        let mut seen = vec![false; heights.len()];
        let mut candidates = vec![];
        for start in 0..heights.len() {
            if seen[start] || heights[start] <= 0. {
                continue;
            }
            seen[start] = true;
            let mut cells = vec![start];
            let mut k = 0;
            let mut best = start;
            let mut lo = xy(start, side);
            let mut hi = lo;
            let mut clearance = f32::NEG_INFINITY;
            while k < cells.len() {
                let i = cells[k];
                k += 1;
                let p = xy(i, side);
                lo = lo.min(p);
                hi = hi.max(p);
                let low = square(1)
                    .map(|d| p + d)
                    .filter(|&q| inside(q, side))
                    .map(|q| heights[index(q, side)])
                    .fold(f32::INFINITY, f32::min);
                if low > clearance || low == clearance && heights[i] > heights[best] {
                    best = i;
                    clearance = low
                }
                for j in neighbors(i, side) {
                    if heights[j] > 0. && !seen[j] {
                        seen[j] = true;
                        cells.push(j);
                    }
                }
            }
            let mid = origin + (lo + hi) * (STEP / 2);
            let radius = (hi - lo).max_element() * STEP / 2 + 64;
            let home = origin + xy(best, side) * STEP;
            let samples = cells.len();
            let habitable = samples * 256 >= 6500 && clearance > 8.;
            candidates.push((
                cells,
                Island {
                    home,
                    origin: mid - IVec2::splat(radius),
                    side: 2 * radius + 1,
                    samples,
                    domain: habitable as i32,
                    code: 0,
                    chunks: vec![],
                    seed: 0,
                },
            ));
        }
        let components = candidates.len();
        candidates.sort_by_key(|(v, _)| std::cmp::Reverse(v.len()));
        let mut rejected = 0;
        let offsets: Vec<_> = square(9).filter(|p| p.length_squared() <= 81).collect();
        let mut blocked = vec![false; heights.len()];
        candidates.retain(|(cells, island)| {
            let mid = island.origin + IVec2::splat(island.side / 2);
            if island.side > 961
                || (mid - center).as_vec2().length() as f64 + island.side as f64 * 0.71
                    > (reach - 32) as f64
            {
                return false;
            }
            if island.domain > 0 {
                if cells.iter().any(|&i| blocked[i]) {
                    rejected += 1;
                    return false;
                }
                for &i in cells {
                    let p = xy(i, side);
                    for &d in &offsets {
                        if inside(p + d, side) {
                            blocked[index(p + d, side)] = true
                        }
                    }
                }
            }
            true
        });
        let score = |i: &Island| {
            (if i.domain > 0 { 0. } else { 1e9 })
                + ((i.samples * 256) as f64 / 18000.).ln().abs() * 1800.
                + (i.home - center).as_vec2().length() as f64
        };
        candidates.sort_by(|a, b| score(&a.1).total_cmp(&score(&b.1)));
        let mut features = vec![0; heights.len()];
        let mut owners = vec![0; (chunk_side * chunk_side) as usize];
        let mut islands = Vec::with_capacity(candidates.len());
        let mut domain = 0;
        let mut rng = Rng::region(seed, identity(address(center)), "regional-geography-v3");
        rng.int(0, i32::MAX);
        let mut distance = vec![36; heights.len()];
        for (cells, mut island) in candidates {
            island.code = islands.len() as i32 + 1;
            if island.domain > 0 {
                domain += 1;
                island.domain = domain
            }
            island.seed = rng.int(0, i32::MAX);
            for i in cells {
                let p = xy(i, side);
                features[i] = island.code;
                let chunk = (origin + p * STEP).div_euclid(IVec2::splat(32));
                island.chunks.extend(
                    square(1)
                        .map(|d| chunk + d)
                        .filter(|&c| inside(c - chunk_origin, chunk_side)),
                );
                if neighbors(i, side).any(|j| heights[j] <= 0.) {
                    for d in square(6) {
                        if inside(p + d, side) {
                            let j = index(p + d, side);
                            distance[j] = distance[j].min(d.length_squared());
                        }
                    }
                }
            }
            island.chunks.sort_unstable_by_key(|c| (c.y, c.x));
            island.chunks.dedup();
            if island.domain > 0 {
                for &c in &island.chunks {
                    owners[index(c - chunk_origin, chunk_side)] = island.domain;
                }
            }
            islands.push(island)
        }
        for (i, h) in heights.iter_mut().enumerate() {
            if *h > 0. && features[i] == 0 {
                *h = -h.max(4.);
            }
            if *h <= 0. && *h > -128. {
                let sub = 64.
                    * smooth(2., 6., (distance[i] as f32).sqrt() as f64)
                    * (1. - smooth(64., 128., -*h as f64));
                *h = -(*h as f64).hypot(sub) as f32;
            }
        }
        Self {
            seed: land_seed,
            center,
            reach,
            origin,
            side,
            heights,
            features,
            chunk_origin,
            chunk_side,
            owners,
            islands,
            components,
            rejected,
            family: form.family,
            composition: form.composition,
            ridges: form.ridges(),
            waters: form.waters(),
        }
    }
}
