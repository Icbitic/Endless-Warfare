//! Authored, rotated site plans. Selection and fit depend on the entire
//! island, never on which chunk a player happened to request first.
use crate::{content::RULES, decoration::Terrain, landscape::stage, random::Rng, region::*};
use glam::{IVec2, ivec2};
use serde::Deserialize;
use std::{
    collections::{BTreeMap, VecDeque},
    sync::LazyLock,
};

#[derive(Deserialize)]
struct Plan {
    regions: Vec<u8>,
    large: bool,
    kind: String,
    shore: bool,
    near: Vec<String>,
    variants: [Layout; 4],
}
#[derive(Deserialize)]
struct Layout {
    size: [i32; 2],
    cells: Vec<(usize, u8, u8, Vec<u8>)>,
    exits: Vec<[i32; 5]>,
}
static PLANS: LazyLock<BTreeMap<String, Plan>> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../data/sites.json")).expect("site catalogue")
});
pub struct Site {
    pub name: &'static str,
    pub kind: &'static str,
    pub origin: IVec2,
    pub size: IVec2,
    pub turns: i32,
    pub landing: Option<IVec2>,
}
impl Site {
    fn end(&self) -> IVec2 {
        self.origin + self.size
    }
    fn layout(&self) -> &Layout {
        &PLANS[self.name].variants[self.turns as usize]
    }
    fn exits(&self) -> impl Iterator<Item = IVec2> + '_ {
        self.layout()
            .exits
            .iter()
            .map(|&[x, y, dx, dy, _]| self.origin + ivec2(x + dx, y + dy))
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
fn fit(
    t: &Terrain,
    name: &'static str,
    plan: &'static Plan,
    sites: &[Site],
    rng: &mut Rng,
    shore: &[usize],
) -> Option<Site> {
    let mut best = None;
    let mut score = f32::INFINITY;
    for _ in 0..if plan.shore { 240 } else { 128 } {
        let turns = rng.int(0, 3);
        let l = &plan.variants[turns as usize];
        let size = IVec2::from_array(l.size);
        let mut landing = None;
        let p = if plan.shore {
            if shore.is_empty() {
                return None;
            }
            let edge = xy(shore[rng.int(0, shore.len() as i32 - 1) as usize], t.side);
            let dir = [IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y, IVec2::X][turns as usize];
            if !inside(edge + dir, t.side) || t.ocean[index(edge + dir, t.side)] == 0 {
                continue;
            }
            let gate = l
                .exits
                .iter()
                .find(|e| ivec2(e[2], e[3]) == dir)
                .map_or(size / 2 + dir * size / 2, |e| ivec2(e[0], e[1]));
            landing = Some(edge);
            edge - gate - dir * rng.int(4, 10)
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
        let center = p + size / 2;
        let z = t.h[index(center, t.side)];
        let rough = [p, p + size, p + ivec2(size.x, 0), p + ivec2(0, size.y)]
            .iter()
            .map(|&q| (t.h[index(q, t.side)] - z).abs())
            .sum::<f32>();
        if rough < score {
            score = rough;
            best = Some(Site {
                name,
                kind: &plan.kind,
                origin: p,
                size,
                turns,
                landing,
            })
        }
    }
    best
}

pub fn place(t: &mut Terrain) -> Vec<Site> {
    let mut sites = vec![];
    if t.island.domain == 0 || t.dry.len() < 512 {
        return sites;
    }
    let mut rng = Rng::new(stage(t.island.seed, 307) as u64);
    let h = rng.unit();
    let band = t.climate.band;
    if h < 0.105 || band == 4 && !(0.20..0.88).contains(&h) {
        return sites;
    }
    let shore: Vec<_> = t.dry.iter().copied().filter(|&i| t.coast[i] == 0).collect();
    let town = h >= 0.88 && t.dry.len() >= 6500;
    let large = town || (0.7..0.78).contains(&h) && rng.unit() < 0.46;
    let mut pool: Vec<_> = PLANS
        .iter()
        .filter(|(_, p)| {
            p.regions.contains(&band)
                && (!p.large || large)
                && if h < 0.7 {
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
    let max = if h >= 0.9 && t.dry.len() >= 13500 {
        (t.dry.len() / 16000 + 3).min(6)
    } else {
        1
    };
    while sites.len() < max {
        let Some(site) = pool.iter().find_map(|(name, plan)| {
            if let Some(parent) = sites.first() {
                if sites.iter().any(|s| s.name == *name) {
                    return None;
                }
                if !PLANS[parent.name].near.contains(name)
                    && !matches!(
                        name.as_str(),
                        "guild_yard" | "exchange_square" | "well_close"
                    )
                {
                    return None;
                }
            }
            fit(t, name, plan, &sites, &mut rng, &shore)
        }) else {
            break;
        };
        stamp(t, &site);
        if let Some(edge) = site.landing {
            let gate = edge.clamp(site.origin, site.end() - IVec2::ONE);
            let d = (edge - gate).signum();
            if site.kind == "village" {
                for k in 1..(edge - gate).abs().max_element() - 1 {
                    t.cells[index(gate + d * k, t.side)][1] = 2
                }
            }
        }
        sites.push(site);
        shuffle(&mut pool, &mut rng);
    }
    for i in 1..sites.len() {
        let from: Vec<_> = sites[i].exits().collect();
        let to: Vec<_> = sites[..i].iter().flat_map(Site::exits).collect();
        if let Some((a, b)) = from
            .iter()
            .flat_map(|&a| to.iter().map(move |&b| (a, b)))
            .min_by_key(|(a, b)| (*a - *b).length_squared())
        {
            connect(t, a, b);
        }
    }
    sites
}

fn connect(t: &mut Terrain, a: IVec2, b: IVec2) {
    let start = index(a, t.side);
    let end = index(b, t.side);
    let mut from = vec![usize::MAX; t.cells.len()];
    from[start] = start;
    let mut q = VecDeque::from([start]);
    while let Some(i) = q.pop_front() {
        if i == end {
            let mut j = i;
            while j != start {
                t.cells[j][1] = 2;
                j = from[j]
            }
            t.cells[start][1] = 2;
            break;
        }
        for j in neighbors(i, t.side) {
            let c = t.cells[j];
            if from[j] == usize::MAX && c[0] != 1 && c[2..6] == [255; 4] && c[8] <= 1 {
                from[j] = i;
                q.push_back(j)
            }
        }
    }
}
pub fn details(t: &mut Terrain) {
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
                let c = t.cells[index(p + d, t.side)];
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
        t.cells[i][8] = kind;
        roots.push(p);
        target -= 1;
        if target == 0 {
            break;
        }
    }
}

fn stamp(t: &mut Terrain, site: &Site) {
    let layout = site.layout();
    for (i, finish, fixture, tiles) in &layout.cells {
        let pos = site.origin + xy(*i, layout.size[0]);
        let c = &mut t.cells[index(pos, t.side)];
        for &id in tiles {
            c[RULES[id as usize].0 as usize] = id
        }
        c[7] = *finish;
        c[8] = *fixture;
    }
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
    stamp(t, &site);
    site
}
