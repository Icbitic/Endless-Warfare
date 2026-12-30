//! Compare land under a plan with land it can use just outside the walls.
//! Survey and simulation call the same function, before the first tree grows.
use super::*;

// Navigable water ahead, shelter on both sides. A bay can be quite narrow,
// but a pool behind a one-cell spit is not an approach to the sea.
fn anchorage(t: &Terrain, beach: IVec2, out: IVec2) -> Option<i32> {
    let sea = |q| inside(q, t.side) && t.ocean[index(q, t.side)] != 0;
    if !(1..=4).all(|n| sea(beach + out * n)) {
        return None;
    }
    let mut protection = 0;
    for d in [-1, 1] {
        for reach in [8, 16, 24, 32] {
            let q = beach + out * (reach / 2) + out.perp() * d * reach;
            if inside(q, t.side) && t.h[index(q, t.side)] > 0. {
                protection += 1;
            }
        }
    }
    let rise = t.h[index(beach, t.side)];
    Some(protection * 7 - (rise * 3.) as i32)
}

// A town-wide average can conceal a cliff under a single row of houses.
// Check overlapping house-sized squares on the actual elevation field.
// Stop at the first impossible foundation before costing the rest.
pub(crate) fn footing(t: &Terrain, p: IVec2, size: IVec2) -> Option<i32> {
    let step = (size - 1).min(IVec2::splat(5));
    let end = size - 1 - step;
    let far = step.y as usize * t.side as usize;
    let left = step.x as usize;
    let samples = [left, index(step / 2, t.side), far, far + left];
    let mut worst = 0f32;
    let mut total = 0f32;
    let mut count = 0;
    for y in (0..end.y).step_by(4).chain([end.y]) {
        for x in (0..end.x).step_by(4).chain([end.x]) {
            let i = index(p + ivec2(x, y), t.side);
            let mut low = t.h[i];
            let mut high = low;
            for j in samples {
                let h = t.h[i + j];
                low = low.min(h);
                high = high.max(h);
            }
            let rise = high - low;
            if rise > 8.5 {
                return None;
            }
            worst = worst.max(rise);
            total += rise;
            count += 1;
        }
    }
    let typical = total / count as f32;
    (typical <= 4.6).then_some((typical * 12. + worst * 5.).round() as i32)
}

// These are preferences between competing sites, never new sources of
// water or resources. The units of relief are metres per metre of plan.
pub(super) fn cost(t: &Terrain, site: &Site) -> Option<f32> {
    let p = site.origin;
    let span = site.size - 1;
    let mut low = f32::MAX;
    let mut high = f32::MIN;
    let mut slope = 0.;
    let mut swamp = 0;
    let mut fresh = 0;
    let mut sea = 0;
    let mut soil = 0;
    let mut timber = 0;
    let mut clay = 0;
    let mut rock = 0;
    let village = site.kind == "village" && t.pass.streets();
    let distances: &[i32] = if village { &[0, 6, 16, 25] } else { &[0, 6] };
    for y in 0..=4 {
        for x in 0..=4 {
            let q = p + span * ivec2(x, y) / 4;
            let i = index(q, t.side);
            let h = t.h[i];
            low = low.min(h);
            high = high.max(h);
            slope += (h - t.h[i + 1]).abs() + (h - t.h[i + t.side as usize]).abs();
            swamp += i32::from(t.cells[i][0] == 13);
            if x != 0 && x != 4 && y != 0 && y != 4 {
                continue;
            }
            let outward = ivec2(x - 2, y - 2) / 2;
            for &dist in distances {
                let edge = q + outward * dist;
                if !inside(edge, t.side) {
                    continue;
                }
                let j = index(edge, t.side);
                if dist > 6 {
                    if t.h[j] <= 0. && t.ocean[j] == 0 || t.pool[j] <= 7 {
                        fresh = fresh.max(20 - dist / 3);
                    }
                    continue;
                }
                if t.h[j] <= 0. {
                    if t.ocean[j] == 0 {
                        fresh = fresh.max(14)
                    } else {
                        sea = sea.max(10)
                    }
                    continue;
                }
                fresh = fresh.max(19 - dist - i32::from(t.pool[j]));
                sea = sea.max(14 - dist - i32::from(t.coast[j]));
                if dist == 0 {
                    continue;
                }
                let damp = t.moisture[j];
                let firm = t.cells[j][0] == 0;
                soil += i32::from(firm && (-0.08..0.36).contains(&damp) && t.coast[j] > 4);
                timber += i32::from(firm && damp > 0.04 && t.pool[j] > 3 && t.coast[j] > 5);
                clay += i32::from(t.cells[j][0] == 13 || (t.pool[j] <= 6 && damp > 0.1));
                rock += i32::from((t.h[j] - h).abs() > 7. && damp < 0.05);
            }
        }
    }
    let relief = (high - low) / span.max_element() as f32;
    let grade = slope / 50.;
    if site.kind == "village" && (relief > 1.65 || grade > 1.95) {
        return None;
    }
    let mut appeal = match site.name {
        "mill_court" | "indigo_yard" | "wash_green" => fresh * 3 + soil,
        "harvest_croft" | "market_garden" | "orchard_row" | "fruit_press" | "farmstead"
        | "farm_compound" | "field_press" => fresh * 2 + soil * 2,
        "timber_post" | "timber_wharf" | "woodlot" | "cutters_camp" | "wheelwright" => {
            fresh + timber * 2
        }
        "potters_gate" | "potters_close" => fresh + clay * 3,
        "kiln_terraces" | "lime_kiln" => rock * 2 + clay + fresh,
        "lightkeepers_hut" | "storm_watch" | "signal_camp" | "tide_fort" => {
            sea * 2 + (low as i32 / 3).min(12)
        }
        _ => fresh + soil / 2,
    };
    if let Some(beach) = site.landing {
        let out = (beach - beach.clamp(p, p + span)).signum();
        if site.kind == "village" {
            appeal += anchorage(t, beach, out)?;
            if village {
                let length = (beach - beach.clamp(p, p + span)).abs().element_sum();
                let worst = (1..=length)
                    .map(|n| {
                        let q = beach - out * n;
                        (t.h[index(q, t.side)] - t.h[index(q + out, t.side)]).abs()
                    })
                    .fold(0f32, f32::max);
                appeal -= length / 2 + (worst * 8.) as i32;
            }
        }
    } else if site.kind == "village" {
        appeal += fresh / 2 - sea / 2;
    }
    let site_cost = if village {
        footing(t, p, site.size)?
    } else {
        0
    };
    Some((grade * 20. + relief * 18.).round() + (swamp * 2 - appeal + site_cost) as f32)
}
