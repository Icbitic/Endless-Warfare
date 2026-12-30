//! Finish public streets once all houses, fields and older quarters have
//! claimed their lots. Keep small camps and abandoned sites quiet.
use super::*;
use crate::{random::hash, world::Cell};

pub(crate) const PIER_REACH: i32 = 7;
pub(crate) const DECK: u8 = 14; // The ordinary, walkable timber bridge.

fn lane(c: Cell) -> bool {
    matches!(c[1], 2 | 3)
}

// An unpainted work yard belongs to a farm or an older island site.
// Only clear land and the village's own grass margins may be built over.
pub(crate) fn buildable(c: Cell) -> bool {
    c[1..7] == [255; 6] && c[7] <= 6 && (c[8] == 0 || c[8] == 1 && c[7] > 0)
}

pub(super) fn yard(t: &Terrain, p: IVec2) -> bool {
    if !inside(p, t.side) || (p - t.center).length_squared() <= (t.clear + 2).pow(2) {
        return false;
    }
    let i = index(p, t.side);
    t.h[i] > 0. && buildable(t.cells[i])
}

// A well, mill or row of stalls draws the paving towards it. Follow
// the busiest street and leave grass behind walls, fences and counters.
fn square_at(t: &mut Terrain, site: &Site) {
    let seed = t.island.seed;
    let side = t.side;
    let at = |p| t.cells[index(p, side)];
    let mut best = None;
    let mut score = 0;
    let stops: Vec<_> = site
        .positions()
        .filter_map(|p| {
            let appeal = match at(p)[8] {
                18 | 23 | 85 | 97..=101 | 109 | 113..=114 => 7, // public errands
                19 | 24 | 29 | 64 | 70 | 94 | 104 | 107 | 111..=112 => 4, // work
                196 | 197 => 2,
                _ => return None,
            };
            Some((p, appeal))
        })
        .collect();
    for p in site.positions() {
        let i = index(p, side);
        if !lane(t.cells[i]) || t.cells[i][7] > 6 {
            continue;
        }
        let traffic = |d| {
            [-2, -1, 1, 2]
                .into_iter()
                .filter(|&k| lane(at(p + d * k)))
                .count()
        };
        let x = traffic(IVec2::X);
        let y = traffic(IVec2::Y);
        if x + y < 3 {
            continue;
        }
        let activity: i32 = stops
            .iter()
            .map(|&(q, weight)| weight * (7 - (q - p).abs().element_sum()).max(0))
            .sum();
        let space = square(2).filter(|d| yard(t, p + d)).count() as i32;
        let value = activity + space + (x.min(y) * 4) as i32 + (hash(p.x, p.y, seed) % 6) as i32;
        if value > score {
            score = value;
            best = Some((p, if x >= y { IVec2::X } else { IVec2::Y }));
        }
    }
    let Some((p, d)) = best else { return };
    let hub = at(p);
    let material = hub[7].max(1);
    let radius = match site.sign() {
        Sign::Market => 4,
        _ if site.size.x * site.size.y >= 750 => 3,
        _ => 2,
    };
    let reach = [-1, 1].map(|sign| {
        let traffic = stops
            .iter()
            .filter_map(|&(target, priority)| {
                let v = target - p;
                let width = v.dot(d.perp()) * sign;
                (v.dot(d).abs() <= radius && (1..=4).contains(&width) && priority > 2)
                    .then_some(width)
            })
            .max()
            .unwrap_or(1);
        traffic.min(radius)
    });
    let h = t.h[index(p, side)];
    for along in -radius..=radius {
        let q = p + d * along;
        if !inside(q, side) || !lane(t.cells[index(q, side)]) {
            continue;
        }
        for (sign, depth) in [-1, 1].into_iter().zip(reach) {
            let corner = along.abs() == radius && (hub[1] == 2 || depth == 1);
            let width = depth - i32::from(corner);
            for across in 1..=width {
                let r = q + d.perp() * (across * sign);
                if !inside(r, side) {
                    break;
                }
                let i = index(r, side);
                let c = t.cells[i];
                if lane(c) {
                    continue;
                }
                // The apron can run up to and under a counter. Never
                // expose a yard beyond it or replace the prop itself.
                let counter = matches!(c[8], 18 | 23 | 85 | 97..=101)
                    && c[1..7] == [255; 6]
                    && (1..=6).contains(&c[7]);
                if !counter && !yard(t, r) {
                    break;
                }
                if (t.h[i] - h).abs() > 1.4 + along.abs() as f32 * 0.3 {
                    break;
                }
                t.cells[i][1] = hub[1];
                t.cells[i][7] = material;
                if counter {
                    break;
                }
                t.cells[i][8] = 1;
            }
        }
    }
}

