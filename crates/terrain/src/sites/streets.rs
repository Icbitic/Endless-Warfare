//! Streets grow out of doors and lanes that exist in the rotated plans.
//! All coordinates are local to an island. Only successful connections
//! are painted, so a rejected site never leaves half a road.
use super::*;
use glam::BVec2;
use std::{cmp::Reverse, collections::BinaryHeap};

pub(super) const MAX_RISE: f32 = 2.5;

#[derive(Clone, Copy)]
pub(crate) struct Block {
    pub min: IVec2,
    pub max: IVec2, // inclusive
}

impl Block {
    fn contains(self, p: IVec2) -> bool {
        p.cmpge(self.min).all() && p.cmple(self.max).all()
    }

    pub(crate) fn clear(self, t: &Terrain) -> bool {
        inside(self.min, t.side)
            && inside(self.max, t.side)
            && (t.center.clamp(self.min, self.max) - t.center).length_squared()
                > (t.clear + 2).pow(2)
            && (self.min.y..=self.max.y).all(|y| {
                (self.min.x..=self.max.x).all(|x| {
                    let i = index(ivec2(x, y), t.side);
                    t.h[i] > 0. && t.cells[i][1..] == crate::world::EMPTY[1..]
                })
            })
    }
}

// Extend any existing neighbourhood. Stagger the new frontage along the
// contour rather than lining up the centres of differently sized plans.
pub(super) fn grow(sites: &[Site], next: &Layout, rng: &mut Rng, reach: i32) -> Option<IVec2> {
    let neighbour = &sites[rng.int(0, sites.len() as i32 - 1) as usize];
    let entrances = &neighbour.layout().exits;
    if entrances.is_empty() {
        return None;
    }
    let &[x, y, dx, dy, _] = &entrances[rng.int(0, entrances.len() as i32 - 1) as usize];
    let d = ivec2(dx, dy);
    let exit = neighbour.origin + ivec2(x, y);
    let gate = next.exits.iter().find(|e| ivec2(e[2], e[3]) == -d)?;
    let run = rng.int(8, reach);
    let shift = rng.int(-reach, reach);
    Some(exit + d * run + d.perp() * shift - ivec2(gate[0], gate[1]))
}

// A small, padded rectangle bounds the search even on very large islands.
// Existing paving is cheapest. Prefer a few gentle turns on firm ground
// to the many tiny steps a straight rasterized diagonal would produce.
pub(crate) fn path(t: &Terrain, a: IVec2, b: IVec2, avoid: Option<Block>) -> Option<Vec<IVec2>> {
    if !inside(a, t.side) || !inside(b, t.side) || (b - a).abs().max_element() > 320 {
        return None;
    }
    let lo = (a.min(b) - 16).max(IVec2::ZERO);
    let hi = (a.max(b) + 16).min(IVec2::splat(t.side - 1));
    let size = hi - lo + 1;
    let offset = |p| index(p - lo, size.x);
    let passable = |p: IVec2| {
        let i = index(p, t.side);
        let c = t.cells[i];
        t.h[i] > 0.
            && c[2..7] == [255; 5]
            && c[8] <= 1
            && (p - t.center).length_squared() > (t.clear + 1).pow(2)
            && !avoid.is_some_and(|rect| rect.contains(p))
    };
    if !passable(a) || !passable(b) {
        return None;
    }
    let mut seen = vec![(i32::MAX, 0); (size.x * size.y) as usize];
    let mut queue = BinaryHeap::new();
    let delta = b - a;
    let span = delta.abs().max_element().max(1);
    seen[offset(a)] = (0, 0);
    queue.push(Reverse((0, 0, offset(a))));
    while let Some(Reverse((_, cost, i))) = queue.pop() {
        let (best, prev) = seen[i];
        if cost != best {
            continue;
        }
        let p = lo + xy(i, size.x);
        if p == b {
            let mut lane = vec![b];
            let mut j = i;
            while j != offset(a) {
                j = (j as i32 - seen[j].1) as usize;
                lane.push(lo + xy(j, size.x));
            }
            lane.reverse();
            return Some(lane);
        }
        let h = t.h[index(p, t.side)];
        for d in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
            let q = p + d;
            if q.cmplt(lo).any() || q.cmpgt(hi).any() || !passable(q) {
                continue;
            }
            let j = offset(q);
            let k = index(q, t.side);
            let c = t.cells[k];
            let rise = (t.h[k] - h).abs();
            if t.pass.streets() && rise > MAX_RISE {
                continue;
            }
            let stride = j as i32 - i as i32;
            let turn = if prev == 0 || stride == prev { 0 } else { 7 };
            let cross = delta.perp_dot(q - a).abs() / span;
            let step = if c[1] != 255 {
                6
            } else {
                10 + (rise * if t.pass.streets() { 18. } else { 7. }) as i32
                    + 6 * i32::from(c[0] == 13 || t.pool[k] < 2 || t.coast[k] < 2)
                    + 4 * i32::from(c[8] != 0)
                    + cross.min(9)
            };
            let next = cost + step + turn;
            if next < seen[j].0 {
                seen[j] = (next, stride);
                queue.push(Reverse((next + (q - b).abs().element_sum() * 6, next, j)));
            }
        }
    }
    None
}

