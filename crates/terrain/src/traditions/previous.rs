use super::*;

// Only a world with occupied generation 57 islands needs this lookup.
// Reproduce the precise assignment that determined those rooms' blueprints.
pub(crate) fn saved_routes(
    seed: i64,
    layout: &crate::archipelago::Layout,
) -> HashMap<IVec2, [u8; 2]> {
    let mut result = HashMap::new();
    let mut rng = Rng::region(seed, IVec2::ZERO, "sea-routes-v1");
    let mut styles: Vec<_> = STYLES.iter().enumerate().collect();
    let mut ports: Vec<_> = layout
        .fields()
        .map(|&p| (p, Climate::at(p.center, seed)))
        .collect();
    // Never draw random numbers in hash-map iteration order.
    ports.sort_unstable_by_key(|(p, _)| (p.key.y, p.key.x));
    for n in (1..styles.len()).rev() {
        styles.swap(n, rng.int(0, n as i32) as usize);
    }
    let mut homes = vec![];
    for (i, style) in styles {
        let Some((slot, _)) = ports.iter().enumerate().min_by_key(|(_, (p, climate))| {
            let small = (6000 - p.reach).max(0) / 180;
            2 * style.climate.cost(p, climate) + small + rng.int(0, 16)
        }) else {
            break;
        };
        let (port, _) = ports.swap_remove(slot);
        homes.push((port, (i + 1) as u8));
    }
    for plan in layout.fields() {
        let mut ids = [0; 2];
        let climate = Climate::at(plan.center, seed);
        let mut cost = [i64::MAX; 2];
        for &(p, id) in &homes {
            let mut d = distance_squared(p.center, plan.center);
            if p.province == plan.province {
                d /= 5;
            }
            // Travel along the same chain favours exchange, but a thatched
            // equatorial building still has a poor fit on a frozen shore.
            if d > 0 {
                let fit = STYLES[id as usize - 1].climate.cost(plan, &climate);
                d += (1_200 * i64::from((fit - 20).max(0)).pow(2)).pow(2);
            }
            if d < cost[0] {
                cost[1] = cost[0];
                ids[1] = ids[0];
                cost[0] = d;
                ids[0] = id;
            } else if d < cost[1] {
                cost[1] = d;
                ids[1] = id;
            }
        }
        result.insert(plan.key, ids);
    }
    result
}

impl Setting {
    fn cost(self, p: &Parameters, climate: &Climate) -> i32 {
        let (latitude, local) = match self {
            Self::Tropic => (10, 1.0 - climate.wet),
            Self::River => (25, 1.0 - climate.wet),
            Self::Sun => (25, climate.wet),
            Self::Mild => (43, 0.4),
            Self::High => (43, 1.0 - p.scale),
            Self::Cold => (61, 0.4),
        };
        let lat = p.center.y.abs() * 90 / HALF_HEIGHT;
        (lat - latitude).abs() + (local * 18.) as i32
    }
}

// Exact generation 57 construction for occupied islands only.
pub(crate) fn prior_furnish(t: &mut Terrain, sites: &[Site]) {
    let [local, merchant] = t.island.traditions;
    if local == 0 || sites.is_empty() {
        return;
    }
    let mut rng = Rng::region(t.island.seed.into(), IVec2::ZERO, "street-fronts-v1");
    let mut built = false;
    for site in sites {
        if site.kind == "camp" {
            continue;
        }
        let id = if merchant > 0 && built && rng.unit() < 0.45 {
            merchant
        } else {
            local
        };
        finish(t, site, id);
        if site.kind == "village"
            && !built
            && let Some(lot) = street_end(t, site)
        {
            // Keep one finish across the entire room.
            let workshop = if merchant > 0 && sites.len() > 1 && rng.unit() < 0.35 {
                merchant
            } else {
                id
            };
            courtyard(&mut t.cells, t.side, lot, workshop, rng.unit() < 0.5);
            built = true;
        }
    }
}