// An inland draw-off needs a clear dry lip beside real fresh water.
// Preserve the bank distances from before any farm ponds were dug.
fn water(t: &mut Terrain, site: &Site, previous: &[IVec2]) -> Option<IVec2> {
    let side = t.side;
    let mut options = Vec::new();
    for (start, d) in site.approaches() {
        if !lane(t.cells[index(start - d, side)]) {
            continue;
        }
        for along in 2..=38 {
            for offset in -16..=16 {
                let q = start + d * along + d.perp() * offset;
                if !inside(q, side) {
                    continue;
                }
                let i = index(q, side);
                if t.pool[i] != 0
                    || t.coast[i] < 4
                    || t.h[i] > 2.4
                    || !yard(t, q)
                    || previous.iter().any(|&p| (q - p).length_squared() < 50 * 50)
                {
                    continue;
                }
                let Some(wet) = neighbors(i, side).find(|&j| t.h[j] <= 0. && t.ocean[j] == 0)
                else {
                    continue;
                };
                let inward = q - xy(wet, side);
                if !yard(t, q + inward) || !yard(t, q + inward * 2) {
                    continue;
                }
                let cramped = loading_space(t, q, inward).is_none();
                let cost =
                    along + offset.abs() + (t.h[i] * 6.) as i32 + if cramped { 12 } else { 0 };
                options.push((cost, start - d, q, inward));
            }
        }
    }
    options.sort_by_key(|e| e.0);
    for &(_, start, bank, inland) in options.iter().take(6) {
        let Some(mut path) = streets::path(t, start, bank + inland, None) else {
            continue;
        };
        if (t.h[index(bank + inland, side)] - t.h[index(bank, side)]).abs() > streets::MAX_RISE
            || path.len() > 49
            || path.contains(&bank)
            || path.iter().any(|&p| {
                let c = t.cells[index(p, side)];
                !lane(c) && (c[7] != 0 || c[8] != 0)
            })
        {
            continue;
        }
        let washing = matches!(site.name, "wash_green" | "indigo_yard" | "mill_court");
        path.push(bank);
        streets::pave(&mut t.cells, side, &path, if washing { 3 } else { 2 }, 2);
        let cargo = if washing {
            [83, 47]
        } else if t.moisture[index(bank, side)] > 0.2 {
            [89, 21]
        } else {
            [86, 3]
        };
        landing(t, bank, inland, cargo);
        return Some(bank);
    }
    None
}

fn loading_space(t: &Terrain, bank: IVec2, inland: IVec2) -> Option<IVec2> {
    [-inland.perp(), inland.perp()].into_iter().find(|&cross| {
        let p = bank + inland + cross * 2;
        square(1).all(|d| yard(t, p + d))
    })
}

