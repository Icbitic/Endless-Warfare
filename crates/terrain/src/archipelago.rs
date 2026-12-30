//! An immutable, seed-wide plan of groups and their regional elevation fields.
//! A home key is a persistent address, not a location. Several land masses
//! may lie in the same spatial bucket, or continue through the date line.
use crate::{
    noise::Noise,
    random::Rng,
    region::{
        CIRCUMFERENCE as PERIOD, COLUMNS, HALF_HEIGHT as POLE, HALF_ROWS, ORIGINAL_SPAN,
        Parameters, SPAN, address, identity, original_key, square,
    },
};
use glam::{IVec2, Vec2, ivec2};
use std::{
    collections::{HashMap, HashSet},
    f64::consts::TAU,
};

pub(crate) const BELT: i32 = 864;
const MAX_REACH: i32 = 7360;

fn keys() -> impl Iterator<Item = IVec2> {
    (1 - HALF_ROWS..HALF_ROWS).flat_map(|y| (-COLUMNS / 2..COLUMNS / 2).map(move |x| ivec2(x, y)))
}

pub(crate) fn wrap(x: i32) -> i32 {
    (x + PERIOD / 2).rem_euclid(PERIOD) - PERIOD / 2
}

pub(crate) fn distance_squared(a: IVec2, b: IVec2) -> i64 {
    let dx = wrap(a.x - b.x) as i64;
    let dy = (a.y - b.y) as i64;
    dx * dx + dy * dy
}

// A broad ridge field curves the island chains and leaves deep basins
// between them. Use the same field for the seafloor and the land plan.
pub(crate) struct Ridges(Noise);
impl Ridges {
    pub fn new(seed: i32) -> Self {
        Self(Noise::new(seed ^ 26981, 172000., 2))
    }

    pub fn sample(&self, p: Vec2) -> f32 {
        let width = PERIOD as f32;
        let x = (p.x + width / 2.).rem_euclid(width) - width / 2.;
        let a = self.0.at(Vec2::new(x, p.y));
        let t = ((x.abs() - width * 0.4) / (width * 0.1)).max(0.);
        if t == 0. {
            return a;
        }
        let b = self.0.at(Vec2::new(x - x.signum() * width, p.y));
        a + (b - a) * t * t * (1.5 - t)
    }

    fn tangent(&self, p: Vec2) -> f64 {
        let slope = |v| self.sample(p + v) - self.sample(p - v);
        slope(Vec2::X * 4000.).atan2(-slope(Vec2::Y * 4000.)) as f64
    }
}

struct Exclusion {
    center: IVec2,
    reach: i32,
    clearance: i32,
}
impl Exclusion {
    fn overlaps(&self, other: &Self) -> bool {
        // A full 8 m page plus the ownership apron must fit between
        // neighbouring fields. Isolation is measured centre to centre.
        let spacing = (self.reach + other.reach + 2 * BELT)
            .max(self.clearance)
            .max(other.clearance);
        distance_squared(self.center, other.center) < i64::from(spacing).pow(2)
    }
}

// Freeze the original fields under occupied islands and 1024 m ocean sectors.
fn reservations(ids: &HashSet<String>, occupied: &mut Vec<Exclusion>) -> HashSet<IVec2> {
    let mut keep = HashSet::from([IVec2::ZERO]);
    for id in ids {
        let ocean = id.strip_prefix("ocean:");
        let key = ocean.unwrap_or_else(|| id.split('/').next().unwrap_or_default());
        let Some((x, y)) = key.split_once(':') else {
            continue;
        };
        let (Ok(x), Ok(y)) = (x.parse::<i32>(), y.parse::<i32>()) else {
            continue;
        };
        if ocean.is_some() {
            let center = ivec2(x, y) * 1024 + IVec2::splat(512);
            let cell =
                (center + IVec2::splat(ORIGINAL_SPAN / 2)).div_euclid(IVec2::splat(ORIGINAL_SPAN));
            keep.extend(square(1).map(|d| original_key(cell + d)));
            occupied.push(Exclusion {
                center,
                reach: 725,
                clearance: 0,
            });
        } else {
            keep.insert(original_key(ivec2(x, y)));
        }
    }
    keep
}

pub(crate) struct Layout {
    pub homes: Vec<IVec2>,
    plans: HashMap<IVec2, Parameters>,
    buckets: HashMap<IVec2, Vec<IVec2>>,
}