pub(crate) fn pave(
    cells: &mut [crate::world::Cell],
    side: i32,
    road: &[IVec2],
    surface: u8,
    finish: u8,
) {
    for &p in road {
        let c = &mut cells[index(p, side)];
        if c[1] == 255 {
            c[1] = surface;
            c[7] = finish;
        }
    }
}

pub(super) fn join(t: &Terrain, site: &Site, neighbours: &[Site]) -> Option<Vec<IVec2>> {
    let block = Block {
        min: site.origin,
        max: site.end() - IVec2::ONE,
    };
    let mut gates = vec![];
    for (start, d) in site.approaches() {
        for (end, e) in neighbours.iter().flat_map(Site::approaches) {
            let v = end - start;
            let away = (-v.dot(d)).max(0) + v.dot(e).max(0);
            gates.push((v.abs().element_sum() + away, start, end));
        }
    }
    gates.sort_by_key(|&(cost, ..)| cost);
    gates
        .iter()
        .take(4)
        .find_map(|&(_, a, b)| path(t, a, b, Some(block)))
}

/// The front row is a public lane. A street may face the entrance or
/// run along either side of it, leaving the interior out of the search.
pub(crate) struct Frontage {
    pub lane: Vec<IVec2>,
    pub center: IVec2,
    pub facing: IVec2,
    pub paving: u8,
}

/// Keep a metre of air beside walls that can reach a plot boundary.
/// Paths can share that strip. Courtyards that already provide it need
/// no extra land, which matters on narrow headlands.
pub(crate) fn frontage(
    t: &Terrain,
    site: &Site,
    half: IVec2,
    wall_edges: BVec2,
) -> Option<Frontage> {
    let open = |p| {
        if !inside(p, t.side) {
            return true;
        }
        let cell = t.cells[index(p, t.side)];
        cell[4] == 255 && cell[6] == 255
    };
    let occupied = t.pass.streets() && matches!(site.kind, "village" | "outpost");
    let distances: &[i32] = if occupied {
        &[2, 6, 11, 16, 23, 31]
    } else {
        &[2, 6, 11, 16]
    };
    prefer(t, site, half, distances, HOUSE_FRONTS, |center, _| {
        let lo = center - half;
        let hi = center + half;
        let sides = !wall_edges.x
            || (lo.y..=hi.y).all(|y| open(ivec2(lo.x - 1, y)) && open(ivec2(hi.x + 1, y)));
        let ends = !wall_edges.y
            || (lo.x..=hi.x).all(|x| open(ivec2(x, lo.y - 1)) && open(ivec2(x, hi.y + 1)));
        if !sides || !ends {
            return None;
        }
        if occupied {
            return conditions::footing(t, lo, half * 2 + 1);
        }
        Some(0)
    })
}

pub(super) const HOUSE_FRONTS: &[IVec2] = &[IVec2::NEG_Y, IVec2::Y];

// Houses have a painted front and back. Cultivated lots can also
// turn sideways so the furrows follow the local contour.
pub(super) fn prefer(
    t: &Terrain,
    site: &Site,
    half: IVec2,
    distances: &[i32],
    fronts: &[IVec2],
    adjustment: impl Fn(IVec2, IVec2) -> Option<i32>,
) -> Option<Frontage> {
    let mut choices = Vec::new();
    for (start, d) in site.approaches() {
        let paving = if t.cells[index(start - d, t.side)][1] == 3 {
            3
        } else {
            2
        };
        for &facing in fronts {
            if d == facing {
                continue;
            }
            let across = facing.perp().abs();
            let extent = across * half.x + facing.abs() * half.y;
            let setback = d.dot(across).abs() * half.x;
            for &run in distances {
                for jog in [0, -5, 5, -11, 11] {
                    let gate = start + d * (run + setback) + d.perp() * jog;
                    let center = gate - facing * half.y;
                    let footprint = Block {
                        min: center - extent,
                        max: center + extent,
                    };
                    if !footprint.clear(t) {
                        continue;
                    }
                    let Some(extra) = adjustment(center, facing) else {
                        continue;
                    };
                    let h = t.h[index(center, t.side)];
                    let grade = square(1)
                        .map(|s| (t.h[index(center + s * extent, t.side)] - h).abs())
                        .sum::<f32>();
                    let cost = extra + (grade * 16.) as i32 + run * 3 + jog.abs() * 2;
                    let mut buildings = footprint;
                    buildings.max -= facing.max(IVec2::ZERO);
                    buildings.min -= facing.min(IVec2::ZERO);
                    choices.push((cost, start, gate, buildings, center, facing, paving));
                }
            }
        }
    }
    choices.sort_by_key(|&(cost, ..)| cost);
    for (_, start, gate, buildings, center, facing, paving) in choices.into_iter().take(8) {
        if let Some(lane) = path(t, start, gate, Some(buildings)) {
            return Some(Frontage {
                center,
                facing,
                paving,
                lane,
            });
        }
    }
    None
}