// A two metre landing. Put tools beside the lane and keep the walk
// to the water clear.
fn landing(t: &mut Terrain, bank: IVec2, inland: IVec2, cargo: [u8; 2]) -> bool {
    let side = t.side;
    let shore = t.cells[index(bank, side)];
    let Some(cross) = loading_space(t, bank, inland) else {
        return false;
    };
    streets::pave(
        &mut t.cells,
        side,
        &[bank + cross, bank + cross + inland],
        shore[1],
        shore[7],
    );
    let p = bank + inland + cross * 2;
    t.cells[index(p, side)][8] = cargo[0];
    let rack = p + inland * 3 + cross;
    if square(1).all(|d| yard(t, rack + d)) {
        t.cells[index(rack, side)][8] = cargo[1];
    }
    true
}

// Stop at the first berth with room on either side. A steep lip, a
// narrow channel or a tidal flat gets a beach landing instead. A deck
// spans the existing sea cells without raising or draining them.
fn pier(t: &mut Terrain, bank: IVec2, out: IVec2) -> bool {
    let s = t.side;
    if t.h[index(bank, s)] > 1.5 || out.length_squared() != 1 {
        return false;
    }
    let sea = |q| inside(q, s) && t.ocean[index(q, s)] != 0;
    let mut end = 0;
    for n in 1..=PIER_REACH {
        let p = bank + n * out;
        if !sea(p) || t.cells[index(p, s)] != crate::world::EMPTY {
            break;
        }
        let depth = -t.h[index(p, s)];
        if depth > 4. {
            break;
        }
        if n >= 3 && depth >= 0.8 && sea(p + out) && sea(p + out.perp()) && sea(p - out.perp()) {
            end = n;
            if depth >= 1.9 {
                break;
            }
        }
    }
    for n in 1..=end {
        t.cells[index(bank + n * out, s)][1] = DECK;
    }
    end > 0
}

fn quay(t: &mut Terrain, site: &Site, bank: IVec2) {
    let inland = (bank.clamp(site.origin, site.end() - 1) - bank).signum();
    if !lane(t.cells[index(bank, t.side)]) {
        return;
    }
    let deck = site.name != "netmakers_cove" && pier(t, bank, -inland);
    let cargo = match site.name {
        "timber_wharf" => [53, 93],   // crane and planks
        "netmakers_cove" => [13, 11], // drying net and coil
        "smokehouse_bay" => [76, 13],
        _ if !deck && t.h[index(bank, t.side)] > 0.9 => [75, 65], // haul up a steep bank
        _ if !deck => [13, 48], // spread nets and cloth on the strand
        _ => match hash(bank.x, bank.y, t.island.seed) % 4 {
            0 => [65, 48], // mooring posts and folded sails
            1 => [75, 11],
            2 => [12, 76],
            _ => [62, 59], // bollards and freight
        },
    };
    // On a point of land the first patch wide enough to unload can be
    // several metres back. Follow the road only as far as its first turn.
    for n in 0..=3 {
        let p = bank + n * inland;
        if !lane(t.cells[index(p, t.side)]) || landing(t, p, inland, cargo) {
            break;
        }
    }
}

// The first roads follow the order the wards were founded. An unused
// gate can close a later loop, but only if it saves a substantial walk.
fn nearby(t: &Terrain, a: IVec2, b: IVec2, limit: usize) -> bool {
    let start = index(a, t.side);
    let end = index(b, t.side);
    let mut seen = std::collections::HashSet::from([start]);
    let mut fringe = VecDeque::from([(start, 0)]);
    while let Some((i, n)) = fringe.pop_front() {
        if i == end {
            return true;
        }
        if n == limit {
            continue;
        }
        for j in neighbors(i, t.side) {
            if lane(t.cells[j]) && seen.insert(j) {
                fringe.push_back((j, n + 1));
            }
        }
    }
    false
}

