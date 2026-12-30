//! Smaller holdings share the parent farm's headland and cart track.
use super::*;
use crate::sites::streets::Block;

const SAGE: u8 = 39;
const CABBAGE: u8 = 40;
const TARO: u8 = 41;
const CITRUS: u8 = 42;
const RADISH: u8 = 43;
const PUMPKIN: u8 = 44;

pub(super) fn extend(t: &mut Terrain, parent: &Farm, site: &Site) {
    if !agrarian(site) && parent.seed & 1 == 0 {
        return;
    }
    let mut options = Vec::new();
    for hand in [-1, 1] {
        for (run, inset) in [(21, 7), (20, 11), (23, 9)] {
            let across = parent.across * hand;
            let gate = parent.gate;
            let start = parent.center + gate * HALF.y;
            let center = start + across * run - gate * inset;
            let extent = across.abs() * 7 + gate.abs() * 6;
            let block = Block {
                min: center - extent,
                max: center + extent,
            };
            if !block.clear(t) {
                continue;
            }
            let Some(cost) = quality(t, center, extent) else {
                continue;
            };
            let seed = hash(run, hand, parent.seed) as i32;
            let garden = Farm {
                center,
                across,
                gate,
                seed,
            };
            options.push((cost + (seed & 7), hand, garden, block));
        }
    }
    options.sort_by_key(|c| c.0);
    let mut planted = None;
    for (_, hand, farm, block) in options {
        if planted == Some(hand) || !block.clear(t) {
            continue;
        }
        let start = parent.center + parent.gate * HALF.y;
        let entry = farm.center + farm.gate * 6;
        let avoid = Block {
            min: block.min - farm.gate.min(IVec2::ZERO),
            max: block.max - farm.gate.max(IVec2::ZERO),
        };
        let Some(lane) = streets::path(t, start, entry, Some(avoid)) else {
            continue;
        };
        // Follow the headland instead of cutting across the productive beds.
        if lane.len() > 34
            || lane.iter().any(|&p| {
                let d = p - parent.center;
                d.dot(parent.across).abs() < 12 && d.dot(parent.gate) < 11
            })
        {
            continue;
        }
        streets::pave(&mut t.cells, t.side, &lane, 2, 0);
        beds(t, &farm);
        if planted.is_some() || !agrarian(site) || parent.seed & 2 != 0 {
            break;
        }
        planted = Some(hand);
    }
}

fn quality(t: &Terrain, p: IVec2, extent: IVec2) -> Option<i32> {
    let mut low = f32::MAX;
    let mut high = f32::MIN;
    let mut value = 0;
    let mut fertile = 0;
    for d in square(2) {
        let i = index(p + d * extent / 2, t.side);
        if t.coast[i] < 3 || t.cells[i][0] == 18 {
            return None;
        }
        low = low.min(t.h[i]);
        high = high.max(t.h[i]);
        fertile += i32::from(t.cells[i][0] == 0);
        value += i32::from(t.pool[i] <= 8) + i32::from((-0.08..0.36).contains(&t.moisture[i]));
    }
    let rise = high - low;
    (rise < 7. && fertile >= 14).then_some((rise * 10.) as i32 - value)
}

fn beds(t: &mut Terrain, farm: &Farm) {
    let i = index(farm.center, t.side);
    let irrigated = t.pool[i] <= 8 || t.climate.wet >= 0.62;
    let crops = match (t.climate.band, irrigated) {
        (0, true) => [TARO, PUMPKIN],
        (0, false) | (1, false) => [CITRUS, SAGE],
        (1, true) => [RADISH, CITRUS],
        (_, true) => [CABBAGE, RADISH],
        _ => [SAGE, PUMPKIN],
    };
    for y in -5..=5 {
        for x in -6..=6 {
            let i = farm.at(t, x, y);
            t.cells[i][8] = 1;
            if x == 0 && y >= -3 {
                t.cells[i][1] = 2;
            }
        }
    }
    // Two deep beds flank the barrow path. Stagger the seedlings
    // and leave a short unplanted end for baskets and turning.
    for side in [-1, 1] {
        let variety = usize::from((side > 0) ^ (farm.seed & 8 == 0));
        let crop = crops[variety];
        let shift = if side > 0 {
            farm.seed.rem_euclid(3) - 1
        } else {
            0
        };
        for (row, y) in [-4, 0, 3].into_iter().enumerate() {
            let y = y + shift;
            let short = hash(side, y, farm.seed) & 3 == 0;
            let end = if short { 5 } else { 6 };
            let height = t.h[farm.at(t, 4 * side, y)];
            for dy in 0..=1 {
                for x in 2..=end {
                    if x == end && dy == 0 && short {
                        continue;
                    }
                    let i = farm.at(t, x * side, y + dy);
                    t.h.to_mut()[i] = height;
                    t.cells[i][2] = 15;
                }
            }
            let inset = i32::from(row == 1 && !short);
            farm.prop(t, (2 + inset) * side, y, crop);
            farm.prop(t, (end - 1 + inset) * side, y + 1, crop);
        }
    }
    if farm.seed & 1 == 0 {
        for x in -6..=-2 {
            let i = farm.at(t, x, 5);
            t.cells[i][3] = 8;
        }
    }
    farm.prop(t, -2, -2, if irrigated { 10 } else { 3 });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sites::tests::{plain, reachable};

    #[test]
    fn crop_pairs_share_the_cart_entrance_and_respect_the_coast() {
        let mut t = plain();
        let empty = t.cells[0];
        let site = Site {
            name: "market_garden",
            kind: "village",
            origin: ivec2(30, 30),
            size: ivec2(23, 17),
            turns: 0,
            landing: None,
        };
        for gate in [IVec2::X, IVec2::NEG_X, IVec2::Y, IVec2::NEG_Y] {
            let parent = Farm {
                center: ivec2(64, 64),
                gate,
                across: gate.perp(),
                seed: 0,
            };
            let entrance = parent.center + gate * 11;
            for (band, wet, pair) in [
                (0, 0.8, [TARO, PUMPKIN]),
                (1, 0.45, [CITRUS, SAGE]),
                (2, 0.7, [CABBAGE, RADISH]),
            ] {
                t.climate.band = band;
                t.climate.wet = wet;
                t.cells.fill(empty);
                t.coast.fill(255);
                t.cells[index(entrance, t.side)][1] = 2;
                extend(&mut t, &parent, &site);
                let reached = reachable(&t.cells, t.side, entrance);
                for hand in [-1, 1] {
                    let gate = entrance + parent.across * hand * 20;
                    assert!(reached.iter().any(|p| (*p - gate).length_squared() < 49));
                    for crop in pair {
                        assert!(t.cells.iter().enumerate().any(|(i, c)| c[8] == crop
                            && (xy(i, t.side) - parent.center).dot(parent.across) * hand > 12
                            && c[2] == 15));
                    }
                }
                t.cells.fill(empty);
                t.coast.fill(2);
                extend(&mut t, &parent, &site);
                assert!(t.cells.iter().all(|&c| c == empty));
            }
        }
    }
}
