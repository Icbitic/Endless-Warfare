use super::*;
use crate::{content::RULES, world::EMPTY};
use std::collections::HashSet;

#[test]
fn every_tradition_has_a_suitable_home_and_nearby_variants() {
    for seed in [18, 12345, 42, -9] {
        let layout = crate::archipelago::Layout::new(seed, &HashSet::new());
        let settled: Vec<_> = layout.fields().filter(|p| p.tradition != 0).collect();
        let primary: HashSet<_> = settled.iter().map(|p| p.tradition).collect();
        assert_eq!(primary.len(), STYLES.len());
        let family = |id: u8| (id - 1) / 8;
        let mut local = 0;
        let mut related = 0;
        for p in layout.fields() {
            let home = p.tradition;
            if home == 0 {
                continue;
            }
            let [lo, hi] = STYLES[home as usize - 1].latitude;
            assert!((p.center.y.abs() - p.reach).max(0) * 90 >= lo * HALF_HEIGHT);
            assert!((p.center.y.abs() + p.reach) * 90 <= hi * HALF_HEIGHT);
            let nearest = settled
                .iter()
                .filter(|q| p.key != q.key)
                .min_by_key(|q| (distance_squared(p.center, q.center), q.key.x, q.key.y))
                .unwrap()
                .tradition;
            if family(home) == family(nearest) {
                local += 1;
                related += usize::from(home != nearest);
            }
        }
        let n = settled.len();
        assert!(n > layout.homes.len() / 2 && n < layout.homes.len() * 85 / 100);
        assert!(
            local > n * 80 / 100 && related > n / 12,
            "isolated styles at {seed}"
        );
    }
}

#[test]
fn plots_use_real_layers_and_reachable_doors() {
    let center = IVec2::splat(16);
    for local in 1..=STYLES.len() as u8 {
        for toward in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
            let entry = center - 9 * toward + ivec2(0, toward.x.abs() * 5);
            for mirror in [false, true] {
                let mut cells = vec![EMPTY; 32 * 32];
                for c in &mut cells {
                    c[0] = 0;
                }
                let facing = if toward.y > 0 { -1 } else { 1 };
                let length = (center + ivec2(0, 5 * facing) - entry).dot(toward);
                let lane = (0..length).map(|j| entry + toward * j).collect();
                previous::courtyard(
                    &mut cells,
                    32,
                    Frontage {
                        center,
                        lane,
                        facing: IVec2::Y * facing,
                        paving: 2,
                    },
                    local,
                    mirror,
                );
                let at = |p| cells[index(p, 32)];
                let mut reached = HashSet::from([entry]);
                let mut stack = vec![entry];
                while let Some(p) = stack.pop() {
                    for d in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
                        let q = p + d;
                        let c = at(q);
                        if (c[1] != 255 || c[2] != 255) && reached.insert(q) {
                            stack.push(q)
                        }
                    }
                }
                let mut doors = 0;
                for (i, c) in cells.iter().enumerate() {
                    let p = xy(i, 32);
                    for (layer, &id) in c[..7].iter().enumerate() {
                        if id != 255 {
                            assert_eq!(RULES[id as usize].0 as usize, layer);
                        }
                    }
                    if c[4] == 9 || c[2] == 5 {
                        assert_eq!(c[7], local + COMMON);
                    }
                    if c[2] == 5 || c[1] != 255 {
                        assert!(
                            reached.contains(&p),
                            "disconnected passage in {local} at {p}"
                        );
                    }
                    match c[8] {
                        196 | 197 => {
                            doors += 1;
                            let d = if c[8] == 196 { IVec2::X } else { IVec2::Y };
                            for q in [p - d.perp(), p + d.perp()] {
                                assert!(
                                    !matches!(at(q)[8], 196 | 197),
                                    "stacked doors in {local} at {p}"
                                );
                            }
                            for q in [p - d, p + d] {
                                assert_eq!(at(q)[4], 9, "door without jamb in {local} at {p}");
                            }
                        }
                        128 | 150 => assert_eq!(at(p + IVec2::X)[8], c[8] + 1),
                        129 | 151 => assert_eq!(at(p - IVec2::X)[8] + 1, c[8]),
                        _ => {}
                    }
                    if (128..=200).contains(&c[8]) {
                        assert_eq!((c[2], c[6]), (5, 19));
                    }
                }
                assert!(doors > 0);
            }
        }
    }
}