// A cart can join the middle of a road, including the lane to a
// landing. Outside the market's reserved ground, consider the closest
// street to each entrance. The original village gates remain candidates
// for more distant sites, or if a steep bank blocks the first choice.
pub(crate) fn connect_market(
    t: &mut Terrain,
    center: IVec2,
    radius: i32,
    gates: [IVec2; 3],
    sites: &[Site],
) -> bool {
    let mut links = Vec::new();
    for gate in gates {
        let distance = |p: IVec2| (p - gate).abs().element_sum();
        let street = square(2 * radius + 1)
            .filter(|d| d.abs().max_element() > radius)
            .map(|d| center + d)
            .filter(|&p| inside(p, t.side) && lane(t.cells[index(p, t.side)]))
            .min_by_key(|&p| distance(p));
        for p in street.into_iter().chain(sites.iter().flat_map(Site::exits)) {
            links.push((distance(p), gate, p));
        }
    }
    links.sort_unstable_by_key(|&(cost, gate, end)| (cost, gate.y, gate.x, end.y, end.x));
    links.dedup();
    let mut joined = None;
    for (cost, gate, end) in links {
        if let Some(first) = joined {
            if cost > 2 * radius {
                break;
            }
            if first == gate || nearby(t, gate, end, 2 * cost as usize) {
                continue;
            }
        }
        let Some(road) = streets::path(t, gate, end, None) else {
            continue;
        };
        if joined.is_some()
            && (road.len() > cost as usize + 6 || nearby(t, gate, end, road.len() * 2))
        {
            continue;
        }
        streets::pave(&mut t.cells, t.side, &road, 2, 0);
        if joined.replace(gate).is_some() {
            break;
        }
    }
    joined.is_some()
}

fn shortcut(t: &mut Terrain, sites: &[Site]) {
    let mut links = Vec::new();
    for (n, site) in sites.iter().enumerate() {
        if site.kind != "village" {
            continue;
        }
        for (p, d) in site.approaches() {
            if !yard(t, p) {
                continue;
            }
            for (q, e) in sites[..n]
                .iter()
                .filter(|s| s.kind == "village")
                .flat_map(Site::approaches)
            {
                let span = q - p;
                let length = span.abs().element_sum();
                if length <= 48
                    && span.dot(d) >= 0
                    && span.dot(e) <= 0
                    && lane(t.cells[index(q - e, t.side)])
                {
                    links.push((length, p - d, q - e));
                }
            }
        }
    }
    links.sort_by_key(|link| link.0);
    for (length, a, b) in links.into_iter().take(6) {
        let Some(road) = streets::path(t, a, b, None) else {
            continue;
        };
        if road.len() > length as usize + 10 || nearby(t, a, b, road.len() * 2) {
            continue;
        }
        if road.iter().any(|&p| {
            let i = index(p, t.side);
            !lane(t.cells[i])
                && (t.cells[i][7] != 0 || t.cells[i][8] != 0 || t.coast[i] < 2 || t.pool[i] == 0)
        }) {
            continue;
        }
        streets::pave(&mut t.cells, t.side, &road, 2, 2);
        break;
    }
}

// A distant quarter with no freshwater landing can share a public
// well. Set it back from the thoroughfare on the driest level apron.
fn water_supply(t: &mut Terrain, site: &Site) -> Option<IVec2> {
    let side = t.side;
    let center = site.origin + site.size / 2;
    let mut best = None;
    let mut score = i32::MAX;
    for p in site.positions() {
        let road = t.cells[index(p, side)];
        if !lane(road) || road[8] > 1 {
            continue;
        }
        for d in SEAWARD {
            let q = p + d * 2;
            let i = index(q, side);
            if t.coast[i] < 4 || t.pool[i] < 2 || !square(1).all(|e| yard(t, q + e)) {
                continue;
            }
            let grade = square(1)
                .map(|e| (t.h[index(q + e, side)] - t.h[i]).abs())
                .fold(0f32, f32::max);
            let rise = (t.h[index(p, side)] - t.h[i]).abs();
            let cost = (q - center).abs().element_sum()
                + ((grade + rise) * 5.) as i32
                + i32::from(t.cells[i][0] != 0) * 5;
            if rise <= streets::MAX_RISE && cost < score {
                best = Some((p, d, road[1], road[7]));
                score = cost;
            }
        }
    }
    let (p, d, paving, finish) = best?;
    let q = p + d * 2;
    let lip = q - d;
    streets::pave(
        &mut t.cells,
        side,
        &[lip, lip + d.perp(), lip - d.perp()],
        paving,
        finish,
    );
    let fixture = if t.climate.band >= 3 || matches!(site.sign(), Sign::Wharf) {
        85 // hand pump
    } else if t.climate.wet < 0.45 || matches!(site.sign(), Sign::Market) {
        18 // covered well
    } else {
        67
    }; // stone basin
    t.cells[index(q, side)][8] = fixture;
    if fixture == 85 {
        // Only the one-cell hand pump leaves room for a pail.
        t.cells[index(q + d.perp().abs(), side)][8] = 89;
    }
    Some(q)
}

