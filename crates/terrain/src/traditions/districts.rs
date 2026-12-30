//! A real extension of a street. Movement, shadows and indoor light see
//! ordinary walls, floors and fittings, including across chunk boundaries.
use super::*;
use glam::{BVec2, bvec2};

mod additions;
mod markets;
mod neighbourhoods;
mod ruins;
pub(crate) use additions::{courts, extend};
pub(crate) use markets::market;
pub(crate) use neighbourhoods::neighbourhoods;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Use {
    Hall,
    Workshop,
    Remains,
    Home,
    Ward(&'static str),
}

type Blueprint = [String; 15];
static PLACES: LazyLock<HashMap<String, [Blueprint; 3]>> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../../data/districts.json")).expect("regional districts")
});

static WARDS: LazyLock<HashMap<String, Blueprint>> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../../data/wards.json")).expect("old quarters")
});

// A deep shop-house and a long plank hall need different lots. Their
// actual dimensions drive the land search and the setback from the road.
static HOUSES: LazyLock<HashMap<String, Vec<String>>> = LazyLock::new(|| {
    serde_json::from_str(include_str!("../../data/houses.json")).expect("regional houses")
});

impl Use {
    fn plot(self, id: u8) -> &'static [String] {
        let name = &STYLES[id as usize - 1].id;
        match self {
            Self::Ward(key) => &WARDS[key],
            Self::Home => &HOUSES[name],
            Self::Hall => &PLACES[name][0],
            Self::Workshop => &PLACES[name][1],
            Self::Remains => &PLACES[name][2],
        }
    }

    fn focal(self) -> Option<u8> {
        match self {
            Self::Hall => Some(201),
            Self::Workshop => Some(202),
            Self::Remains => Some(203),
            Self::Home | Self::Ward(_) => None,
        }
    }
}

fn half_extent(plot: &[String]) -> IVec2 {
    ivec2(plot[0].len() as i32 / 2, plot.len() as i32 / 2)
}

// Public plans share a plot with side yards. Its back may be built up.
// The exact ward or visiting workshop is chosen after siting.
const PUBLIC_HALF: IVec2 = ivec2(8, 7);
const PUBLIC_EDGES: BVec2 = bvec2(false, true);

fn wall_edges(plot: &[String]) -> BVec2 {
    let wall = ['#', '+', '%', 'D', 'J'];
    bvec2(
        plot.iter()
            .any(|row| row.starts_with(wall) || row.ends_with(wall)),
        plot[0].contains(wall) || plot[plot.len() - 1].contains(wall),
    )
}

pub(crate) fn industry(finish: u8) -> &'static str {
    &STYLES[finish as usize - 1].industry
}

