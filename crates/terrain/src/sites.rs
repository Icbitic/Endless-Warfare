//! Authored, rotated site plans. Selection and fit depend on the entire
//! island, never on which chunk a player happened to request first.
use crate::{content::RULES, decoration::Terrain, landscape::stage, random::Rng, region::*};
use glam::{IVec2, ivec2};
use serde::Deserialize;
use std::{
    collections::{BTreeMap, VecDeque},
    sync::LazyLock,
};

pub(crate) mod commons;
pub(crate) mod conditions;
pub(crate) mod fields;
mod frontage;
pub(crate) mod streets;

pub(crate) fn settle(t: &mut Terrain, sites: &[Site]) {
    for site in sites.iter().filter(|site| site.kind == "village") {
        frontage::site(t, site);
    }
    crate::traditions::extend(t, sites);
    commons::finish(t, sites);
    crate::traditions::courts(t, sites);
    if matches!(t.pass, crate::decoration::Pass::Current) {
        crate::traditions::neighbourhoods(t, sites);
    }
}

#[derive(Deserialize)]
struct Plan {
    regions: Vec<u8>,
    large: bool,
    kind: String,
    shore: bool,
    near: Vec<String>,
    variants: [Layout; 4],
}
type SiteCell = (usize, u8, u8, Vec<u8>);

#[derive(Deserialize)]
struct Layout {
    size: [i32; 2],
    cells: Vec<SiteCell>,
    // Only partitions that changed when neighbouring rooms began sharing
    // a wall. Keep the original tiles beneath persisted player edits.
    #[serde(default)]
    before_58: Vec<SiteCell>,
    exits: Vec<[i32; 5]>,
}
static PLANS: LazyLock<BTreeMap<String, Plan>> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../data/sites.json")).expect("site catalogue")
});
/// Small pen signs for the chart, shared with chart_site_survey.gd.
/// The sign describes a feature of the actual plan. Kind independently
/// determines when the place becomes visible and whether it is a ruin.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(i32)]
pub enum Sign {
    Plain,
    Wharf,
    Farm,
    Mill,
    Market,
    Kiln,
    Fort,
    Sanctuary,
    Beacon,
    Well,
    Dye,
    Timber,
    Bakery,
    Lantern,
}

pub struct Site {
    pub name: &'static str,
    pub kind: &'static str,
    pub origin: IVec2,
    pub size: IVec2,
    pub turns: i32,
    pub landing: Option<IVec2>,
}
impl Site {
    pub fn sign(&self) -> Sign {
        match self.name {
            "netmakers_cove" | "sail_loft" | "timber_wharf" | "smokehouse_bay"
                if self.landing.is_some() =>
            {
                Sign::Wharf
            }
            "fruit_press" | "market_garden" | "harvest_croft" | "orchard_row" => Sign::Farm,
            "mill_court" => Sign::Mill,
            "palm_market" | "bread_market" | "caravan_court" | "exchange_square" => Sign::Market,
            "potters_close" | "potters_gate" | "kiln_terraces" => Sign::Kiln,
            "storm_watch" | "tide_fort" | "gatehouse" => Sign::Fort,
            "chapel" | "cloister" | "lost_sanctuary" | "way_chapel" => Sign::Sanctuary,
            "signal_camp" => Sign::Beacon,
            "well_close" | "wash_green" => Sign::Well,
            "indigo_yard" => Sign::Dye,
            "wheelwright" | "timber_post" => Sign::Timber,
            "bakehouse" => Sign::Bakery,
            "lantern_row" => Sign::Lantern,
            _ => Sign::Plain,
        }
    }
    fn end(&self) -> IVec2 {
        self.origin + self.size
    }
    fn layout(&self) -> &Layout {
        &PLANS[self.name].variants[self.turns as usize]
    }
    pub(super) fn positions(&self) -> impl Iterator<Item = IVec2> + '_ {
        self.layout()
            .cells
            .iter()
            .map(|(i, ..)| self.origin + xy(*i, self.size.x))
    }
    pub(super) fn exits(&self) -> impl Iterator<Item = IVec2> + '_ {
        self.approaches().map(|(exit, _)| exit)
    }
    pub(super) fn approaches(&self) -> impl Iterator<Item = (IVec2, IVec2)> + '_ {
        self.layout()
            .exits
            .iter()
            .map(|&[x, y, dx, dy, _]| (self.origin + ivec2(x + dx, y + dy), ivec2(dx, dy)))
    }
}
fn shuffle<T>(items: &mut [T], rng: &mut Rng) {
    for i in (1..items.len()).rev() {
        items.swap(i, rng.int(0, i as i32) as usize)
    }
}
fn fits(t: &Terrain, p: IVec2, size: IVec2, sites: &[Site]) -> bool {
    let a = p - IVec2::splat(3);
    let b = p + size + IVec2::splat(3);
    if a.min_element() < 0 || b.max_element() > t.side {
        return false;
    }
    if (t.center.clamp(a, b - IVec2::ONE) - t.center).length_squared() <= (t.clear + 3).pow(2) {
        return false;
    }
    if sites.iter().any(|other| {
        (other.end() + IVec2::splat(3)).cmpgt(a).all()
            && (other.origin - IVec2::splat(3)).cmplt(b).all()
    }) {
        return false;
    }
    (a.y..b.y).all(|y| {
        t.h[(y * t.side + a.x) as usize..(y * t.side + b.x) as usize]
            .iter()
            .all(|h| *h > 0.)
    })
}
const SEAWARD: [IVec2; 4] = [IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y, IVec2::X];