impl Layout {
    pub fn new(seed: i64, previous: &HashSet<String>) -> Self {
        let ridges = Ridges::new(seed as i32);
        let mut reserved = Vec::new();
        let keep = reservations(previous, &mut reserved);
        let mut layout = Self {
            homes: Vec::new(),
            plans: HashMap::new(),
            buckets: HashMap::new(),
        };
        let mut available = Vec::new();
        for key in keys() {
            if keep.contains(&key) {
                if let Some(p) = Parameters::original(seed, key) {
                    reserved.push(Exclusion {
                        center: p.center,
                        reach: p.reach,
                        clearance: 0,
                    });
                    layout.insert(p);
                }
            } else {
                available.push(key);
            }
        }
        let mut rng = Rng::region(seed, IVec2::ZERO, "ocean-provinces-v2");
        // Place the empty-water reserves first. Most other groups grow
        // along a shared axis and borrow the local relief of their chain.
        let target = rng.int(1180, 1360) as usize;
        let isolated = rng.int(4, 7);
        let remote = isolated + rng.int(29, 43);
        for group in 0..3000 {
            if available.is_empty() || layout.plans.len() >= target {
                break;
            }
            let origin = ivec2(
                rng.int(-PERIOD / 2, PERIOD / 2 - 1),
                rng.int(-POLE + 8300, POLE - 8300),
            );
            let ridge = ridges.sample(origin.as_vec2());
            if group >= remote && ridge.abs() > 0.30 {
                continue;
            }
            let clearance = if group < isolated {
                rng.int(51000, 61500)
            } else if group < remote {
                rng.int(25000, 33300)
            } else {
                6000
            };
            let sweep = rng.range(-0.44, 0.44);
            let bearing = ridges.tangent(origin.as_vec2())
                + rng.range(-0.42, 0.42)
                + if rng.unit() < 0.5 { 0. } else { TAU / 2. };
            let count = if group < remote { 1 } else { rng.int(3, 11) };
            let shape = rng.int(0, 3);
            let family = rng.int(0, 3);
            let relief = rng.range(0.25, 0.8);
            // Short straits tend to occur together at one end of a chain.
            let compact = rng.unit() < 0.19;
            let mut at = origin.as_vec2();
            let mut angle = bearing;
            let mut last = 0;
            let mut first = 0;
            for i in 0..count {
                if available.is_empty() || layout.plans.len() >= target {
                    break;
                }
                let small = compact || group < remote || (i > 0 && rng.unit() < 0.17);
                let reach = if small {
                    rng.int(135, 258)
                } else if i == 0 {
                    rng.int(315, MAX_REACH / 16)
                } else {
                    rng.int(190, 389)
                } * 16;
                if i == 0 {
                    first = reach;
                } else {
                    // Arcs, broken chains, compact clusters and two forks.
                    if shape == 2 || (shape == 3 && i == count / 2) {
                        at = origin.as_vec2();
                        angle = bearing + if shape == 2 { i as f64 * 2.4 } else { 2.35 };
                        last = first;
                    }
                    angle += sweep + rng.range(-0.24, 0.24);
                    let step = if compact || small && last < 4400 {
                        rng.int(6050, 11950)
                    } else if shape == 1 && rng.unit() < 0.35 {
                        rng.int(18500, 29200)
                    } else {
                        rng.int(12000, 18000)
                    };
                    at += Vec2::from_angle(angle as f32)
                        * step.max(reach + last + 2 * BELT + 32) as f32;
                }
                last = reach;
                let center = ivec2(wrap(at.x.round() as i32), at.y.round() as i32);
                let guard = Exclusion {
                    center,
                    reach,
                    clearance: if group >= remote && !compact && !small {
                        12000
                    } else {
                        clearance
                    },
                };
                if center.y.abs() + reach + BELT >= POLE
                    || (group >= remote && ridges.sample(center.as_vec2()).abs() > 0.40)
                    || reserved.iter().any(|other| other.overlaps(&guard))
                {
                    continue;
                }
                // Prefer a nearby free key so new arrivals start near other
                // occupied islands. Placement never snaps to the key grid.
                let slot = available
                    .iter()
                    .enumerate()
                    .min_by_key(|&(_, key)| distance_squared(*key * SPAN, center))
                    .unwrap()
                    .0;
                let key = available.swap_remove(slot);
                let mut local = Rng::region(seed, key, "regional-geography-v3");
                layout.insert(Parameters {
                    key,
                    seed,
                    center,
                    reach,
                    province: origin,
                    tradition: 0,
                    bearing: Some(angle + rng.range(-0.44, 0.44)),
                    land_seed: local.int(0, i32::MAX),
                    family: if rng.unit() < 0.68 {
                        family
                    } else {
                        rng.int(0, 3)
                    },
                    composition: if group < isolated {
                        8
                    } else if rng.unit() < 0.36 {
                        [4, 5, 6, 7][shape as usize]
                    } else {
                        rng.int(0, 7)
                    },
                    scale: (relief + rng.range(-0.18, 0.18)).clamp(0.15, 0.91),
                    erosion: rng.range(0.63, 1.45),
                });
                reserved.push(guard);
            }
        }
        // Search only occupied addresses and keep start order independent of
        // hash iteration. A saved home is always addressed by its stable ID.
        layout.homes.extend(layout.plans.keys().copied());
        let start = layout.plans[&IVec2::ZERO].center;
        layout.homes.sort_unstable_by_key(|&key| {
            (
                distance_squared(layout.plans[&key].center, start),
                key.y,
                key.x,
            )
        });
        crate::traditions::assign(seed, &mut layout.plans);
        layout
    }

