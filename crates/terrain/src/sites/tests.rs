use super::*;
use crate::{
    decoration::{Climate, Paint},
    landscape::Landscape,
    world::{Cell, EMPTY, World},
};
use std::{borrow::Cow, collections::HashSet};

const SIDE: i32 = 128;
const N: usize = (SIDE * SIDE) as usize;

pub(crate) fn plain<'a>() -> Terrain<'a> {
    static ISLAND: Island = Island {
        home: ivec2(23, 23),
        traditions: [1, 0],
        origin: IVec2::ZERO,
        side: SIDE,
        chunks: vec![],
        samples: 64,
        code: 1,
        domain: 1,
        seed: 18,
    };
    let mut land = EMPTY;
    land[0] = 0;
    Terrain {
        pass: crate::decoration::Pass::Current,
        island: Cow::Borrowed(&ISLAND),
        seed: 12345,
        side: SIDE,
        climate: Climate::at(ivec2(0, 50000), 12345),
        clear: 12,
        center: ISLAND.home,
        history: None,
        h: Cow::Owned(vec![4.; N]),
        ocean: &[0; N],
        coast: vec![255; N],
        pool: vec![255; N],
        moisture: vec![0.; N],
        dry: (0..N).collect(),
        cells: vec![land; N],
    }
}

// A two-by-two block makes each wall read as a separate corner post.
pub(crate) fn check_wall_joins(cells: &[Cell], side: i32, name: &str) {
    let stride = side as usize;
    for (i, cell) in cells.iter().enumerate() {
        if cell[4] != 9 || (i + 1) % stride == 0 || i + stride >= cells.len() {
            continue;
        }
        assert!(
            [1, stride, stride + 1]
                .iter()
                .any(|&j| cells[i + j][4] != 9),
            "doubled partition in {name} at {}",
            xy(i, side)
        );
    }
}

// Only follow built routes. Cutting across a meadow would hide a broken
// street. Rugs, thresholds and openable doors count as part of the floor.
pub(crate) fn walkable(c: Cell) -> bool {
    c[1] != 255 || c[2] != 255 && matches!(c[8], 0 | 150 | 151 | 174 | 175 | 196 | 197 | 204)
}

pub(crate) fn reachable(cells: &[Cell], side: i32, entry: IVec2) -> HashSet<IVec2> {
    let start = index(entry, side);
    assert!(walkable(cells[start]));
    let mut reached = HashSet::from([entry]);
    let mut queue = vec![start];
    while let Some(i) = queue.pop() {
        for j in neighbors(i, side) {
            if walkable(cells[j]) && reached.insert(xy(j, side)) {
                queue.push(j);
            }
        }
    }
    reached
}

#[test]
fn streets_reach_every_door_after_the_market_and_older_quarter_are_built() {
    // The first two had a walkable market that never met the main road.
    // The third takes the street all the way out over the water.
    let world = World::new(12345);
    // Check the replacement houses and working courts on the same
    // routes as the travelling camera, including the inland villages.
    for (key, slot, main_site) in [
        (ivec2(16, -3), 39, "sail_loft"),
        (ivec2(-31, 10), 17, "sail_loft"),
        (IVec2::ZERO, 8, "sail_loft"),
        (ivec2(30, -6), 2, "sail_loft"),
        (ivec2(-56, -8), 30, "village_green"),
        (ivec2(-50, -8), 27, "caravan_court"),
        (ivec2(-9, 3), 14, "caravan_court"),
        (ivec2(50, -1), 15, "indigo_yard"),
    ] {
        let region = world.region(key).unwrap();
        let island = region
            .islands
            .iter()
            .filter(|a| a.domain > 0)
            .nth(slot)
            .unwrap();
        let land = Landscape::new(&region, island, 1., 1., 12);
        let paint = Paint::new(12345, island, &land.heights, &land.ocean);
        let main = &paint.sites[0];
        assert_eq!(main.name, main_site);
        let (outside, direction) = main.approaches().next().unwrap();
        let streets = reachable(&paint.cells, island.side, outside - direction);
        let mut doors = 0;
        for (i, c) in paint.cells.iter().enumerate() {
            let p = xy(i, island.side);
            if c[1] == 14 {
                assert!(streets.contains(&p), "detached pier at {key}/{slot} {p}");
            }
            let across = match c[8] {
                196 => IVec2::Y,
                197 => IVec2::X,
                _ => continue,
            };
            doors += 1;
            for step in [-across, IVec2::ZERO, across] {
                assert!(
                    streets.contains(&(p + step)),
                    "blocked door at {key}/{slot} {p}"
                );
            }
        }
        assert!(doors > 1);
    }
}

