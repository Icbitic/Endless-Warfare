//! Extend an existing breach through the exposed paving. Keep the
//! supports, thresholds and the approach to the surviving relic intact.
use super::*;
use crate::random::hash;

// The broad spaces drawn for the broken axle and fallen beams can
// carry surviving tools of the old trade. Leave the smaller fragments
// and every tradition's individual centrepiece in their original places.
pub(super) fn salvage(id: u8, seed: u32) -> Option<u8> {
    let gear = match industry(id) {
        "netmakers_cove" | "sail_loft" | "smokehouse_bay" => [12, 65], // anchor, posts
        "timber_wharf" | "timber_post" => [46, 93],                    // stump, old planks
        "mill_court" | "bakehouse" | "bread_market" | "harvest_croft" => [29, 27],
        "potters_gate" | "potters_close" | "kiln_terraces" => [3, 82],
        "indigo_yard" => [83, 3], // washing tub, dye jars
        "orchard_row" | "fruit_press" | "market_garden" => [20, 76],
        "lantern_row" => [90, 49],
        "well_close" => [86, 89],
        "exchange_square" | "palm_market" | "guild_yard" => [4, 87],
        _ => return None,
    };
    Some(gear[(seed >> 8) as usize & 1])
}

pub(super) fn weather(t: &mut Terrain, center: IVec2, id: u8) {
    let seed = hash(center.x, center.y, t.island.seed);
    let age = seed % 5;
    if age == 0 {
        return;
    }
    let s = t.side;
    let lot = (-PUBLIC_HALF.y..=PUBLIC_HALF.y).flat_map(|y| {
        (-PUBLIC_HALF.x..=PUBLIC_HALF.x).map(move |x| index(center + ivec2(x, y), s))
    });
    if let Some(prop) = salvage(id, seed) {
        for i in lot.clone() {
            if matches!(t.cells[i][8], 27 | 115) {
                t.cells[i][8] = prop;
            }
        }
    }
    let finish = COMMON + id;
    let exposed = |i: usize| {
        let c = t.cells[i];
        c[2] == 5
            && c[6] == 255
            && c[7] == finish
            && c[8] == 0
            && !neighbors(i, s).any(|j| matches!(t.cells[j][8], 196 | 197 | 203 | 204))
    };
    let opening = |j: usize| {
        let c = t.cells[j];
        c[2] == 255 && c[7] == finish && c[8] == 1
    };
    let slabs: Vec<_> = lot.filter(|&i| exposed(i)).collect();
    let Some(&start) = slabs
        .iter()
        .filter(|&&i| neighbors(i, s).any(opening))
        .max_by_key(|&&i| {
            let p = xy(i, s);
            let space = neighbors(i, s).filter(|&j| exposed(j)).count();
            (space, hash(p.x, p.y, seed as i32))
        })
    else {
        return;
    };
    let wet = t.climate.wet + t.moisture[start] * 0.4 > 0.65;
    let limit = (slabs.len() / 3).min(1 + 2 * age as usize + 3 * usize::from(wet));
    if limit == 0 {
        return;
    }
    let mut breach = vec![start];
    while breach.len() < limit {
        let next = slabs
            .iter()
            .copied()
            .filter(|&i| !breach.contains(&i) && neighbors(i, s).any(|j| breach.contains(&j)))
            .min_by_key(|&i| {
                let p = xy(i, s);
                let radius = (p - xy(start, s)).length_squared();
                radius * 3 + (hash(p.x, p.y, seed as i32) % 13) as i32
            });
        let Some(i) = next else { break };
        breach.push(i);
    }
    for &i in &breach {
        t.cells[i][2] = 255;
        t.cells[i][8] = 1;
    }
    // Leave one trace on a wide patch of bare ground. The surrounding
    // broken edges and wall plants use the normal material and yard rules.
    if breach.len() >= 5
        && let Some(&i) = breach.iter().find(|&&i| {
            square(1).all(|d| {
                let q = xy(i, s) + d;
                if !inside(q, s) {
                    return false;
                }
                let c = t.cells[index(q, s)];
                c[1] == 255 && c[3] == 255 && c[4] == 255 && c[8] <= 1
            })
        })
    {
        t.cells[i][8] = if wet && t.climate.band < 3 { 39 } else { 9 };
    }
}

#[test]
fn missing_paving_spreads_only_from_existing_breaches() {
    use crate::sites::tests::plain;
    let mut t = plain();
    let empty = t.cells[0];
    let mut examples = 0;
    let mut trades = std::collections::HashSet::new();
    for id in 1..=STYLES.len() as u8 {
        let center = ivec2(42 + i32::from(id % 50), 54 + i32::from(id / 50));
        let lot = Frontage {
            center,
            lane: vec![],
            facing: IVec2::Y,
            paving: 2,
        };
        t.cells.fill(empty);
        stamp(&mut t.cells, t.side, lot, id, Use::Remains, false);
        let old = t.cells.clone();
        weather(&mut t, center, id);
        let mut lost = Vec::new();
        let mut gaps = Vec::new();
        for (i, &c) in t.cells.iter().enumerate() {
            let prev = old[i];
            if prev[8] == 1 && prev[7] == COMMON + id {
                gaps.push(i);
            }
            if prev == c {
                continue;
            }
            assert_eq!(prev[..2], c[..2]);
            assert_eq!(prev[3..8], c[3..8]);
            if prev[2] != c[2] {
                assert_eq!((prev[2], prev[6], prev[8]), (5, 255, 0));
                assert_eq!(c[2], 255);
                assert!(matches!(c[8], 1 | 9 | 39));
                assert!(neighbors(i, t.side).all(|j| !matches!(old[j][8], 196 | 197 | 203 | 204)));
                lost.push(i);
            } else {
                assert!(matches!(prev[8], 27 | 115));
                trades.insert(c[8]);
            }
        }
        if !lost.is_empty() {
            examples += 1;
            assert!(lost.len() <= 12);
            while !lost.is_empty() {
                let next = lost
                    .iter()
                    .position(|&i| neighbors(i, t.side).any(|j| gaps.contains(&j)))
                    .expect("isolated hole");
                gaps.push(lost.swap_remove(next));
            }
        }
    }
    assert!(examples > 50, "{examples} eroded lots");
    assert!(trades.len() > 6, "{trades:?}");
}
