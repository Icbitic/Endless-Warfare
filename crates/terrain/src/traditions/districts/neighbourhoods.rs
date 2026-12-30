//! A village can outlive its first street. Reuse the older regional
//! house plans for both the surviving house and the foundations beside it.
use super::*;
use crate::random::hash;
use crate::sites::streets::Block;

const HALF: IVec2 = ivec2(6, 5);

#[derive(Clone, Copy, PartialEq, Eq)]
enum Occupation {
    Abandoned,
    Rebuilt,
    Converted,
}

pub(crate) fn neighbourhoods(t: &mut Terrain, sites: &[Site]) {
    let id = t.island.traditions[0];
    let mut converted = false;
    let mut rebuilt = false;
    let mut lost = false;
    for site in sites.iter().filter(|s| s.kind == "village") {
        let area = site.size.x * site.size.y;
        if area < 800 && sites.len() < 3 {
            continue;
        }
        let mut rng = Rng::region(t.island.seed.into(), site.origin, "old-street");
        let chance = if sites.len() > 2 || area > 1200 {
            0.85
        } else {
            0.46
        };
        if rng.unit() > chance {
            continue;
        }
        let Some(lot) = streets::frontage(t, site, HALF, BVec2::TRUE) else {
            continue;
        };
        let center = lot.center;
        let gate = center + lot.facing * HALF.y;
        // A former workshop on poor, wet ground is likelier to have been
        // deserted. An inhabited replacement needs a dry floor.
        let wet = exposed(t, center);
        let phase = if !lost && (wet || converted || rng.unit() < 0.42) {
            lost = true;
            Occupation::Abandoned
        } else if wet {
            continue;
        } else {
            converted = true;
            Occupation::Converted
        };
        let hand = if rng.unit() < 0.5 { -1 } else { 1 };
        let facing = lot.facing;
        let paving = lot.paving;
        inherit(t, lot, id, phase, hand);

        // A second plot shares this lane. Across a narrow court or off
        // one shoulder, whichever leaves the gentlest route to the door.
        if !rebuilt
            && (sites.len() > 1 || area >= 1000)
            && let Some(next) = opposite(t, gate, facing, paving, hand)
        {
            rebuilt = true;
            let neighbour = t.island.traditions[1];
            let finish = if site.landing.is_some() && neighbour != 0 {
                neighbour
            } else {
                id
            };
            inherit(t, next, finish, Occupation::Rebuilt, -hand);
        }
        if (lost && converted) || sites.len() < 4 {
            break;
        }
    }
}

// Sample the corners as well as the hearth. A wet strip can pass
// under the outer wall without reaching the centre of the house.
fn exposed(t: &Terrain, center: IVec2) -> bool {
    square(1).any(|d| {
        let i = index(center + d * (HALF - 1), t.side);
        t.coast[i] <= 2 || t.pool[i] <= 2 || t.cells[i][0] == 13
    })
}

fn opposite(t: &Terrain, gate: IVec2, facing: IVec2, paving: u8, hand: i32) -> Option<Frontage> {
    let offsets = [facing * 5, ivec2(hand * 15, 2), ivec2(-hand * 15, -2)];
    let mut choices = Vec::new();
    for offset in offsets {
        let out = if offset.x == 0 { -facing } else { facing };
        let entrance = gate + offset;
        let center = entrance - out * HALF.y;
        let margin = HALF + IVec2::ONE;
        let block = Block {
            min: center - margin,
            max: center + margin,
        };
        if !block.clear(t) || exposed(t, center) {
            continue;
        }
        if let Some(grade) = crate::sites::conditions::footing(t, center - HALF, HALF * 2 + 1) {
            choices.push((grade, center, out, entrance));
        }
    }
    choices.sort_by_key(|c| c.0);
    choices
        .into_iter()
        .find_map(|(_, center, facing, entrance)| {
            let avoid = Block {
                min: center - HALF - facing.min(IVec2::ZERO),
                max: center + HALF - facing.max(IVec2::ZERO),
            };
            let lane = streets::path(t, gate, entrance, Some(avoid))?;
            Some(Frontage {
                center,
                facing,
                paving,
                lane,
            })
        })
}

fn inherit(t: &mut Terrain, lot: Frontage, id: u8, phase: Occupation, hand: i32) {
    let seed = hash(lot.center.x, lot.center.y, t.island.seed);
    build(&mut t.cells, t.side, lot, id, phase, hand, seed);
}