pub(crate) fn furnish(t: &mut Terrain, sites: &[Site]) {
    let [local, adjacent] = t.island.traditions;
    let mut rng = Rng::region(t.island.seed.into(), IVec2::ZERO, "districts-v1");
    let mut hall = false;
    let mut workshop = false;
    let mut remains = false;
    for site in sites {
        if site.kind == "camp" {
            continue;
        }
        finish(t, site, local);
        let large = site.size.x * site.size.y >= 800;
        let waterfront = site.landing.is_some() && site.kind == "village";
        // A village has at most one civic centre and one working yard.
        // A derelict island gets neither. Small settlements get just one lot.
        let uses = if site.kind == "ruin" {
            [Use::Remains; 2]
        } else if waterfront || (!large && rng.unit() < 0.35) {
            [Use::Workshop, Use::Hall]
        } else {
            [Use::Hall, Use::Workshop]
        };
        for purpose in uses {
            let built = match purpose {
                Use::Hall => &mut hall,
                Use::Workshop => &mut workshop,
                Use::Remains => &mut remains,
                Use::Home | Use::Ward(_) => unreachable!(),
            };
            if *built {
                continue;
            }
            let Some(lot) = streets::frontage(t, site, PUBLIC_HALF, PUBLIC_EDGES) else {
                break;
            };
            let id = if purpose == Use::Workshop && waterfront && adjacent != 0 && rng.unit() < 0.55
            {
                adjacent
            } else {
                local
            };
            let center = lot.center;
            stamp(&mut t.cells, t.side, lot, id, purpose, rng.unit() < 0.5);
            if purpose == Use::Remains && t.pass.streets() {
                ruins::weather(t, center, id);
            }
            *built = true;
            if !large {
                break;
            }
        }
    }
    // Preserve an earlier occupation on at most one side street. A
    // single small hamlet doesn't get a whole derelict neighbourhood.
    let villages = || sites.iter().filter(|s| s.kind == "village");
    for site in villages().rev() {
        if sites.len() == 1 && site.size.x * site.size.y < 1000 {
            break;
        }
        let mirror = rng.unit() < 0.5;
        if rng.unit() < 0.72
            && let Some(lot) = streets::frontage(t, site, PUBLIC_HALF, PUBLIC_EDGES)
        {
            let center = lot.center;
            let ward = old_quarter(t, site, center, &mut rng);
            stamp(&mut t.cells, t.side, lot, local, ward, mirror);
            if t.pass.streets()
                && matches!(
                    ward,
                    Use::Ward("lost_inn" | "burnt_forge" | "overgrown_rows" | "closed_court")
                )
            {
                ruins::weather(t, center, local);
            }
            break;
        }
    }

    // Keep domestic building local even at ports with a visiting craft.
    // Try the oldest street first, and never clear a larger lot to force
    // the house onto a crowded shore.
    for site in villages() {
        if sites.len() == 1 && site.size.x * site.size.y < 800 && rng.unit() < 0.38 {
            break;
        }
        let plan = Use::Home.plot(local);
        if let Some(lot) = streets::frontage(t, site, half_extent(plan), wall_edges(plan)) {
            stamp(
                &mut t.cells,
                t.side,
                lot,
                local,
                Use::Home,
                rng.unit() < 0.5,
            );
            break;
        }
    }
}

fn old_quarter(t: &Terrain, site: &Site, p: IVec2, rng: &mut Rng) -> Use {
    // A reused building keeps something of its earlier trade. Read the
    // setting of the old lot itself, even if the newer main street moved.
    let on_bank = square(1).any(|d| {
        let i = index(p + d * ivec2(8, 7), t.side);
        t.coast[i] <= 12 || t.pool[i] <= 8
    });
    let reuse = match site.name {
        _ if on_bank => "netloft",
        "kiln_terraces" | "potters_gate" | "potters_close" | "lime_kiln" => "kiln_pantry",
        "indigo_yard" | "harvest_croft" | "market_garden" | "farmstead" | "winter_fold"
        | "orchard_row" | "mill_court" | "fruit_press" | "farm_compound" => "granary_weavers",
        _ => "inn_repair",
    };
    let choices = match rng.int(0, 9) {
        0..=3 => [
            "relaid_court",
            "new_kitchen",
            "reopened_gate",
            "new_workroom",
        ],
        4..=6 => return Use::Ward(reuse),
        _ => ["lost_inn", "burnt_forge", "overgrown_rows", "closed_court"],
    };
    Use::Ward(choices[rng.int(0, 3) as usize])
}

fn stamp(cells: &mut [Cell], side: i32, lot: Frontage, id: u8, purpose: Use, mirror: bool) {
    let plan = purpose.plot(id);
    let half = half_extent(plan);
    let sign = ivec2(if mirror { -1 } else { 1 }, lot.facing.y);
    let surface = lot.paving;
    streets::pave(cells, side, &lot.lane, surface, COMMON + id);
    for (y, row) in plan.iter().enumerate() {
        for (x, glyph) in row.bytes().enumerate() {
            if glyph == b' ' {
                continue;
            }
            let p = lot.center + (ivec2(x as i32, y as i32) - half) * sign;
            let c = &mut cells[index(p, side)];
            let paving = if y + 1 == plan.len() {
                surface
            } else if glyph == b',' {
                2
            } else {
                3
            };
            lay(c, glyph, id, purpose, sign, paving);
        }
    }
}

// Order the halves of a matching piece along the row before turning
// the row. In a side street that same left-to-right pair runs downwards.
fn lay_turned(c: &mut Cell, glyph: u8, id: u8, hand: i32, side: bool, paving: u8) {
    c[8] = 0;
    lay(c, glyph, id, Use::Home, ivec2(hand, 1), paving);
    if side {
        match c[8] {
            128..=151 => c[8] += 24,
            196 => c[8] = 197,
            _ => {}
        }
    }
}

