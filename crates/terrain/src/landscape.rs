use crate::{
    noise::{Noise, mix, smooth},
    random::Rng,
    region::*,
    surface::Surface,
};
use glam::{IVec2, Vec2, ivec2, vec2};

const TILE: i32 = 32;
const SLOPE: i32 = 4;

pub struct Landscape {
    pub heights: Vec<f32>,
    pub ocean: Vec<u8>,
    pub ponds: usize,
    pub distance: Vec<f32>,
    offshore: Vec<bool>,
}
pub fn stage(seed: i32, n: i32) -> i32 {
    ((seed as i64 + n as i64 * 104729) % 2147483647) as i32
}

impl Landscape {
    pub fn new(
        region: &Region,
        island: &Island,
        complexity: f64,
        density: f64,
        clear: i32,
    ) -> Self {
        Self::sample(region, island, complexity, density, clear, false)
    }
    pub(crate) fn streamed(region: &Region, island: &Island) -> Self {
        Self::sample(region, island, 1., 1., 12, true)
    }
    fn sample(
        region: &Region,
        island: &Island,
        complexity: f64,
        density: f64,
        clear: i32,
        stream: bool,
    ) -> Self {
        let mut sampler = Surface::new(&region.seabed, Some(region));
        let s = island.side;
        let mut heights = vec![-1.; (s * s) as usize];
        let mut offshore = Vec::new();
        // Keep at least 24 cells of known water around deferred tiles. This
        // exceeds the beach, berth, pond and slope stencils. Keep a four-cell
        // rim of exact samples for the adjacent tile's grade calculation.
        let margin = IVec2::splat(24);
        for y in (0..s).step_by(TILE as usize) {
            for x in (0..s).step_by(TILE as usize) {
                let start = island.origin + ivec2(x, y);
                let end = start + IVec2::splat(TILE - 1);
                let deferred = stream
                    && (island.home - island.home.clamp(start, end))
                        .abs()
                        .max_element()
                        > 24 + clear
                    && sampler.open_water(start - margin, end + margin);
                offshore.push(deferred);
                for j in y..(y + TILE).min(s) {
                    for i in x..(x + TILE).min(s) {
                        if deferred
                            && (SLOPE..TILE - SLOPE).contains(&(i - x))
                            && (SLOPE..TILE - SLOPE).contains(&(j - y))
                        {
                            continue;
                        }
                        let p = ivec2(i, j);
                        let (h, id) = sampler.sample(island.origin + p, complexity);
                        heights[index(p, s)] = if id == island.code { h } else { h.min(-1.) };
                    }
                }
            }
        }
        let mut field = Self::topology(island, heights, density, clear);
        // An enclosed lagoon needs its actual depth for inland placement.
        let stride = (s + TILE - 1) / TILE;
        for (i, deferred) in offshore.iter_mut().enumerate() {
            if !*deferred {
                continue;
            }
            let p = xy(i, stride) * TILE;
            if field.ocean[index(p, s)] == 0 {
                *deferred = false;
                for j in p.y..(p.y + TILE).min(s) {
                    for k in p.x..(p.x + TILE).min(s) {
                        let q = ivec2(k, j);
                        field.heights[index(q, s)] =
                            sampler.sample(island.origin + q, complexity).0.min(-1.);
                    }
                }
            }
        }
        field.offshore = offshore;
        field.profile(s);
        field
    }
    pub fn finish(island: &Island, heights: Vec<f32>, density: f64, clear: i32) -> Self {
        let mut field = Self::topology(island, heights, density, clear);
        field.profile(island.side);
        field
    }
    fn topology(island: &Island, mut heights: Vec<f32>, density: f64, clear: i32) -> Self {
        let center = island.home - island.origin;
        let s = island.side;
        let mut land: Vec<_> = heights.iter().map(|&h| u8::from(h > 0.)).collect();
        let count = land.iter().filter(|&&l| l != 0).count();
        let initial = land.clone();
        for y in 1..s - 1 {
            for x in 1..s - 1 {
                let i = index(ivec2(x, y), s);
                let n = s as usize;
                let neighbors = [
                    i - n - 1,
                    i - n,
                    i - n + 1,
                    i - 1,
                    i + 1,
                    i + n - 1,
                    i + n,
                    i + n + 1,
                ]
                .map(|j| initial[j])
                .iter()
                .sum::<u8>();
                if neighbors <= 2 {
                    land[i] = 0
                } else if neighbors >= 6 {
                    land[i] = 1
                }
            }
        }
        let clear = if island.domain > 0 {
            clear.min(s / 6)
        } else {
            0
        };
        for d in square(clear) {
            if d.length_squared() <= clear * clear && inside(center + d - IVec2::ONE, s - 2) {
                land[index(center + d, s)] = 1;
            }
        }
        let ponds = basins(island, &mut heights, &mut land, count, clear, density);
        // Cut off fragments separated by smoothing and classify enclosed pools.
        let root = index(center, s);
        land = flood(&land, s, [root], 1);
        let ocean = flood(
            &land,
            s,
            (0..s)
                .flat_map(|i| [i, i * s, i * s + s - 1, (s - 1) * s + i])
                .map(|i| i as usize),
            0,
        );
        for (h, &l) in heights.iter_mut().zip(&land) {
            *h = if l != 0 { h.max(0.5) } else { h.min(-0.5) };
        }
        let distance = shore_distance(&land, s);
        Self {
            heights,
            ocean,
            ponds,
            distance,
            offshore: vec![],
        }
    }
    fn profile(&mut self, s: i32) {
        profile(
            &mut self.heights,
            &self.distance,
            s,
            &self.ocean,
            &self.offshore,
        )
    }
    pub(crate) fn depth(&self, sampler: &mut Surface, island: &Island, p: IVec2) -> f32 {
        let s = island.side;
        let i = index(p, s);
        if !self.offshore[index(p / TILE, (s + TILE - 1) / TILE)] {
            return self.heights[i];
        }
        // Beyond the coastal band the relief multiplier is exactly 1.
        let mut read = |q| sampler.sample(island.origin + q, 1.).0.min(-1.);
        let z = read(p);
        water(p, s, self.distance[i], true, z, z, read)
    }
}
fn flood(land: &[u8], s: i32, roots: impl IntoIterator<Item = usize>, target: u8) -> Vec<u8> {
    let mut seen = vec![0; land.len()];
    let mut queue = Vec::new();
    for i in roots {
        if land[i] == target && seen[i] == 0 {
            seen[i] = 1;
            queue.push(i)
        }
    }
    while let Some(i) = queue.pop() {
        for j in neighbors(i, s) {
            if seen[j] == 0 && land[j] == target {
                seen[j] = 1;
                queue.push(j)
            }
        }
    }
    seen
}
pub fn shore_distance(land: &[u8], s: i32) -> Vec<f32> {
    let mut d = vec![1e5f32; land.len()];
    for dir in [1, -1] {
        for n in 0..land.len() {
            let i = if dir == 1 { n } else { land.len() - 1 - n };
            let p = xy(i, s);
            for offset in [ivec2(-1, 0), ivec2(0, -1), ivec2(-1, -1), ivec2(1, -1)] {
                let q = p + offset * dir;
                if !inside(q, s) {
                    continue;
                }
                let j = index(q, s);
                let step = if offset.length_squared() == 1 {
                    1.
                } else {
                    std::f64::consts::SQRT_2
                };
                let cost = if land[i] == land[j] { d[j] as f64 } else { 0. };
                d[i] = d[i].min((cost + step) as f32);
            }
        }
    }
    d
}
fn profile(h: &mut [f32], distance: &[f32], s: i32, ocean: &[u8], offshore: &[bool]) {
    let relief: Vec<_> = h
        .iter()
        .zip(distance)
        .map(|(&z, &d)| (z as f64 * (0.25 + 0.75 * smooth(6., 14., d as f64 - 0.5))) as f32)
        .collect();
    for (i, v) in h.iter_mut().enumerate() {
        if *v > 0. {
            *v = relief[i];
            continue;
        }
        let p = xy(i, s);
        if !offshore.is_empty() && offshore[index(p / TILE, (s + TILE - 1) / TILE)] {
            continue;
        }
        *v = water(p, s, distance[i], ocean[i] != 0, *v, relief[i], |q| {
            relief[index(q, s)]
        });
    }
}
fn water(
    p: IVec2,
    s: i32,
    distance: f32,
    ocean: bool,
    original: f32,
    relief: f32,
    mut read: impl FnMut(IVec2) -> f32,
) -> f32 {
    let mut grade = |axis: IVec2| {
        let a = (p - axis * SLOPE).max(IVec2::ZERO);
        let b = (p + axis * SLOPE).min(IVec2::splat(s - 1));
        (read(b) - read(a)) as f64 / (b - a).max_element().max(1) as f64
    };
    let slope = grade(IVec2::X).hypot(grade(IVec2::Y)).clamp(0.2, 8.);
    let d = distance as f64;
    let shore = d - 0.5;
    let shoal = (-relief as f64).min(shore * (0.2 + slope * 0.8) + shore * shore * 0.055);
    let border = p.min_element().min(s - 1 - p.max_element()) as f64;
    let edge = if d <= 1.01 {
        0.
    } else {
        1. - smooth(0., 12f64.min((s / 2) as f64 * 0.12), border)
    };
    -if !ocean {
        shoal.min(4. + d * 0.18)
    } else {
        mix(shoal, -original as f64, edge)
    } as f32
}
fn basins(
    island: &Island,
    h: &mut [f32],
    land: &mut [u8],
    cells: usize,
    clear: i32,
    density: f64,
) -> usize {
    let s = island.side;
    if s < 64 || density == 0. {
        return 0;
    }
    let mut rng = Rng::new(stage(island.seed, 22) as u64);
    let noise = Noise::new(stage(island.seed, 23), 11., 2);
    let reserved = |p: IVec2, r: i32| {
        (p - (island.home - island.origin)).length_squared() <= (clear + r).pow(2)
    };
    let reach = rng.range(1.08, 1.86);
    let mut ponds = 0;
    for _ in 0..((cells as f64 / 8000. * density * rng.range(0.48, 1.79)).round() as i32).min(4) {
        let radius = rng.range(3.25, 6.1) * (s as f64 / 256.).clamp(0.75, 1.6);
        let stretch = (reach + rng.range(-0.55, 0.55)).clamp(1., 2.18);
        let width = (radius / stretch - 0.65).max(1.75);
        let length = radius * stretch - 0.6;
        let bend = rng.range(-1., 1.) * (stretch - 1.).sqrt() * 1.5;
        let r = (width + 4.).ceil() as i32;
        let mut best = f64::INFINITY;
        let mut center = IVec2::ZERO;
        let mut axis = Vec2::X;
        for _ in 0..40 {
            let p = ivec2(rng.int(r, s - 1 - r), rng.int(r, s - 1 - r));
            let i = index(p, s);
            if land[i] == 0 || reserved(p, r) {
                continue;
            }
            let [a, b, c, d] = [r, -r, -r * s, r * s].map(|o| h[(i as i32 + o) as usize] as f64);
            let dx = a - b;
            let dy = d - c;
            let score = h[i] as f64 * 2.35 - (a + b + c + d) * 0.5 + (dx.abs() + dy.abs()) * 0.37;
            if score < best
                && square(r).all(|q| q.length_squared() > r * r || land[index(p + q, s)] != 0)
            {
                best = score;
                center = p;
                axis = vec2(-dy as f32, dx as f32)
                    .try_normalize()
                    .unwrap_or(Vec2::X)
            }
        }
        if center == IVec2::ZERO {
            continue;
        }
        let root = index(center, s);
        let depth = 18f64.min(width * 3.5);
        let mut queue = vec![(root, depth)];
        let mut seen = std::collections::HashSet::from([root]);
        let mut cursor = 0;
        'fill: while cursor < queue.len() {
            let head = queue[cursor].0;
            cursor += 1;
            for i in neighbors(head, s) {
                if !seen.insert(i) {
                    continue;
                }
                let p = xy(i, s);
                let delta = (p - center).as_vec2();
                let dx = delta.dot(axis) as f64 / length;
                let dy = delta.dot(-axis.perp()) as f64 / width - bend * dx * dx;
                let relief = ((h[i] as f64 - h[root] as f64) / (width * 1.7)).clamp(-1., 1.);
                let f = 1. - dx * dx - dy * dy - relief * 0.7 - noise.at(p.as_vec2()) as f64 * 0.9;
                if f <= 0. {
                    continue;
                }
                let step = i as i32 - head as i32;
                let first = i as i32 - 2 * s - 2 + step.max(0) * 5;
                if reserved(p, 5)
                    || !inside(p - IVec2::splat(2), s - 5)
                    || (0..6).any(|n| {
                        land[(first + n * if step.abs() == 1 { s } else { 1 }) as usize] == 0
                    })
                {
                    queue.clear();
                    break 'fill;
                }
                queue.push((i, depth * f.min(1.)))
            }
        }
        if queue.len() < 10 {
            continue;
        }
        for (i, depth) in queue {
            for j in [i, i + 1, i + s as usize, i + s as usize + 1] {
                land[j] = 0;
                h[j] = h[j].min(-depth as f32)
            }
        }
        ponds += 1;
    }
    ponds
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::World;

    #[test]
    fn deferred_water_matches_every_full_resolution_sample() {
        let w = World::new(12345);
        let r = w.region(IVec2::ZERO).unwrap();
        let mut sampler = Surface::new(&r.seabed, Some(&r));
        let mut deferred = 0;
        for island in r.islands.iter().take(4) {
            let full = Landscape::new(&r, island, 1., 1., 12);
            let local = Landscape::streamed(&r, island);
            assert_eq!(full.ponds, local.ponds);
            assert!(full.distance == local.distance && full.ocean == local.ocean);
            deferred += local.offshore.iter().filter(|&&flag| flag).count();
            for (i, h) in full.heights.iter().enumerate() {
                let p = xy(i, island.side);
                assert_eq!(
                    *h,
                    local.depth(&mut sampler, island, p),
                    "{} at {p}",
                    island.code
                );
            }
        }
        assert!(deferred > 0);
    }
}
