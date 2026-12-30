use crate::{
    decoration::Terrain,
    landscape::stage,
    noise::{Noise, mix, smooth},
    random::hash,
    region::*,
};
use glam::{IVec2, Vec3, ivec2, vec2};
fn draw(i: usize, seed: u32) -> u32 {
    let mut v = i as u32 ^ seed;
    for _ in 0..2 {
        v = (v ^ (v >> 16)).wrapping_mul(0x45d9f3b)
    }
    (v ^ (v >> 16)) & 0xffffff
}
fn ramp(t: f32) -> f32 {
    let x = t.clamp(0., 1.);
    x * x * (3. - 2. * x)
}
fn countryside(p: IVec2, period: i32, seed: i32, width: i32) -> Vec3 {
    let at = p.div_euclid(IVec2::splat(period));
    let t = (p - at * period).as_vec2() / period as f32;
    let sample = |d: IVec2| {
        let q = (at + d).rem_euclid(IVec2::splat(width / period));
        let h = hash(q.x, q.y, seed);
        Vec3::new(
            (h & 1023) as f32,
            ((h >> 10) & 1023) as f32,
            ((h >> 20) & 1023) as f32,
        ) / 511.5
            - Vec3::ONE
    };
    sample(IVec2::ZERO).lerp(sample(IVec2::X), ramp(t.x)).lerp(
        sample(IVec2::Y).lerp(sample(IVec2::ONE), ramp(t.x)),
        ramp(t.y),
    )
}
// Match the district field used by the client ground pigments.
fn district(t: &Terrain, i: usize, cover: f64, gain: f64, gap: f64) -> f64 {
    let p = t.island.origin + xy(i, t.side);
    let (x, y) = (p.x, p.y);
    let seed = t.seed as i32;
    let weather = countryside(
        ivec2(2 * x + y, 2 * y - x),
        128,
        seed ^ 14377,
        t.climate.period,
    );
    let local = countryside(ivec2(x - y, x + y), 32, seed ^ 72973, t.climate.period);
    let wind = countryside(p, 192, seed ^ 12829, t.climate.period);
    let field = weather + local * 0.42 + wind * 0.48;
    let low = 1. - ramp(t.h[i] / 24.);
    let high = ramp((t.h[i] - 12.) / 61.);
    let fresh = 1. - ramp(t.pool[i] as f32 / 10.);
    let sea = 1. - ramp((t.coast[i] as f32 - 1.) / 11.);
    let moisture = field.x + 0.41 * low - 0.26 * high + 1.15 * fresh;
    let shelter = ramp((0.43 - (local.x + 0.22 * weather.z).abs()) * 3.2)
        * ramp(0.8 - local.z * 0.9)
        * ramp(0.21 + high + 0.6 * field.y);
    let rock = field.y + 0.49 * high - 0.18 * low - 0.85 * fresh - shelter;
    let light = field.z - 0.42 * field.x + 0.17 * sea;
    let grove = (-0.88 * light + 0.17 * field.x).max(shelter * (0.96 + 0.49 * moisture));
    let mut peak = 0.19;
    let mut change = 0.;
    for (score, response) in [
        (light, -0.82),
        (grove, 0.65),
        (rock, -0.94),
        (moisture - 0.14, -0.54),
        (sea * 0.91 + 0.3 * field.y - fresh, 0.),
    ] {
        if score > peak {
            peak = score;
            change = response
        }
    }
    let opening = ramp((peak - 0.43) * 1.68 + gap as f32 * 0.65) as f64;
    let base = cover + change * opening * if change > 0. { gain - cover } else { cover };
    use crate::stories::History::*;
    // The same wind and drainage that chose each district also shape the
    // surrounding stands. Leave the old generator and its draw order intact.
    let adjustment = match t.history {
        Some(Storm) => -0.92 * sea * (1. - shelter),
        Some(Mine) => -0.67 * high * ramp(rock + 0.18),
        Some(Caldera) => 0.55 * low * ramp(moisture) - 0.72 * high,
        Some(Orchard) => -0.41 * low * (1. - fresh),
        Some(Wild) => 0.42 * ramp(grove + 0.22),
        Some(Sanctuary) => 0.35 * ramp(shelter + high),
        _ => return base,
    };
    base + adjustment as f64 * if adjustment < 0. { base } else { gain - base }
}