fn build(
    cells: &mut [Cell],
    side: i32,
    lot: Frontage,
    id: u8,
    phase: Occupation,
    hand: i32,
    seed: u32,
) {
    let plan = STYLES[id as usize - 1].plan;
    let rows: &[&[u8; 13]] = if phase == Occupation::Rebuilt {
        replacement(plan)
    } else {
        frontage(plan)
    };
    // Only the last street-facing sill survives. Repeating the same
    // bright step on every former interior door obscures the breach.
    let sill = rows.iter().enumerate().rev().find_map(|(y, row)| {
        row.iter()
            .position(|&g| matches!(g, b'D' | b'J'))
            .map(|x| (x, y))
    });
    let earlier = (phase == Occupation::Rebuilt).then(|| Use::Home.plot(id));
    streets::pave(cells, side, &lot.lane, lot.paving, COMMON + id);
    for (y, row) in rows.iter().enumerate() {
        for (x, &g) in row.iter().enumerate() {
            if g == b' ' {
                continue;
            }
            let offset =
                (ivec2(x as i32, (y + 11 - rows.len()) as i32) - HALF) * ivec2(hand, lot.facing.y);
            let i = index(lot.center + offset, side);
            let c = &mut cells[i];
            let glyph = if phase == Occupation::Abandoned {
                // One connected breach progressing diagonally from the
                // back corner. Keep the doorway and the old street legible.
                let corner = if seed & 1 == 0 { x } else { 12 - x };
                let damage = corner + y * 2;
                match g {
                    b'#' if damage < 8 => b'^',
                    b'#' => b'%',
                    b'D' if Some((x, y)) == sill => b':',
                    b'J' if Some((x, y)) == sill => {
                        lay(
                            c,
                            b'=',
                            id,
                            Use::Remains,
                            ivec2(hand, lot.facing.y),
                            lot.paving,
                        );
                        c[8] = 199; // side jamb
                        continue;
                    }
                    b'D' | b'J' => b'?',
                    b'.' => b',',
                    b'W' => {
                        c[8] = ruins::salvage(id, seed).unwrap_or(27);
                        continue;
                    }
                    b'_' | b'=' if damage >= 14 => b'=',
                    b'_' | b'=' if damage < 8 => b'^',
                    b'_' | b'=' => b'?',
                    b'L' if damage < 10 => b'*',
                    b'L' => b'!',
                    b'-' | b'|' => b'~',
                    _ if g.is_ascii_lowercase() => b'~',
                    _ => b';',
                }
            } else {
                match g {
                    // Glaze an unbroken exterior run only, with clear floor inside.
                    b'#' if x > 0
                        && x < 12
                        && y + 1 < rows.len()
                        && x % 4 == 2
                        && row[x - 1] == b'#'
                        && row[x + 1] == b'#'
                        && (y == 0 || rows[y - 1][x] == b' ')
                        && rows[y + 1][x] == b'_' =>
                    {
                        b'+'
                    }
                    b'W' if phase == Occupation::Converted => b'@',
                    b'<' if phase == Occupation::Converted => b'5',
                    b'>' if phase == Occupation::Converted => b'6',
                    // A repaired stretch at the older threshold.
                    b'.' if y > 0 && rows[y - 1][x] == b'D' => b'=',
                    _ => g,
                }
            };
            // Align the house it replaced by the lane. Where the new
            // approach passes over old masonry, keep the worn footing.
            let surface = if let Some(older) = earlier
                && matches!(glyph, b'.' | b'=')
            {
                let line = older[older.len() - rows.len() + y].as_bytes();
                match line[line.len() / 2 + x - HALF.x as usize] {
                    b'#' | b'%' | b'+' => b';',
                    b'J' if Some((x, y)) == sill => {
                        lay(
                            c,
                            b'=',
                            id,
                            Use::Remains,
                            ivec2(hand, lot.facing.y),
                            lot.paving,
                        );
                        c[8] = 199; // side jamb
                        continue;
                    }
                    b'D' | b'J' => b'?',
                    _ => glyph,
                }
            } else {
                glyph
            };
            lay(
                c,
                surface,
                id,
                Use::Workshop,
                ivec2(hand, lot.facing.y),
                lot.paving,
            );
        }
    }
}