    fn insert(&mut self, p: Parameters) {
        let cell = address(p.center);
        let bucket = identity(cell);
        self.buckets
            .entry(bucket)
            .or_default()
            .push(p.key + (bucket - cell));
        self.plans.insert(p.key, p);
    }

    pub fn fields(&self) -> impl Iterator<Item = &Parameters> {
        self.plans.values()
    }

    pub fn get(&self, key: IVec2) -> Option<Parameters> {
        let base = identity(key);
        let mut p = *self.plans.get(&base)?;
        p.center += (key - base) * SPAN;
        p.key = key;
        Some(p)
    }

    pub fn covering(&self, p: IVec2, margin: i32) -> Option<IVec2> {
        self.query(p, 1, margin).find(|a| {
            let plan = self.get(*a).unwrap();
            (p - plan.center).length_squared() <= (plan.reach + margin).pow(2)
        })
    }

    pub fn query(&self, start: IVec2, span: i32, margin: i32) -> impl Iterator<Item = IVec2> + '_ {
        let m = IVec2::splat(MAX_REACH + margin);
        let lo = address(start - m);
        let hi = address(start + IVec2::splat(span - 1) + m);
        (lo.y..=hi.y)
            .flat_map(move |y| (lo.x..=hi.x).map(move |x| ivec2(x, y)))
            .flat_map(move |cell| {
                let bucket = identity(cell);
                self.buckets
                    .get(&bucket)
                    .into_iter()
                    .flatten()
                    .map(move |&key| key + (cell - bucket))
            })
            .filter(move |&key| {
                let p = self.get(key).unwrap();
                let delta = p.center - start;
                delta.min_element() >= -p.reach - margin
                    && delta.max_element() < span + p.reach + margin
            })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ocean_spacing_and_wrapped_lookup() {
        for seed in [18, 77, 12345] {
            let map = Layout::new(seed, &HashSet::new());
            let replay = Layout::new(seed, &HashSet::new());
            assert_eq!(map.plans, replay.plans);
            assert_eq!(map.homes, replay.homes);
            assert_eq!(map.homes[0], IVec2::ZERO);
            assert!((1180..=1360).contains(&map.plans.len()));
            let mut bins = [0; 4];
            let mut shared = false;
            for p in map.fields() {
                assert!(p.center.y.abs() + p.reach + BELT < POLE);
                assert_eq!(map.covering(p.center, BELT), Some(p.key));
                let across = p.center + ivec2(PERIOD, 0);
                assert_eq!(map.covering(across, BELT), Some(p.key + ivec2(COLUMNS, 0)));
                let mut nearest = i64::MAX;
                for q in map.fields().filter(|q| q.key != p.key) {
                    let d = distance_squared(p.center, q.center);
                    assert!(d >= i64::from(q.reach + p.reach + 2 * BELT).pow(2));
                    shared |= address(p.center) == address(q.center);
                    nearest = nearest.min(d);
                }
                match (nearest as f64).sqrt() as i32 {
                    0..6000 => panic!("groups too close"),
                    6000..12000 => bins[0] += 1,
                    12000..=18000 => bins[1] += 1,
                    25000..=40000 => bins[2] += 1,
                    50000.. => bins[3] += 1,
                    _ => {}
                }
            }
            assert!(shared, "a spatial bucket can hold multiple groups");
            assert!(
                bins[0] > 100 && bins[1] > bins[0] && bins[2] > 10 && (1..20).contains(&bins[3]),
                "{bins:?}"
            );
        }
    }

    #[test]
    fn occupied_fields_keep_their_original_positions() {
        let seed = 42;
        let old = keys()
            .filter(|key| key.x >= -16 && key.x < 16 && key.x.abs() > 10)
            .find_map(|k| Parameters::original(seed, k))
            .unwrap();
        let pins = HashSet::from([
            format!("{}:{}/0", old.key.x, old.key.y),
            "ocean:175:-5".to_owned(),
        ]);
        let map = Layout::new(seed, &pins);
        let current = map.get(old.key).unwrap();
        assert_eq!(current.center, old.center);
        assert_eq!(current.land_seed, old.land_seed);
        assert_eq!(map.covering(old.center, BELT), Some(old.key));
        let cell = ivec2(175, -5) * 1024;
        for corner in [
            cell,
            cell + ivec2(0, 1023),
            cell + ivec2(1023, 0),
            cell + IVec2::splat(1023),
        ] {
            if let Some(k) = map.covering(corner, BELT) {
                assert!(map.get(k).unwrap().bearing.is_none());
            }
        }
    }
}