#[derive(Clone, Copy, PartialEq)]
enum Status {
    Unknown,
    Small,
    Large,
    Dead,
    Done,
}

// All spacing masks are prefixes of the same radius-ordered disk.
static DISK: std::sync::LazyLock<Vec<IVec2>> = std::sync::LazyLock::new(|| {
    let mut offsets: Vec<_> = square(10).filter(|p| p.length_squared() < 100).collect();
    offsets.sort_unstable_by_key(|p| p.length_squared());
    offsets
});

/// Trees compete in (draw, cell index) order. A local request needs only
/// its earlier competitors, recursively, even across chunk boundaries.
pub(crate) struct Forest {
    seed: u32,
    rain: f64,
    density: f64,
    gain: f64,
    bush: f64,
    scale: f64,
    broad: Noise,
    stands: Noise,
    wx: Noise,
    wy: Noise,
    gaps: Noise,
    roots: usize,
    crowns: usize,
    blocked: Vec<bool>,
    tall: Vec<bool>,
    status: Vec<Status>,
}
impl Forest {
    pub(crate) fn new(t: &mut Terrain, keep_lanes_open: bool) -> Option<Self> {
        let wet = t.climate.wet;
        let band = t.climate.band;
        let forest = t.climate.forest;
        let rain = if band < 2 {
            smooth(0.52, 0.74, wet)
        } else {
            0.
        };
        let w = smooth(0.38, 0.68, wet);
        let (density, bush, spacing, gain, scale) = match band {
            0 => (
                0.28 * mix(1.1, 1.65, wet),
                0.0525,
                mix(3.6, 2.8, smooth(0.5, 0.75, wet)),
                2.4,
                56.,
            ),
            1 => (
                0.28 * mix(0.38, 1., w),
                0.035 * mix(0.65, 1., w),
                mix(7., 3., w),
                mix(1.3, 2.4, rain),
                mix(72., 56., w).round(),
            ),
            2 => (0.28, 0.035, 2.5, 1., 56.),
            3 => (
                0.28 * forest * 0.9,
                0.035 * 0.3 * forest,
                mix(4.2, 3., forest),
                mix(1.1, 2., forest),
                68.,
            ),
            _ => return None,
        };
        let root = (spacing * mix(1., 0.8, rain) * mix(1., 0.38, rain)).max(1.);
        let crown = mix(5.5, 1.75, rain);
        let seed = stage(t.island.seed, 43) as u32;
        let broad = t.noise(41, scale as f32, 3);
        let stands = t.noise(47, (scale * 0.4) as f32, 2);
        let wx = t.noise(59, (scale * 0.8) as f32, 2);
        let wy = t.noise(61, (scale * 0.8) as f32, 2);
        let gaps = t.noise(53, (scale * mix(0.55, 0.36, rain)) as f32, 2);
        let mut status = vec![Status::Done; t.cells.len()];
        let mut lanes = Vec::new();
        let s = t.side;
        let mut blocked = vec![false; t.cells.len()];
        let mut tall = blocked.clone();
        let disk = |r: f64| DISK.partition_point(|p| (p.length_squared() as f64) < r * r);
        let roots = disk(root);
        let crowns = disk(crown);
        for &i in &t.dry {
            let p = xy(i, s);
            let delta = p - t.center;
            let cell = t.cells[i];
            if keep_lanes_open {
                let equipment = t.pass.streets()
                    && (cell[3] == 8 || matches!(cell[8], 2..=121 | 229..=231 | 243 | 246 | 254));
                if cell[1] != 255 || cell[4] == 9 || equipment {
                    lanes.push((p, equipment));
                }
            }
            if cell[5] == 10 {
                // Neighbouring planted groves can meet. Reserve each surviving
                // root in dry-cell order before considering wild seedlings.
                if blocked[i] {
                    t.cells[i][5] = 255;
                    continue;
                }
                for &d in &DISK[..roots] {
                    if inside(p + d, s) {
                        blocked[index(p + d, s)] = true
                    }
                }
            }
            if cell[1..7] != [255; 6]
                || cell[7] != 0
                || cell[8] != 0
                || delta.length_squared() <= t.clear * t.clear
            {
                continue;
            }
            let roll = draw(i, seed) as f64 / 16777216.;
            if roll >= density * (gain + 0.002) * 1.12 + bush * 1.85 * 1.25 {
                continue;
            }
            status[i] = Status::Unknown;
        }
        // A crown rises above its root in the projection. Keep overhanging
        // wild trees off the roadway and out of doors, but keep low plants
        // and orchard rows. The back side of the street can still be wooded.
        for (p, equipment) in lanes {
            for y in 0..=3 {
                for x in -2i32..=2 {
                    let q = p + ivec2(x, y);
                    if !inside(q, s) {
                        continue;
                    }
                    let i = index(q, s);
                    tall[i] = true;
                    if equipment || x.abs() <= 1 && y <= 2 {
                        blocked[i] = true;
                    }
                }
            }
        }

        Some(Self {
            seed,
            rain,
            density,
            gain,
            bush,
            scale,
            broad,
            stands,
            wx,
            wy,
            gaps,
            roots,
            crowns,
            blocked,
            tall,
            status,
        })
    }
    fn offer(&self, t: &mut Terrain, i: usize) -> Status {
        let Self {
            seed,
            rain,
            density,
            gain,
            bush,
            scale,
            ref broad,
            ref stands,
            ref wx,
            ref wy,
            ref gaps,
            ..
        } = *self;
        let s = t.side;
        let p = xy(i, s);
        let delta = p - t.center;
        let wet = t.climate.wet;
        let band = t.climate.band;
        let cell = t.cells[i];
        let roll = draw(i, seed) as f64 / 16777216.;
        let beach = cell[0] == 18;
        let mud = cell[0] == 13;
        let coast = t.coast[i];
        let water = coast.min(t.pool[i]);
        if beach && coast <= 2 {
            return Status::Done;
        }
        let coastal = 1. - smooth(1., 9., coast as f64);
        let firm = smooth(0.5, 6., water as f64);
        let m = t.moisture[i];
        let (tw, bw) = if mud {
            let sat = smooth(0.22, 0.65, m);
            (
                mix(0.1, 0.42, firm) * mix(1., 0.35, sat) * (1. - coastal * 0.94),
                mix(0.25, 0.95, firm) * mix(1., 0.45, sat) * (1. - coastal * 0.85),
            )
        } else {
            let damp = smooth(-0.25, 0.3, m);
            (
                mix(0.65, 1.12, damp) * mix(0.4, 1., firm) * (1. - coastal * 0.85),
                mix(0.65, 1.25, damp) * (1. - coastal * 0.6),
            )
        };
        let v = p.as_vec2();
        let mangrove = band < 2 && mud && coast <= 3 && wet >= 0.54;
        let mut tree = if mangrove { density * 0.65 } else { 0. };
        if water >= 4
            && (water >= 6
                || square(4).all(|d| d.length_squared() > 16 || t.h[index(p + d, s)] > 0.))
        {
            let q = v + vec2(wx.at(v), wy.at(v)) * (scale * 0.16) as f32;
            let habitat =
                broad.at(q) as f64 * 0.72 + stands.at(q) as f64 * 0.28 - (1. - tw).max(0.) * 0.22;
            let gap = gaps.at(q) as f64;
            let edge = smooth(-0.18, 0.24, habitat);
            let open = smooth(0.04, 0.3, gap);
            let cover = if band == 2 {
                0.008 + 0.992 * edge.powf(1.35) * (1. - 0.97 * open)
            } else {
                let edge = mix(
                    edge,
                    smooth(mix(-0.42, -0.72, rain), mix(0.08, -0.13, rain), habitat),
                    rain,
                );
                let open = mix(
                    open,
                    smooth(mix(0.18, 0.13, rain), mix(0.42, 0.32, rain), gap),
                    rain,
                );
                0.0015 + gain * edge.powf(mix(2.2, 1.15, rain)) * (1. - 0.99 * open)
            };
            let local = gaps.at(v) as f64;
            let fringe = if t.clear == 0 {
                1.
            } else {
                smooth(
                    0.,
                    1.,
                    (delta.as_vec2().length() as f64 - t.clear as f64 - 1. - local * 11.) * 0.205,
                )
            };
            tree = density
                * district(t, i, cover, gain, local)
                * fringe
                * tw
                * if beach { 0.03 } else { 1. };
        }
        if roll < tree {
            let geo = p + t.island.origin;
            let species = hash(
                (geo.x + t.climate.period / 2).rem_euclid(t.climate.period) - t.climate.period / 2,
                geo.y,
                (t.seed as i32).wrapping_add(811),
            ) as f64
                / 2147483648.;
            let mature = mangrove
                || band == 0 && (0.16..0.36).contains(&species)
                || band == 1 && wet >= 0.54 && (0.14..0.29).contains(&species);
            let dead = draw(i, seed + 1) as f64 / 16777216.
                < 0.07 * if band == 0 { mix(1., 0.45, rain) } else { 1. }
                    + (-t.moisture[i] - 0.1).max(0.) * 0.65;
            if dead {
                Status::Dead
            } else if mature {
                Status::Large
            } else {
                Status::Small
            }
        } else {
            let cover = ((broad.at(v) as f64 + 0.15) * 1.7).clamp(0., 1.);
            let shrubs = bush
                * (0.35 + cover + if water <= 1 { 0.5 } else { 0. })
                * bw
                * if beach { 0.05 } else { 1. };
            if roll < tree + shrubs {
                t.cells[i][5] = 12;
            }
            Status::Done
        }
    }
    fn candidate(&mut self, t: &mut Terrain, i: usize) -> Status {
        if self.status[i] == Status::Unknown {
            self.status[i] = self.offer(t, i);
        }
        self.status[i]
    }
    pub(crate) fn resolve(&mut self, t: &mut Terrain, i: usize) {
        let offer = self.candidate(t, i);
        if offer == Status::Done {
            return;
        }
        self.status[i] = Status::Done;
        let large = offer == Status::Large;
        if self.blocked[i] || large && self.tall[i] {
            return;
        }
        let s = t.side;
        let p = xy(i, s);
        let tropical = t.climate.band < 2;
        let priority = (draw(i, self.seed + 2), i);
        // All three masks are concentric disks. A large tropical tree must
        // also yield to an earlier tree's upper canopy.
        let (lower, upper) = if large && tropical {
            (self.crowns.max(self.roots), DISK.len())
        } else {
            (self.roots, self.crowns)
        };
        for (n, &d) in DISK[..lower.max(upper)].iter().enumerate().skip(1) {
            let q = p + d;
            if !inside(q, s) {
                continue;
            }
            let j = index(q, s);
            if self.status[j] == Status::Done || (draw(j, self.seed + 2), j) >= priority {
                continue;
            }
            let other = self.candidate(t, j);
            if other == Status::Done {
                continue;
            }
            let reach = if other == Status::Large { upper } else { lower };
            if n < reach {
                self.resolve(t, j);
                if self.blocked[i] || large && self.tall[i] {
                    return;
                }
            }
        }
        t.cells[i][5] = if offer == Status::Dead { 11 } else { 10 };
        let radius = if large { self.crowns } else { self.roots };
        for &d in &DISK[..radius] {
            if inside(p + d, s) {
                self.blocked[index(p + d, s)] = true;
            }
        }
        if tropical {
            let reach = if large { DISK.len() } else { self.crowns };
            for &d in &DISK[..reach] {
                if inside(p + d, s) {
                    self.tall[index(p + d, s)] = true;
                }
            }
        }
    }
    pub(crate) fn fill(&mut self, t: &mut Terrain, lo: IVec2, hi: IVec2) {
        for y in lo.y..hi.y {
            for x in lo.x..hi.x {
                let i = index(ivec2(x, y), t.side);
                if self.status[i] != Status::Done {
                    self.resolve(t, i);
                }
            }
        }
    }
}

#[cfg(test)]
impl Forest {
    pub(crate) fn pending(&self) -> usize {
        self.status
            .iter()
            .filter(|&&s| s == Status::Unknown)
            .count()
    }
}