#[test]
fn rooms_share_partitions_but_saved_floor_plans_stay_intact() {
    use sha2::{Digest, Sha256};
    let mut original = Sha256::new();
    let mut t = plain();
    let empty = t.cells[0];
    for (name, plan) in PLANS.iter() {
        for (turns, layout) in plan.variants.iter().enumerate() {
            let site = Site {
                name,
                kind: &plan.kind,
                origin: IVec2::ZERO,
                size: IVec2::from_array(layout.size),
                turns: turns as i32,
                landing: None,
            };
            t.cells.fill(empty);
            stamp(&mut t, &site, true);
            check_wall_joins(&t.cells, SIDE, name);
            t.cells.fill(empty);
            stamp(&mut t, &site, false);
            for row in t
                .cells
                .chunks_exact(SIDE as usize)
                .take(site.size.y as usize)
            {
                original.update(row[..site.size.x as usize].as_flattened());
            }
        }
    }
    // Row-major cell bytes of the 252 site variants shipped in versions 56 and 57.
    assert_eq!(
        format!("{:x}", original.finalize()),
        "875b6f04c8c84af5e1518c01b24a551a664751b792f01f2e50e2f724ba722566"
    );
}

#[test]
fn alleys_bend_around_water_walls_and_the_protected_start() {
    let mut t = plain();
    let a = ivec2(3, 23);
    let b = ivec2(54, 23);
    for y in 0..36 {
        let i = index(ivec2(39, y), SIDE);
        t.h.to_mut()[i] = -1.;
        t.cells[i] = EMPTY;
    }
    t.cells[index(ivec2(41, 36), SIDE)][4] = 9;
    t.cells[index(ivec2(40, 36), SIDE)][8] = 88;
    let old = ivec2(39, 36);
    t.cells[index(old, SIDE)][1] = 3;
    let lane = streets::path(&t, a, b, None).unwrap();
    assert_eq!(lane.first(), Some(&a));
    assert_eq!(lane.last(), Some(&b));
    assert!(lane.windows(2).all(|w| (w[1] - w[0]).length_squared() == 1));
    assert!(lane.iter().all(|&p| {
        let c = t.cells[index(p, SIDE)];
        (p - t.center).length_squared() > t.clear.pow(2) && c[0] != 1 && c[4] == 255 && c[8] == 0
    }));
    streets::pave(&mut t.cells, SIDE, &lane, 2, 0);
    assert_eq!(t.cells[index(old, SIDE)][1], 3);
    for y in 36..SIDE {
        t.cells[index(ivec2(39, y), SIDE)][3] = 8;
    }
    assert!(streets::path(&t, a, b, None).is_none());
}

#[test]
fn a_courtyard_can_face_either_shoulder_and_keep_its_gate_open() {
    for side in [-1, 1] {
        let mut t = plain();
        let site = Site {
            name: "bakehouse",
            kind: "village",
            turns: 0,
            origin: ivec2(29, 52),
            size: ivec2(21, 18),
            landing: None,
        };
        stamp(&mut t, &site, true);
        let (exit, d) = site.approaches().next().unwrap();
        assert_eq!(d, IVec2::X);
        // Only one bank has space to build. Keep the access road dry.
        for y in 0..SIDE {
            if (y - exit.y) * side <= 0 {
                continue;
            }
            for x in exit.x..SIDE {
                let i = index(ivec2(x, y), SIDE);
                t.h.to_mut()[i] = -1.;
                t.cells[i] = EMPTY;
            }
        }
        let half = ivec2(8, 7);
        let plot = streets::frontage(&t, &site, half, glam::BVec2::TRUE).unwrap();
        let gate = plot.center + plot.facing * 7;
        assert_eq!(plot.facing, IVec2::Y * side);
        assert_eq!(plot.lane.first(), Some(&exit));
        assert_eq!(plot.lane.last(), Some(&gate));
        assert!(plot.lane.iter().all(|&p| {
            let r = (p - plot.center).abs();
            (r.x > 8 || r.y >= 7) && t.h[index(p, SIDE)] > 0.
        }));

        // An adjoining window must stay open, on both banks. A plan with
        // its own setback still fits at the original address.
        for direction in [IVec2::X, -IVec2::Y * side] {
            let neighbour = plot.center + direction * (half + IVec2::ONE);
            let i = index(neighbour, SIDE);
            let old = t.cells[i];
            t.cells[i][4] = 9;
            t.cells[i][8] = 207;
            let inset = streets::frontage(&t, &site, half, glam::BVec2::FALSE).unwrap();
            assert_eq!(inset.center, plot.center);
            let shifted = streets::frontage(&t, &site, half, glam::BVec2::TRUE).unwrap();
            let delta = (shifted.center - neighbour).abs();
            assert!(delta.cmpgt(half + IVec2::ONE).any() || delta == half + IVec2::ONE);
            t.cells[i] = old;
        }
    }
}