// Frozen footprint of the old port generation. Used only to re-create
// the base layer underneath existing player edits.
pub(super) fn courtyard(cells: &mut [Cell], side: i32, lot: Frontage, local: u8, mirror: bool) {
    let style = &STYLES[local as usize - 1];
    let center = lot.center;
    let sign = ivec2(if mirror { -1 } else { 1 }, lot.facing.y);
    let surface = lot.paving;
    streets::pave(cells, side, &lot.lane, surface, COMMON + local);
    let inner = match style.plan {
        Plan::Arcade | Plan::Garden | Plan::Plaza | Plan::Terrace => 3,
        _ => 2,
    };
    for (j, row) in frontage(style.plan).iter().enumerate() {
        for (i, part) in row.iter().enumerate() {
            let d = ivec2(i as i32 - 6, j as i32 - 5) * sign;
            if *part == b' ' && d.length_squared() > 30 {
                continue;
            }
            let c = &mut cells[index(center + d, side)];
            c[7] = COMMON + local;
            match part {
                b'#' => {
                    c[4] = 9;
                    c[6] = 19;
                }
                b'-' | b'|' => c[3] = 8,
                b'.' => c[1] = if j > 8 { surface } else { inner },
                b'=' => c[2] = 5,
                b'_' | b'D' | b'J' | b'W' | b'S' | b'L' | b'C' | b'B' | b'o' | b'<' | b'>'
                | b'[' | b']' => {
                    c[2] = 5;
                    c[6] = 19;
                    c[8] = match part {
                        b'D' => 196,
                        b'J' => 197,
                        b'W' => 180, // local work table
                        b'S' => 176, // stove
                        b'L' => 179, // lamp
                        b'C' => 178, // chest
                        b'B' => 181, // crocks
                        b'o' => 177, // stool
                        b'<' | b'>' => 128 + u8::from((*part == b'>') ^ mirror),
                        b'[' | b']' => 150 + u8::from((*part == b']') ^ mirror),
                        _ => 0,
                    }
                }
                _ => {
                    c[7] = 0;
                    c[8] = match part {
                        b' ' => 1,   // yard
                        b'b' => 10,  // basket
                        b'c' => 4,   // crate
                        b'd' => 21,  // bench
                        b'e' => 80,  // trestle
                        b'f' => 47,  // laundry
                        b'j' => 3,   // jugs
                        b'l' => 90,  // lantern
                        b'm' => 92,  // marigolds
                        b'q' => 84,  // herb pot
                        b'r' => 43,  // radishes
                        b's' => 234, // scales
                        b't' => 6,   // woodpile
                        b'u' => 37,  // stool
                        _ => unreachable!("unknown courtyard cell"),
                    };
                }
            }
        }
    }
}

// Try a short extension of a real road, favouring a flat, dry shoulder.
// The entire footprint must fit. Never stamp a partial building or alter a
// stream to squeeze one more district onto a crowded island.
fn street_end(t: &Terrain, site: &Site) -> Option<Frontage> {
    let radius = 6;
    let mut result = None;
    let mut best = f32::INFINITY;
    let edge = radius - 1;
    for (entry, direction) in site.approaches() {
        for steps in [radius + 1, radius + 3, radius + 6] {
            let shoulder = if direction.x == 0 { 0 } else { -edge };
            let center = entry + direction * steps + ivec2(0, shoulder);
            if !inside(center - IVec2::splat(radius), t.side - 2 * radius)
                || (center - t.center).length_squared() <= (t.clear + 2 * radius - 1).pow(2)
            {
                continue;
            }
            let free = |p: IVec2| {
                let i = index(p, t.side);
                let c = t.cells[i];
                t.h[i] > 0. && c[1..] == crate::world::EMPTY[1..]
            };
            if !(0..steps).all(|k| {
                let p = entry + direction * k;
                (p - t.center).length_squared() > t.clear.pow(2) && free(p)
            }) || !square(radius).all(|d| free(center + d))
            {
                continue;
            }
            let high = t.h[index(center, t.side)];
            let cost = [
                ivec2(-edge, -edge),
                ivec2(edge, -edge),
                ivec2(-edge, edge),
                ivec2(edge, edge),
            ]
            .iter()
            .map(|&d| (t.h[index(center + d, t.side)] - high).abs())
            .sum::<f32>()
                + steps as f32 * 0.25;
            if cost < best {
                best = cost;
                result = Some((center, entry, direction));
            }
        }
    }
    let (center, entry, toward) = result?;
    let facing = if toward.y > 0 { -1 } else { 1 };
    let length = (center + ivec2(0, edge * facing) - entry).dot(toward);
    let paving = if t.cells[index(entry - toward, t.side)][1] == 3 {
        3
    } else {
        2
    };
    Some(Frontage {
        center,
        facing: IVec2::Y * facing,
        paving,
        lane: (0..length).map(|k| entry + toward * k).collect(),
    })
}