#[derive(Default)]
struct Banks {
    coast: Vec<usize>,
    fresh: Vec<usize>,
    // Bank, orientation of the unloading lane, walkable distance inland.
    landings: Vec<(IVec2, i32, i32)>,
}

impl Banks {
    fn survey(t: &Terrain, permanent: bool) -> Self {
        let mut banks = Self::default();
        for &i in &t.dry {
            if permanent && t.pool[i] == 0 {
                banks.fresh.push(i);
            }
            if t.coast[i] != 0 {
                continue;
            }
            banks.coast.push(i);
            if !permanent || !t.pass.streets() || t.h[i] > 4. {
                continue;
            }
            let bank = xy(i, t.side);
            for (turn, out) in SEAWARD.into_iter().enumerate() {
                if !(1..=4).all(|n| {
                    let q = bank + out * n;
                    inside(q, t.side) && t.ocean[index(q, t.side)] != 0
                }) {
                    continue;
                }
                let run = (1..=36)
                    .take_while(|&n| {
                        let q = bank - out * n;
                        inside(q, t.side)
                            && t.h[index(q, t.side)] > 0.
                            && (t.h[index(q, t.side)] - t.h[index(q + out, t.side)]).abs()
                                <= streets::MAX_RISE
                    })
                    .count() as i32;
                if run >= 4 {
                    banks.landings.push((bank, turn as i32, run));
                }
            }
        }
        banks
    }
}