pub(crate) fn finish(t: &mut Terrain, sites: &[Site]) {
    if sites.len() > 1 {
        shortcut(t, sites);
    }
    let mut banks = Vec::new();
    for site in sites.iter().filter(|s| s.kind == "village") {
        if let Some(bank) = site.landing {
            quay(t, site, bank);
        }
        if banks.len() < 2
            && let Some(bank) = water(t, site, &banks)
        {
            banks.push(bank);
        }
        square_at(t, site);
    }
    let villages = || sites.iter().filter(|s| s.kind == "village");
    banks.extend(
        villages()
            .flat_map(Site::positions)
            .filter(|&p| matches!(t.cells[index(p, t.side)][8], 18 | 67 | 85)),
    );
    for site in villages() {
        let center = site.origin + site.size / 2;
        if !banks
            .iter()
            .any(|&q| (q - center).length_squared() <= 55 * 55)
            && let Some(p) = water_supply(t, site)
        {
            banks.push(p);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sites::tests::{check_wall_joins, plain};

    fn town(t: &mut Terrain, name: &'static str, origin: IVec2, turns: usize) -> Site {
        let site = Site {
            name,
            kind: "village",
            origin,
            turns: turns as i32,
            size: IVec2::from_array(PLANS[name].variants[turns].size),
            landing: None,
        };
        stamp(t, &site, true);
        site
    }

    #[test]
    fn market_reaches_an_existing_street_outside_its_own_lot() {
        let mut t = plain();
        let p = IVec2::splat(64);
        let gates = [p - ivec2(10, 0), p + ivec2(10, 0), p + ivec2(0, 9)];
        for x in -10..=10 {
            t.cells[index(p + ivec2(x, 0), t.side)][1] = 3;
        }
        for y in 0..=9 {
            t.cells[index(p + ivec2(0, y), t.side)][1] = 3;
        }
        let before = t.cells.clone();
        assert!(!connect_market(&mut t, p, 12, gates, &[]));
        assert_eq!(before, t.cells);
        // An existing waterfront road, well away from its two endpoints.
        let junction = p + ivec2(0, 16);
        for x in -20..=20 {
            t.cells[index(junction + ivec2(x, 0), t.side)][1] = 3;
        }
        assert!(connect_market(&mut t, p, 12, gates, &[]));
        assert!(nearby(&t, gates[2], junction, 7));
        assert_eq!(t.cells[index(junction, t.side)][1], 3);
        // The first lane uses six new cells. Either far gate would save
        // a 36-step detour, but only one gets a second lane (15 cells).
        assert_eq!(t.cells.iter().filter(|c| c[1] == 2).count(), 6 + 15);
        assert_ne!(
            nearby(&t, gates[0], gates[0] + ivec2(0, 16), 16),
            nearby(&t, gates[1], gates[1] + ivec2(0, 16), 16)
        );
    }

    #[test]
    fn courtyards_keep_old_roads_doors_and_workstations() {
        let mut t = plain();
        let empty = t.cells[0];
        let mut count = 0;
        for (name, plan) in PLANS.iter().filter(|(_, p)| p.kind == "village") {
            for k in 0..plan.variants.len() {
                t.cells.fill(empty);
                let site = town(&mut t, name, ivec2(44, 44), k);
                let original = t.cells.clone();
                let sites = [site];
                crate::traditions::furnish(&mut t, &sites);
                crate::traditions::extend(&mut t, &sites);
                let before = t.cells.clone();
                finish(&mut t, &sites);
                check_wall_joins(&t.cells, t.side, name);
                for (i, &c) in t.cells.iter().enumerate() {
                    let old = original[i];
                    if old[8] > 1 {
                        assert_eq!(c[8], old[8], "{name}");
                    }
                    if lane(old) {
                        assert_eq!(c[1], old[1], "{name}");
                    }
                    if before[i] != c {
                        assert!(lane(c) || matches!(c[8], 18 | 67 | 85 | 89));
                        assert_eq!(c[2..7], [255; 5]);
                        assert!(neighbors(i, t.side).any(|j| lane(t.cells[j])));
                        count += 1;
                    }
                }
            }
        }
        assert!(count > 500);
    }

    #[test]
    fn a_dry_district_shares_one_well_and_keeps_the_lane_clear() {
        let mut t = plain();
        let district = town(&mut t, "wheelwright", ivec2(48, 48), 0);
        let sources = |t: &Terrain| {
            t.cells
                .iter()
                .filter(|c| matches!(c[8], 18 | 67 | 85))
                .count()
        };
        assert_eq!(sources(&t), 0);
        finish(&mut t, &[district]);
        assert_eq!(sources(&t), 1);
        assert!(
            t.cells
                .iter()
                .filter(|c| matches!(c[8], 18 | 67 | 85))
                .all(|&c| !lane(c))
        );
    }

    #[test]
    fn a_lane_reaches_a_real_freshwater_bank_without_cutting_planted_ground() {
        let mut t = plain();
        let site = town(&mut t, "well_close", ivec2(48, 48), 0);
        let (p, d) = site.approaches().next().unwrap();
        let cell = |n| index(p + d * n, 128);
        t.h.to_mut()[cell(10)] = -1.;
        t.cells[cell(10)][0] = 1;
        t.h.to_mut()[cell(9)] = 0.5;
        assert_eq!(water(&mut t, &site, &[]), None, "a later dug pool");
        t.pool[cell(9)] = 0;
        t.coast[cell(9)] = 0;
        assert_eq!(water(&mut t, &site, &[]), None, "a brackish inlet");
        t.coast[cell(9)] = 255;
        assert_eq!(water(&mut t, &site, &[]), None, "the final step is a drop");
        t.h.to_mut()[cell(8)] = 2.;
        t.cells[cell(4)][2] = 15;
        let crop = t.cells[cell(4)];
        let bank = water(&mut t, &site, &[]).unwrap();
        assert_eq!(bank, p + d * 9);
        assert!(nearby(&t, p - d, bank, 20));
        assert_eq!(t.cells[cell(4)], crop);
        assert!(!lane(t.cells[cell(10)]));
    }

    #[test]
    fn a_shortcut_links_wards_and_respects_existing_short_walks() {
        let mut t = plain();
        let a = town(&mut t, "caravan_court", ivec2(16, 50), 0);
        let b = town(&mut t, "caravan_court", ivec2(74, 49), 0);
        let start = ivec2(51, 62);
        let end = ivec2(74, 62);
        assert!(!nearby(&t, start, end, 48));
        let sites = [a, b];
        shortcut(&mut t, &sites);
        assert!(nearby(&t, start, end, 28));
        let connected = t.cells.clone();
        shortcut(&mut t, &sites);
        assert!(connected == t.cells);
    }
}