fn lay(c: &mut Cell, glyph: u8, id: u8, purpose: Use, sign: IVec2, paving: u8) {
    if let Some(prop) = outdoor(glyph) {
        // Freestanding objects such as the market scales have no building
        // finish, including when replacing cargo in an existing yard.
        if prop >= 208 {
            c[7] = 0;
        }
        c[8] = prop;
        return;
    }
    c[7] = COMMON + id;
    match glyph {
        b'#' | b'%' | b'+' => {
            c[4] = 9;
            if glyph != b'%' {
                c[6] = 19;
            }
            if glyph == b'+' {
                c[8] = 207;
            }
        }
        // Lost slabs retain their finish so their neighbours
        // pick up exactly the broken edge used after demolition.
        b'^' => c[8] = 1,
        b'*' => c[8] = 49, // ivy on a surviving post
        b';' => c[2] = 6,
        b'?' => c[2] = 7,
        b'-' | b'|' => c[3] = 8,
        b'.' | b',' => c[1] = paving,
        _ => {
            c[2] = 5;
            if purpose != Use::Remains && !matches!(glyph, b'=' | b':' | b'O' | b'!') {
                c[6] = 19;
            }
            c[8] = fitting(glyph, sign, purpose);
        }
    }
}

// Two-cell pieces have consecutive indices. Reverse their order along
// with the room without flipping the painted light on individual objects.
fn fitting(glyph: u8, sign: IVec2, purpose: Use) -> u8 {
    let mirror = sign.x < 0;
    let pair = |first: u8, right: bool| first + u8::from(right ^ mirror);
    match glyph {
        b'_' | b'=' => 0,
        b'<' | b'>' => pair(128, glyph == b'>'),
        b'{' | b'}' => pair(136, glyph == b'}'),
        b'1'..=b'4' => 138 + ((glyph - b'1') ^ u8::from(mirror)),
        b'5'..=b'8' => 144 + ((glyph - b'5') ^ u8::from(mirror)),
        b'9' | b'0' => 156 + u8::from((glyph == b'0') ^ (sign.y < 0)),
        b'(' | b')' => pair(142, glyph == b')'),
        b'[' | b']' => pair(150, glyph == b']'),
        b'S' => 176,
        b'o' => 177,
        b'C' => 178,
        b'L' => 179,
        b'W' => 180,
        b'B' => 181,
        b'H' => 182,
        b'Q' => 184,
        b'K' => 185,
        b'I' => 186,
        b'A' => 188,
        b'F' => 189,
        b'G' => 191,
        b'O' => 195,
        b'D' => 196,
        b'J' => 197,
        b'E' | b'!' => 200,
        b'@' => purpose.focal().expect("missing civic centrepiece"),
        b':' => 204,
        b'X' => 205,
        b'Z' => 206,
        _ => unreachable!("unregistered district cell {}", glyph as char),
    }
}

