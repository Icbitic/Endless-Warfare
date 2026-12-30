//! Buildings spread along island chains, within their climate envelope.
//! Measure distances on the wrapped ocean, in metres. No land is moved.
use super::*;
use crate::archipelago::wrap;

// The eight local traditions on an Aseprite sheet share a regional centre.
const ROWS: usize = 8;

struct Coast {
    plan: Parameters,
    focus: IVec2,
    wet: i64,
}

fn suitable(style: usize, y: i32, radius: i32) -> bool {
    let [lo, hi] = STYLES[style].latitude;
    (lo == 0 || (y - radius) * 90 >= lo * HALF_HEIGHT) && (y + radius) * 90 <= hi * HALF_HEIGHT
}

impl Coast {
    fn new(seed: i64, plan: Parameters) -> Self {
        let mut offset = plan.province - plan.center;
        offset.x = wrap(offset.x);
        Self {
            plan,
            focus: plan.center + offset / 3,
            wet: (Climate::at(plan.center, seed).wet * 18.) as i64,
        }
    }

    // Leave a margin for the entire archipelago. A building on the outer
    // coast must fit its climate just as well as one near the centre.
    fn accepts(&self, style: usize) -> bool {
        suitable(style, self.plan.center.y.abs(), self.plan.reach)
    }

    fn fit(&self, style: usize) -> i64 {
        let [lo, hi] = STYLES[style].latitude;
        let lat = self.plan.center.y.abs() * 90 / HALF_HEIGHT;
        let local = match STYLES[style].climate {
            Setting::Tropic | Setting::River => 18 - self.wet,
            Setting::Sun => self.wet,
            Setting::High => ((1. - self.plan.scale) * 18.) as i64,
            _ => 7,
        };
        i64::from((lat - (lo + hi) / 2).abs()) + local
    }

    fn family_fit(&self, first: usize) -> i64 {
        (first..first + ROWS).map(|i| self.fit(i)).sum::<i64>() / ROWS as i64
    }
}

fn shuffle<T>(items: &mut [T], rng: &mut Rng) {
    for n in (1..items.len()).rev() {
        items.swap(n, rng.int(0, n as i32) as usize);
    }
}

struct Origin {
    style: usize,
    home: usize,
    capital: IVec2,
}

fn origins(coasts: &[Coast], rng: &mut Rng) -> Vec<Origin> {
    let mut families: Vec<_> = (0..STYLES.len()).step_by(ROWS).collect();
    shuffle(&mut families, rng);
    // Centre one compatible family around the first landing. Different
    // seeds still have different origins and prevailing traditions.
    let landing = coasts.iter().find(|p| p.plan.key == IVec2::ZERO).unwrap();
    if let Some(index) = families.iter().position(|&first| {
        (first..first + ROWS)
            .filter(|&id| landing.accepts(id))
            .count()
            >= ROWS / 2
    }) {
        families.swap(0, index);
    }
    let mut spacing = vec![158_000_i64; coasts.len()];
    let mut available: Vec<_> = (0..coasts.len()).collect();
    let mut origins = vec![];
    for first in families {
        // Spread the centres of influence over suitable coasts. Local variations
        // begin near the same centre and follow the surrounding chains.
        let (_, site) = coasts
            .iter()
            .enumerate()
            .max_by_key(|(i, p)| {
                spacing[*i] - 5_000 * p.family_fit(first)
                    + i64::from(p.plan.reach + rng.int(0, 16_000))
            })
            .unwrap();
        let capital = if origins.is_empty() {
            landing.focus
        } else {
            site.focus
        };
        for (d, p) in spacing.iter_mut().zip(coasts) {
            *d = (*d).min(distance_squared(p.focus, capital).isqrt());
        }
        let mut order: Vec<_> = (first..first + ROWS).collect();
        shuffle(&mut order, rng);
        if origins.is_empty() {
            order.sort_by_key(|&id| !landing.accepts(id));
        }
        let mut homes: Vec<usize> = vec![];
        for style in order {
            let Some((slot, _)) = available
                .iter()
                .enumerate()
                .filter(|&(_, &i)| coasts[i].accepts(style))
                .max_by_key(|&(_, &i)| {
                    let p = &coasts[i];
                    let crossing = distance_squared(p.focus, capital).isqrt();
                    if origins.is_empty() && p.plan.key == IVec2::ZERO {
                        return i64::MAX;
                    }
                    let space = homes
                        .iter()
                        .map(|&j| distance_squared(p.plan.center, coasts[j].plan.center).isqrt())
                        .min()
                        .unwrap_or(0)
                        .min(48_000);
                    2 * space - crossing - 1250 * p.fit(style)
                        + i64::from(7 * p.plan.reach + rng.int(0, 4800))
                        - 25 * i64::from((4550 - p.plan.reach).max(0))
                })
            else {
                continue;
            };
            let home = available.swap_remove(slot);
            origins.push(Origin {
                style,
                home,
                capital,
            });
            homes.push(home);
        }
    }
    origins
}

pub(crate) fn assign(seed: i64, plans: &mut HashMap<IVec2, Parameters>) {
    let mut coasts: Vec<_> = plans.values().map(|&p| Coast::new(seed, p)).collect();
    coasts.sort_unstable_by_key(|coast| (coast.plan.key.y, coast.plan.key.x));
    let mut rng = Rng::region(seed, IVec2::ZERO, "sea-routes-v2");
    let origins = origins(&coasts, &mut rng);
    for (i, coast) in coasts.iter().enumerate() {
        let compatible = origins.iter().filter(|m| {
            coast.accepts(m.style)
                && distance_squared(coast.plan.center, coasts[m.home].plan.center)
                    < 166_000_i64.pow(2)
        });
        let Some(local) = compatible.min_by_key(|m| {
            if i == m.home {
                return -1;
            }
            let a = &coast.plan;
            let b = &coasts[m.home].plan;
            let mut crossing = distance_squared(a.center, b.center);
            if a.province == b.province {
                crossing /= 3;
            }
            crossing + distance_squared(coast.focus, m.capital) + (900 * coast.fit(m.style)).pow(2)
        }) else {
            continue;
        };

        plans.get_mut(&coast.plan.key).unwrap().tradition = (local.style + 1) as u8;
    }
}

// At a boundary, a landing can show an adjacent building style. Sample the
// local coast directly. No trade graph or assigned partner in world data.
pub(crate) fn border(layout: &crate::archipelago::Layout, island: &Island) -> u8 {
    let home = island.traditions[0];
    if home == 0 {
        return 0;
    }
    const NEAR: i32 = 24_000;
    let center = island.origin + IVec2::splat(island.side / 2);
    layout
        .query(center, 1, NEAR)
        .filter_map(|key| layout.get(key))
        .filter(|p| p.tradition != 0 && p.tradition != home)
        .filter(|p| suitable(p.tradition as usize - 1, center.y.abs(), island.side / 2))
        .map(|p| (distance_squared(p.center, center), p.tradition))
        .filter(|(d, _)| *d <= i64::from(NEAR).pow(2))
        .min()
        .map_or(0, |(_, id)| id)
}