fn fit(
    t: &Terrain,
    name: &'static str,
    plan: &'static Plan,
    sites: &[Site],
    rng: &mut Rng,
    banks: &Banks,
    regional: bool,
) -> Option<Site> {
    let mut best = None;
    let mut score = f32::INFINITY;
    let shore = &banks.coast;
    let near_water = sites.is_empty() && !banks.fresh.is_empty() && plan.kind == "village";
    let village = t.pass.streets() && plan.kind == "village";
    let harbour = village && plan.shore;
    if harbour && banks.landings.is_empty() {
        return None;
    }
    let trials = if harbour {
        192
    } else if plan.shore {
        240
    } else if village && !sites.is_empty() {
        224
    } else if village && near_water {
        208
    } else if near_water {
        168
    } else {
        128
    };
    for attempt in 0..trials {
        let (shoreline, turns, reach) = if harbour {
            banks.landings[rng.int(0, banks.landings.len() as i32 - 1) as usize]
        } else {
            (IVec2::ZERO, rng.int(0, 3), 10)
        };
        let l = &plan.variants[turns as usize];
        let size = IVec2::from_array(l.size);
        let mut landing = None;
        let mut water_access = 0.;
        let p = if plan.shore {
            if shore.is_empty() {
                return None;
            }
            let edge = if harbour {
                shoreline
            } else {
                xy(shore[rng.int(0, shore.len() as i32 - 1) as usize], t.side)
            };
            let dir = SEAWARD[turns as usize];
            if !inside(edge + dir, t.side) || t.ocean[index(edge + dir, t.side)] == 0 {
                continue;
            }
            let gate = l
                .exits
                .iter()
                .find(|e| ivec2(e[2], e[3]) == dir)
                .map_or(size / 2 + dir * size / 2, |e| ivec2(e[0], e[1]));
            landing = Some(edge);
            // The safest anchorage and the first flat bench above it
            // need not be immediately adjacent.
            let distance = rng.int(4, reach);
            edge - gate - dir * distance
        } else if near_water && attempt >= 128 {
            // Add inland bank candidates without displacing the ordinary
            // sample. Face a shore from the dry side and keep a flood margin.
            let i = banks.fresh[rng.int(0, banks.fresh.len() as i32 - 1) as usize];
            let bank = xy(i, t.side);
            let Some(wet) = neighbors(i, t.side).find(|&j| t.h[j] <= 0. && t.ocean[j] == 0) else {
                continue;
            };
            let inland = bank - xy(wet, t.side);
            let distance = rng.int(4, if village { 32 } else { 11 });
            if village && let Some(gate) = l.exits.iter().find(|e| ivec2(e[2], e[3]) == -inland) {
                // Prefer a lane facing the water over a shorter route
                // blocked by the rear of a house.
                let step = |n| index(bank + inland * n, t.side);
                if inside(bank + inland * distance, t.side)
                    && (1..=distance)
                        .all(|n| t.h[step(n)] > 0. && (t.h[step(n)] - t.h[step(n - 1)]).abs() < 2.)
                {
                    water_access = (40 - distance) as f32;
                }
                bank + inland * distance - ivec2(gate[0], gate[1])
            } else {
                bank + inland * (size / 2 + distance) - size / 2
            }
        } else if regional && !sites.is_empty() {
            let Some(p) = streets::grow(
                sites,
                l,
                rng,
                if village && attempt >= 80 { 40 } else { 18 },
            ) else {
                continue;
            };
            p
        } else if let Some(prev) = sites.last() {
            let dir = [IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y, IVec2::X][rng.int(0, 3) as usize];
            prev.origin
                + prev.size / 2
                + dir * ((prev.size + size) / 2 + IVec2::splat(rng.int(8, 23)))
                - size / 2
        } else {
            xy(t.dry[rng.int(0, t.dry.len() as i32 - 1) as usize], t.side) - size / 2
        };
        if !fits(t, p, size, sites) {
            continue;
        }
        if regional {
            // Another lane or shoreline access may run between two sites.
            if !sites.is_empty()
                && !(streets::Block {
                    min: p - 1,
                    max: p + size,
                })
                .clear(t)
            {
                continue;
            }
            if let Some(edge) = landing {
                let gate = edge.clamp(p, p + size - 1);
                let d = (edge - gate).signum();
                if !(1..=(edge - gate).abs().max_element()).all(|step| {
                    let q = gate + d * step;
                    let i = index(q, t.side);
                    t.h[i] > 0.
                        && t.cells[i][1..] == crate::world::EMPTY[1..]
                        && (q - t.center).length_squared() > (t.clear + 1).pow(2)
                }) {
                    continue;
                }
            }
        }
        let candidate = Site {
            name,
            kind: &plan.kind,
            origin: p,
            size,
            turns,
            landing,
        };
        let cost = if regional {
            let Some(cost) = conditions::cost(t, &candidate) else {
                continue;
            };
            let cost = cost - water_access;
            if village && !sites.is_empty() {
                let gap = sites
                    .iter()
                    .map(|s| {
                        let between = (p - s.end())
                            .max(s.origin - candidate.end())
                            .max(IVec2::ZERO);
                        between.element_sum()
                    })
                    .min()
                    .unwrap();
                if gap > 80 {
                    continue;
                }
                cost + gap as f32 * 0.5
            } else {
                cost
            }
        } else {
            let center = p + size / 2;
            let z = t.h[index(center, t.side)];
            [p, p + size, p + ivec2(size.x, 0), p + ivec2(0, size.y)]
                .iter()
                .map(|&q| (t.h[index(q, t.side)] - z).abs())
                .sum::<f32>()
        };
        if cost < score {
            score = cost;
            best = Some(candidate);
        }
    }
    best
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Settlement {
    Wild,
    Camp,
    Permanent,
}

// Suitability is independent of simulation ownership. The same survey is
// used for map markers and loaded islands. Stop counting once we know that
// enough inland, sheltered ground exists for a permanent settlement.
pub(super) fn capacity(t: &Terrain) -> Settlement {
    if t.island.domain == 0 || t.island.traditions[0] == 0 || t.climate.band == 4 {
        return Settlement::Wild;
    }
    let inland = t
        .dry
        .iter()
        .filter(|&&i| t.coast[i] >= 6 && t.pool[i] >= 3 && t.h[i] >= 2.0)
        .take(1800)
        .count();
    match inland {
        0..=399 => Settlement::Wild,
        400..=1799 => Settlement::Camp,
        _ => Settlement::Permanent,
    }
}

const FIRST_CAMP: f32 = 0.105;
const FIRST_PERMANENT: f32 = 0.70;

fn prospects(island: &Island) -> (Rng, f32) {
    let mut rng = Rng::new(stage(island.seed, 307) as u64);
    let roll = rng.unit();
    (rng, roll)
}

/// Site capacity can lower this roll or veto a site, never raise it.
/// At regional scale this avoids composing terrain just to discard camps.
pub(crate) fn may_have_sites(island: &Island, permanent: bool) -> bool {
    island.domain > 0
        && island.traditions[0] != 0
        && prospects(island).1
            >= if permanent {
                FIRST_PERMANENT
            } else {
                FIRST_CAMP
            }
}

pub(super) fn place(t: &mut Terrain, capacity: Settlement, regional: bool) -> Vec<Site> {
    let mut sites = vec![];
    if t.island.domain == 0 || t.dry.len() < 512 || capacity == Settlement::Wild {
        return sites;
    }
    let (mut rng, mut h) = prospects(&t.island);
    if capacity == Settlement::Camp {
        h *= FIRST_PERMANENT;
    }
    let band = t.climate.band;
    if h < FIRST_CAMP || band == 4 && !(0.20..0.88).contains(&h) {
        return sites;
    }
    let banks = Banks::survey(t, regional && h >= 0.78);
    let town = h >= 0.88 && t.dry.len() >= 6500;
    let large = town || (FIRST_PERMANENT..0.78).contains(&h) && rng.unit() < 0.46;
    // A regional speciality can cross the generic latitude bands, but
    // still has to fit this island and the chosen scale of settlement.
    let preference = if regional && h >= 0.78 && rng.unit() < 0.52 {
        crate::traditions::industry(t.island.traditions[0])
    } else {
        ""
    };
    let mut pool: Vec<_> = PLANS
        .iter()
        .filter(|(name, p)| {
            (p.regions.contains(&band) || name.as_str() == preference)
                && (!p.large || large)
                && if h < FIRST_PERMANENT {
                    p.kind == "camp"
                } else if h < 0.78 {
                    p.kind == "ruin"
                } else {
                    p.kind == "village" || p.kind == "outpost"
                }
        })
        .collect();
    shuffle(&mut pool, &mut rng);
    if large {
        pool.sort_by_key(|(_, p)| (!p.large, p.near.is_empty()))
    }
    // Give a usable bay a chance to anchor the settlement, before
    // honouring its regional craft. A sea cliff earns no such priority.
    if banks.landings.iter().filter(|p| p.2 >= 18).take(12).count() == 12
        && t.island.seed.rem_euclid(3) == 0
    {
        pool.sort_by_key(|(_, plan)| !plan.shore);
    }
    if let Some(first) = pool
        .iter()
        .position(|(name, _)| name.as_str() == preference)
    {
        pool[..=first].rotate_right(1);
    }
    let max = if h >= 0.9 && t.dry.len() >= 13500 {
        (t.dry.len() / 16000 + 3).min(6)
    } else {
        1
    };
    while sites.len() < max {
        let Some((site, lane)) = pool.iter().find_map(|(name, plan)| {
            if let Some(parent) = sites.first() {
                if sites.iter().any(|s| s.name == *name) {
                    return None;
                }
                // A mill may follow the farmers, just as a field can
                // grow beside an existing mill. Allow small service
                // yards to be founded by any of the nearby streets.
                let related = t.pass.streets()
                    && sites.iter().any(|s| {
                        PLANS[s.name].near.contains(name) || plan.near.iter().any(|n| n == s.name)
                    });
                if !related
                    && !PLANS[parent.name].near.contains(name)
                    && !matches!(
                        name.as_str(),
                        "guild_yard" | "exchange_square" | "well_close"
                    )
                {
                    return None;
                }
            }
            let site = fit(t, name, plan, &sites, &mut rng, &banks, regional)?;
            let lane = if regional && !sites.is_empty() {
                streets::join(t, &site, &sites)?
            } else {
                vec![]
            };
            Some((site, lane))
        }) else {
            break;
        };
        stamp(t, &site, regional);
        streets::pave(&mut t.cells, t.side, &lane, 2, 0);
        if let Some(edge) = site.landing {
            let gate = edge.clamp(site.origin, site.end() - IVec2::ONE);
            let d = (edge - gate).signum();
            if site.kind == "village" {
                if t.pass.streets() {
                    // The reservation above guarantees a clear direct path.
                    // Let the same routing as inland streets seek an easier grade.
                    let block = streets::Block {
                        min: site.origin,
                        max: site.end() - 1,
                    };
                    if let Some(road) = streets::path(t, gate + d, edge, Some(block)) {
                        streets::pave(&mut t.cells, t.side, &road, 2, 5);
                    }
                } else {
                    for k in 1..(edge - gate).abs().max_element() - 1 {
                        t.cells[index(gate + d * k, t.side)][1] = 2
                    }
                }
            }
        }
        sites.push(site);
        shuffle(&mut pool, &mut rng);
    }
    if regional {
        return sites;
    }
    // Preserve the original placement and traversal order on saved islands.
    for i in 1..sites.len() {
        let from: Vec<_> = sites[i].exits().collect();
        let to: Vec<_> = sites[..i].iter().flat_map(Site::exits).collect();
        if let Some((a, b)) = from
            .iter()
            .flat_map(|&a| to.iter().map(move |&b| (a, b)))
            .min_by_key(|(a, b)| (*a - *b).length_squared())
        {
            connect(t, a, b, false);
        }
    }
    sites
}

pub(super) fn connect(t: &mut Terrain, a: IVec2, b: IVec2, trade: bool) {
    let start = index(a, t.side);
    let end = index(b, t.side);
    let mut from = vec![usize::MAX; t.cells.len()];
    from[start] = start;
    let mut q = VecDeque::from([start]);
    while let Some(i) = q.pop_front() {
        if i == end {
            let mut j = i;
            while j != start {
                if !trade || t.cells[j][1] == 255 {
                    t.cells[j][1] = 2;
                }
                j = from[j]
            }
            if !trade {
                t.cells[start][1] = 2;
            }
            break;
        }
        // On a long route prefer short straight runs along the line between
        // the gates. The ordinary breadth-first search still walks around
        // pools and buildings, without a separate road generator.
        let forward = trade.then(|| {
            let p = xy(i, t.side);
            let remaining = b - p;
            let distance = (b - a).abs();
            let progress = (p - a).abs();
            let ahead = (progress.x / 5) * distance.y - (progress.y / 5) * distance.x;
            let step = if remaining.y == 0 || remaining.x != 0 && ahead < 0 {
                ivec2(remaining.x.signum(), 0)
            } else {
                ivec2(0, remaining.y.signum())
            };
            index(p + step, t.side)
        });
        for j in forward.into_iter().chain(neighbors(i, t.side)) {
            let c = t.cells[j];
            if from[j] == usize::MAX
                && c[0] != 1
                && c[2..6] == [255; 4]
                && c[8] <= 1
                && (!trade || (xy(j, t.side) - t.center).length_squared() > (t.clear + 1).pow(2))
            {
                from[j] = i;
                q.push_back(j)
            }
        }
    }
}
pub(crate) fn details(t: &mut Terrain, mut forest: Option<&mut crate::forest::Forest>) {
    if t.dry.len() < 512 {
        return;
    }
    let mut rng = Rng::new(stage(t.island.seed, 731) as u64);
    let mut roots = vec![];
    let band = t.climate.band;
    let kinds: &[u8] = match band {
        0 => &[217, 218, 219, 213, 208],
        1 => &[220, 221, 222, 210, 211],
        2 => &[208, 216, 223, 224],
        3 => &[212, 214, 225],
        _ => &[212, 214, 215],
    };
    let mut target = (t.dry.len() / 2500 + 1).min(32);
    for _ in 0..target * 30 {
        let i = t.dry[rng.int(0, t.dry.len() as i32 - 1) as usize];
        let p = xy(i, t.side);
        if (p - t.center).length_squared() < (t.clear + 6).pow(2)
            || roots
                .iter()
                .any(|&q: &IVec2| (q - p).length_squared() < 23 * 23)
        {
            continue;
        }
        if !inside(p - IVec2::ONE, t.side - 2)
            || square(1).any(|d| {
                let j = index(p + d, t.side);
                if let Some(f) = &mut forest {
                    f.resolve(t, j);
                }
                let c = t.cells[j];
                c[0] == 1 || c[1..6] != [255; 5] || c[7] != 0 || c[8] != 0
            })
        {
            continue;
        }
        let kind = if t.coast[i] <= 3 {
            [55, 56, 57, 58, 62][rng.int(0, 4) as usize]
        } else {
            kinds[rng.int(0, kinds.len() as i32 - 1) as usize]
        };
        t.cells[i][8] = match t.history {
            Some(history) => history.outcrop(t, i, kind),
            None => kind,
        };
        roots.push(p);
        target -= 1;
        if target == 0 {
            break;
        }
    }
}

fn stamp(t: &mut Terrain, site: &Site, regional: bool) {
    let layout = site.layout();
    let earlier = if regional { &[][..] } else { &layout.before_58 };
    let mut original = earlier.iter().peekable();
    for cell in &layout.cells {
        let (i, finish, fixture, tiles) = original.next_if(|old| old.0 == cell.0).unwrap_or(cell);
        let pos = site.origin + xy(*i, layout.size[0]);
        let c = &mut t.cells[index(pos, t.side)];
        for &id in tiles {
            c[RULES[id as usize].0 as usize] = id
        }
        c[7] = *finish;
        c[8] = *fixture;
    }
    debug_assert!(original.next().is_none());
}

// The sky panel's named destinations are read-only demonstration scenes.
pub(crate) fn exhibit(t: &mut Terrain, name: &'static str) -> Site {
    let plan = &PLANS[name];
    let size = IVec2::from_array(plan.variants[0].size);
    let site = Site {
        name,
        kind: &plan.kind,
        origin: t.center - size / 2,
        size,
        turns: 0,
        landing: None,
    };
    stamp(t, &site, true);
    site
}

#[cfg(test)]
pub(crate) mod tests;