fn outdoor(glyph: u8) -> Option<u8> {
    Some(match glyph {
        b'~' => 1,
        b'j' => 3,
        b'c' => 4,
        b'h' => 5,
        b't' => 6,
        b'v' => 9,
        b'b' => 10,
        b'u' => 18,
        b'k' => 19,
        b'd' => 21,
        b'T' => 27,
        b'a' => 28,
        b'M' => 40, // cabbage bed
        b'r' => 43,
        b'f' => 47,
        b'z' => 49,
        b'e' => 80,
        b'n' => 83,
        b'q' => 84,
        b'l' => 90,
        b'm' => 92,
        b'N' => 13,
        b'R' => 88,
        b'U' => 87,
        b'w' => 77,
        b'V' => 96,
        b'p' => 104,
        b'x' => 105,
        b'i' => 111,
        b'g' => 112,
        b'Y' => 115,
        b'y' => 119,
        b'P' => 120,
        b'$' => 59,  // freight
        b'/' => 93,  // sawn timber
        b'&' => 242, // awning
        b's' => 234,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        content::RULES,
        sites::tests::{check_wall_joins, reachable, walkable},
        world::EMPTY,
    };
    use std::collections::HashSet;

    #[test]
    fn every_public_building_has_a_street_and_a_reachable_interior() {
        let mut halls = HashSet::new();
        let mut layouts = HashSet::new();
        let streets: HashMap<String, serde_json::Value> =
            serde_json::from_str(include_str!("../../data/sites.json")).unwrap();
        assert_eq!(PLACES.len(), STYLES.len());
        for (row, style) in STYLES.iter().enumerate() {
            assert_eq!(streets[&style.industry]["kind"], "village");
            let id = (row + 1) as u8;
            for purpose in [Use::Hall, Use::Workshop, Use::Remains] {
                let plot = purpose.plot(id);
                assert!(plot.iter().all(|r| r.is_ascii() && r.len() == 17));
                assert!(layouts.insert(plot));
                if purpose == Use::Hall {
                    let walls = plot
                        .iter()
                        .flat_map(|r| {
                            r.bytes()
                                .map(|b| matches!(b, b'#' | b'%' | b'+' | b'D' | b'J'))
                        })
                        .collect::<Vec<_>>();
                    assert!(halls.insert(walls), "repeated hall in {}", style.id);
                }
                check_lot(&style.id, id, purpose);
            }
        }
    }

    #[test]
    fn every_house_has_its_own_structure_and_a_reachable_street() {
        let mut silhouettes = HashMap::new();
        assert_eq!(HOUSES.len(), STYLES.len());
        for (row, style) in STYLES.iter().enumerate() {
            let id = (row + 1) as u8;
            let plot = Use::Home.plot(id);
            assert!(plot.iter().any(|line| line.contains(['<', '9'])));
            assert!(plot.iter().any(|line| line.contains('+')));
            let walls: Vec<_> = plot
                .iter()
                .enumerate()
                .flat_map(|(y, line)| {
                    line.bytes().enumerate().filter_map(move |(x, glyph)| {
                        matches!(glyph, b'#' | b'%' | b'+' | b'D' | b'J')
                            .then_some((x as i32, y as i32))
                    })
                })
                .collect();
            // A stepped corner should still read as a single course of wall.
            for &(x, y) in &walls {
                assert!(
                    ![(x + 1, y), (x, y + 1), (x + 1, y + 1)]
                        .iter()
                        .all(|p| walls.contains(p)),
                    "double wall at {} ({x}, {y})",
                    style.id
                );
            }
            // Translation, reflection, different windows and furniture
            // alone don't count as a different residential footprint.
            for sx in [-1, 1] {
                for sy in [-1, 1] {
                    let mut shape: Vec<_> = walls.iter().map(|(x, y)| (x * sx, y * sy)).collect();
                    shape.sort_unstable();
                    let (ox, oy) = shape[0];
                    for (x, y) in &mut shape {
                        *x -= ox;
                        *y -= oy;
                    }
                    if let Some(other) = silhouettes.insert(shape, id) {
                        assert_eq!(other, id, "duplicated footprint at {}", style.id);
                    }
                }
            }
            check_lot(&style.id, id, Use::Home);
        }
    }

    #[test]
    fn later_buildings_have_complete_joins_and_reachable_floors() {
        assert_eq!(WARDS.len(), 12);
        for name in WARDS.keys() {
            check_lot(name, 1, Use::Ward(name));
        }
    }

    #[test]
    fn market_gates_and_shops_share_a_reachable_street() {
        let center = IVec2::splat(16);
        for (i, style) in STYLES.iter().enumerate() {
            let id = (i + 1) as u8;
            for seed in 0..3 {
                for hand in [-1, 1] {
                    for out in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
                        let mut cells = vec![EMPTY; (SIDE * SIDE) as usize];
                        let gates = markets::stamp(&mut cells, SIDE, center, hand, out, id, seed);
                        for gate in gates {
                            assert!(matches!(cells[index(gate, SIDE)][1], 2 | 3));
                        }
                        assert!(check_access(&cells, gates[2], &style.id, id, Use::Home));
                    }
                }
            }
        }
    }

    const SIDE: i32 = 32;

    fn check_lot(name: &str, id: u8, purpose: Use) {
        let center = IVec2::splat(16);
        let plot = purpose.plot(id);
        let half = half_extent(plot);
        assert!(
            plot.iter()
                .all(|r| r.is_ascii() && r.len() == 2 * half.x as usize + 1)
        );
        assert_eq!(plot.len(), 2 * half.y as usize + 1);
        if purpose != Use::Home {
            assert_eq!(
                wall_edges(plot) & !PUBLIC_EDGES,
                BVec2::FALSE,
                "{name} needs side space"
            );
        }
        for dir in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
            for mirror in [false, true] {
                let facing = if dir.y != 0 { -dir.y } else { dir.x };
                let gate = center + ivec2(0, facing * half.y);
                let entry = gate - dir * if dir.x != 0 { half.x + 2 } else { 3 };
                let mut cells = vec![EMPTY; (SIDE * SIDE) as usize];
                let mut lane = Vec::new();
                let mut at = entry;
                while at != gate {
                    lane.push(at);
                    at += dir;
                }
                stamp(
                    &mut cells,
                    SIDE,
                    Frontage {
                        lane,
                        center,
                        facing: IVec2::Y * facing,
                        paving: 2,
                    },
                    id,
                    purpose,
                    mirror,
                );
                let windows = check_access(&cells, entry, name, id, purpose);
                assert_eq!(windows, plot.iter().any(|row| row.contains('+')));
                if purpose == Use::Remains {
                    assert!(cells.iter().any(|c| matches!(c[2], 6 | 7)));
                }
            }
        }
    }

    pub(super) fn check_access(
        cells: &[Cell],
        entry: IVec2,
        name: &str,
        id: u8,
        purpose: Use,
    ) -> bool {
        check_wall_joins(cells, SIDE, name);
        let at = |p: IVec2| cells[index(p, SIDE)];
        let reached = reachable(cells, SIDE, entry);
        let directions = [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y];
        let mut focal = 0;
        let mut flanks = [0; 2];
        let mut windows = 0;
        for (i, c) in cells.iter().enumerate() {
            if *c == EMPTY {
                continue;
            }
            let p = xy(i, SIDE);
            for (layer, &tile) in c[..7].iter().enumerate() {
                if tile != 255 {
                    assert_eq!(RULES[tile as usize].0 as usize, layer);
                }
            }
            if c[4] == 9 || c[2] != 255 || c[1] != 255 {
                assert_eq!(c[7], COMMON + id);
            }
            if purpose == Use::Remains {
                assert_eq!(c[6], 255);
            }
            if walkable(*c) {
                assert!(reached.contains(&p), "trapped floor in {} at {p}", name);
            }
            match c[8] {
                208.. => assert_eq!(c[7], 0, "outdoor fixture at {p}"),
                207 => {
                    windows += 1;
                    assert_eq!(c[4], 9);
                    assert_eq!(c[6], 19);
                    let valid = directions
                        .iter()
                        .filter(|&&d| {
                            at(p - d.perp())[4] == 9
                                && at(p + d.perp())[4] == 9
                                && at(p + d)[4] != 9
                                && at(p + d)[6] == 255
                                && at(p - d)[2] == 5
                                && at(p - d)[6] == 19
                                && !matches!(at(p - d)[8], 196 | 197)
                        })
                        .count();
                    assert_eq!(valid, 1, "unsupported window in {} at {p}", name);
                }
                196 | 197 => {
                    let d = if c[8] == 196 { IVec2::X } else { IVec2::Y };
                    assert_eq!(at(p + d)[4], 9);
                    assert_eq!(at(p - d)[4], 9);
                    assert!(
                        reached.contains(&(p + d.perp())) && reached.contains(&(p - d.perp())),
                        "blocked door in {} at {p}",
                        name
                    );
                }
                128..=175 => {
                    let step = if c[8] < 152 { IVec2::X } else { IVec2::Y };
                    let other = if c[8] % 2 == 0 { p + step } else { p - step };
                    assert_eq!(at(other)[8], c[8] ^ 1);
                }
                201..=203 => {
                    assert_eq!(Some(c[8]), purpose.focal());
                    assert!(directions.iter().any(|&d| reached.contains(&(p + d))));
                    focal += 1;
                }
                205 | 206 => {
                    flanks[(c[8] - 205) as usize] += 1;
                    assert!(directions.iter().any(|&d| reached.contains(&(p + d))));
                }
                _ => {}
            }
        }
        assert_eq!(focal, usize::from(purpose.focal().is_some()));
        assert_eq!(flanks, [usize::from(purpose == Use::Hall); 2]);
        windows > 0
    }
}