// Replacement houses face the surviving lane, even where the new
// façade is set farther back. Related plans share a building practice.
#[rustfmt::skip]
fn replacement(plan: Plan) -> &'static [&'static [u8; 13]] {
    match plan {
        Plan::Garden | Plan::Green => &[
            b"  ########   ",
            b"  #<>___L#  |",
            b"  #______# m|",
            b"  #_[]__C#  |",
            b"  ###D#### q|",
            b"  t  ..    f ",
            b"   q  .  M   ",
            b" |    .   r  ",
            b" ---  . m--- ",
            b"      .      ",
        ],
        Plan::Court | Plan::Ring => &[
            b" ########### ",
            b" #<>_L_#_SC# ",
            b" #_____J___# ",
            b" ###D###___# ",
            b"   =.. #_[]# ",
            b" | q ..#___# ",
            b" |    .#D### ",
            b" |  j ... b  ",
            b" ---  .  --- ",
            b"      .      ",
        ],
        Plan::Plaza | Plan::Exchange => &[
            b"    #######  ",
            b"    #B___L#  ",
            b"    #____o#  ",
            b"    #[]___#  ",
            b"    ##D####  ",
            b"    ===  q   ",
            b"   c  .   e  ",
            b"  b   ...   t",
            b"      .  c   ",
            b"      .      ",
        ],
        Plan::Arcade | Plan::Veranda => &[
            b" ########### ",
            b" #C___S__<># ",
            b" #_________# ",
            b" ###D###D### ",
            b"  =========  ",
            b"  q   .  f   ",
            b"      .  b   ",
            b"   l  .   m  ",
            b"      .      ",
        ],
        Plan::Row | Plan::Lane => &[
            b"    ######   ",
            b"    #<>_C#   ",
            b"    #____#   ",
            b"    #_[]_#   ",
            b"    #____#   ",
            b"    #L__B#   ",
            b"    ##D###   ",
            b"  t   .   j  ",
            b"  --  .  --  ",
            b"      .      ",
        ],
        Plan::Terrace | Plan::Wing => &[
            b" ######      ",
            b" #<>_L#####  ",
            b" #____J__C#  ",
            b" #_o__#__B#  ",
            b" ###D##___#  ",
            b"    = #D###  ",
            b"  q ...=  t  ",
            b"      .   j  ",
            b"    m . ---  ",
            b"      .      ",
        ],
        Plan::Longhouse | Plan::Hearth => &[
            b" ########### ",
            b" #<>__S__<># ",
            b" #____o____# ",
            b" #__[]__L_B# ",
            b" #####D##### ",
            b"   t  .   t  ",
            b"  --- .   h  ",
            b"      .      ",
        ],
        Plan::Cloister | Plan::Workshop => &[
            b"   ########  ",
            b"   #L__BC_#  ",
            b"   #______#  ",
            b"   #___[]_#  ",
            b"   ##D#####  ",
            b"    ==   j   ",
            b"    ..  q    ",
            b"  m  ..  y   ",
            b" ---  .  --- ",
            b"      .      ",
        ],
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{sites::tests::plain, world::EMPTY};

    #[test]
    fn older_streets_keep_their_thresholds_in_both_hands() {
        let center = ivec2(16, 16);
        for (n, style) in STYLES.iter().enumerate() {
            let id = n as u8 + 1;
            for facing in [IVec2::Y, IVec2::NEG_Y] {
                for hand in [-1, 1] {
                    for phase in [
                        Occupation::Converted,
                        Occupation::Abandoned,
                        Occupation::Rebuilt,
                    ] {
                        let mut cells = vec![EMPTY; 1024];
                        let gate = center + facing * HALF.y;
                        let lot = Frontage {
                            center,
                            facing,
                            lane: vec![gate],
                            paving: 2,
                        };
                        build(&mut cells, 32, lot, id, phase, hand, n as u32);
                        if phase == Occupation::Abandoned {
                            assert!(
                                cells
                                    .iter()
                                    .all(|c| c[6] == 255 && !matches!(c[8], 196 | 197 | 207))
                            );
                            assert_eq!(
                                cells.iter().filter(|c| matches!(c[8], 199 | 204)).count(),
                                1
                            );
                        } else {
                            let purpose = if phase == Occupation::Converted {
                                Use::Workshop
                            } else {
                                Use::Home
                            };
                            super::super::tests::check_access(&cells, gate, &style.id, id, purpose);
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn replacement_prefers_a_level_court_and_rejects_a_flooded_shoulder() {
        let mut t = plain();
        let gate = ivec2(60, 60);
        let next = opposite(&t, gate, IVec2::Y, 3, 1).unwrap();
        assert_eq!(next.facing, IVec2::NEG_Y);
        assert_eq!(next.lane.first(), Some(&gate));
        let corner = index(next.center + HALF - 1, t.side);
        t.pool[corner] = 2;
        assert_eq!(opposite(&t, gate, IVec2::Y, 3, 1).unwrap().facing, IVec2::Y);
        t.pool[corner] = 255;
        t.h.to_mut()[index(next.center, t.side)] = 0.;
        let side = opposite(&t, gate, IVec2::Y, 3, 1).unwrap();
        assert_eq!(side.facing, IVec2::Y);
        t.h.to_mut().fill(0.);
        assert!(opposite(&t, gate, IVec2::Y, 3, 1).is_none());
    }
}