#[test]
fn dry_island_can_add_a_neighbour_without_a_freshwater_bank() {
    let mut t = plain();
    let first = exhibit(&mut t, "well_close");
    let sites = [first];
    let banks = Banks::default();
    let mut rng = Rng::new(918);
    let next = fit(
        &t,
        "bakehouse",
        &PLANS["bakehouse"],
        &sites,
        &mut rng,
        &banks,
        true,
    )
    .expect("suitable ground around the well");
    assert!(streets::join(&t, &next, &sites).is_some());
}

#[test]
fn suitable_sites_distinguish_river_banks_sheltered_bays_and_headlands() {
    let mut t = plain();
    let mut site = Site {
        name: "mill_court",
        kind: "village",
        origin: ivec2(54, 64),
        size: ivec2(21, 21),
        turns: 0,
        landing: None,
    };
    let dry = conditions::cost(&t, &site).unwrap();
    // A sharp rise between the old quarter-point samples used to
    // disappear from the average slope. Keep occupied islands unchanged.
    let ledge = index(site.origin + ivec2(8, 8), SIDE);
    t.h.to_mut()[ledge] = 22.;
    assert!(conditions::cost(&t, &site).is_none());
    t.pass = crate::decoration::Pass::Regional;
    assert_eq!(conditions::cost(&t, &site), Some(dry));
    t.pass = crate::decoration::Pass::Current;
    t.h.to_mut()[ledge] = 4.;
    for y in 60..90 {
        t.pool[index(ivec2(54, y), SIDE)] = 4;
    }
    let fresh = conditions::cost(&t, &site).unwrap();
    assert!(fresh < dry);
    for y in site.origin.y..site.end().y {
        for x in site.origin.x..site.end().x {
            t.h.to_mut()[index(ivec2(x, y), SIDE)] = (x - site.origin.x + 1) as f32 * 3.;
        }
    }
    assert!(conditions::cost(&t, &site).is_none());

    site.name = "sail_loft";
    site.landing = Some(ivec2(64, 90));
    t.h.to_mut().fill(4.);
    let mut sea = vec![0; N];
    assert!(conditions::cost(&t, &site).is_none());
    // Same shore and access, first in open water and then between two spits.
    let mut t = plain();
    for y in 91..SIDE {
        for x in 0..SIDE {
            let i = index(ivec2(x, y), SIDE);
            t.h.to_mut()[i] = -1.;
            sea[i] = 1;
        }
    }
    t.ocean = &sea;
    let lip = ivec2(64, 90);
    t.coast[index(lip, SIDE)] = 0;
    let banks = Banks::survey(&t, true);
    assert_eq!(banks.landings, [(lip, 0, 36)]);
    let drop = index(lip - IVec2::Y * 3, SIDE);
    t.h.to_mut()[drop] = 12.;
    assert!(Banks::survey(&t, true).landings.is_empty());
    t.h.to_mut()[drop] = 4.;
    let open = conditions::cost(&t, &site).unwrap();
    let mut bay = sea.clone();
    for y in 91..SIDE {
        for x in 0..SIDE {
            if (x - 64).abs() > 7 {
                let i = index(ivec2(x, y), SIDE);
                t.h.to_mut()[i] = 1.;
                bay[i] = 0;
            }
        }
    }
    t.ocean = &bay;
    assert!(conditions::cost(&t, &site).unwrap() < open);
}
