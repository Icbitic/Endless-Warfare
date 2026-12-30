//! Grow into usable back yards instead of stamping another detached block.
//! The first course abuts a real wall. Its middle opens into the old room.
use super::*;
use crate::{random::hash, sites::commons::buildable};

type Wing = &'static [&'static str];

// Use the same one-metre pieces as public buildings. Narrow additions can
// turn a corner, face a court, or continue the long axis of the house.
// '=' is an uncovered threshold, '%' a low return, '+' a glazed opening.
#[rustfmt::skip]
fn wing(plan: Plan) -> Wing {
    match plan {
        Plan::Garden => &[
            "%=====~",
            "%m~..~q",
            "%~~.~~~",
            "%%~..m~",
            " ~~~.--",
        ],
        Plan::Court => &[
            "%=====q",
            "%m===~~",
            "##D####",
            "#L_12_#",
            "+_____+",
            "##+####",
        ],
        Plan::Ring => &[
            "#C___H#",
            "+__=__+",
            "#_=q=_#",
            "#_____#",
            "###+###",
        ],
        Plan::Plaza => &[
            "~%===%~",
            "m==:==j",
            "~=====%",
            " ==%== ",
        ],
        Plan::Arcade => &[
            "%=====%",
            "%=m=q=%",
            "%=====~",
            "==%==% ",
        ],
        Plan::Row => &[
            "#H_C#",
            "+___+",
            "#12_#",
            "#####",
        ],
        Plan::Green => &[
            "~%===%~",
            "m==:==~",
            "~~=.==q",
            "   .   ",
        ],
        Plan::Terrace => &[
            "#I__#~j",
            "+___#~~",
            "#_56#~~",
            "#+###%%",
        ],
        Plan::Lane => &[
            "#C_W#",
            "#__o+",
            "+___#",
            "#_12#",
            "#####",
        ],
        Plan::Longhouse => &[
            "#B_C#",
            "+___#",
            "#_[]+",
            "#___#",
            "+_<>#",
            "#####",
        ],
        Plan::Cloister => &[
            "%=====#",
            "m~.=q=#",
            "%==:==%",
            "%%%==%~",
        ],
        Plan::Workshop => &[
            "#A__#",
            "+___+",
            "#_56#",
            "#####",
        ],
        Plan::Veranda => &[
            "%=====j",
            "===:===",
            "%==~==%",
        ],
        Plan::Wing => &[
            "#W__#",
            "#o__+",
            "+___#",
            "#_<>#",
            "#####",
        ],
        Plan::Hearth => &[
            "#I_B#",
            "+___#",
            "#S__#",
            "##+##",
        ],
        Plan::Exchange => &[
            "#K__H#~",
            "#____+~",
            "+_56_#c",
            "######~",
        ],
    }
}

// Secondary wings answer a local need. For example, the dye yard is
// open to the sky, whereas fuel and grain are kept under a sound roof.
#[rustfmt::skip]
fn trade(name: &str) -> Wing {
    match name {
        "potters_gate" | "potters_close" | "kiln_terraces" => &[
            "%===j",
            "%===~",
            "%~.k~",
            " ~.~~",
            " ~.%%",
        ],
        "indigo_yard" => &[
            "====%",
            "i~=~%",
            "~~.~x",
            "g~.~~",
            "~~..~",
        ],
        "smokehouse_bay" | "netmakers_cove" | "timber_wharf" | "sail_loft" => &[
            "#K__#~N",
            "+___+~~",
            "#_78#~e",
            "#####~~",
        ],
        "orchard_row" | "fruit_press" | "market_garden" => &[
            "====%",
            "w~=~%",
            "~~.~%",
            "p~..~",
            "~~~b~",
        ],
        "timber_post" | "wheelwright" | "guild_yard" => &[
            "#A__#",
            "+___+",
            "#_56#",
            "#___#",
            "##D##",
            "T~=~~",
            "~~=~t",
        ],
        "well_close" | "wash_green" => &[
            "%====",
            "%~=~n",
            "%~.~~",
            "~~.~f",
        ],
        "exchange_square" | "caravan_court" | "palm_market" | "lantern_row" => &[
            "#H_K#",
            "+___+",
            "#_{}#",
            "#___#",
            "##D##",
            "c===b",
        ],
        "bread_market" | "bakehouse" | "winter_fold" => &[
            "#S_I#",
            "+___#",
            "#_()#",
            "+___+",
            "#B_H#",
            "#####",
        ],
        _ => &[
            "#H_H#",
            "+___+",
            "#_{}#",
            "#####",
        ],
    }
}

// An older rear wall marks a former room. One lot has a patch roof
// and a makeshift store beside it, another is a sheltered herb garden.
const STORE: Wing = &[
    "#H__#~j", "+___#~~", "#_{}#?;", "##+##;^", " ~v?;;%", " ~*%%^ ",
];
const GARDEN: Wing = &["%====", "%q=~r", "^~.~%", "m~.~~", "%;;^*", "%%~  "];

#[derive(Clone, Copy)]
struct Opening {
    door: IVec2,
    out: IVec2,
}

// Only cut into a wall from a floor reachable from the street. An empty
// square behind a bed or a cupboard is not a route to another room.
fn approaches(t: &Terrain, site: &Site) -> Vec<Opening> {
    let mut queue: Vec<_> = site
        .positions()
        .filter(|&p| {
            let i = index(p, t.side);
            matches!(t.cells[i][8], 196 | 197) && neighbors(i, t.side).any(|j| t.cells[j][1] != 255)
        })
        .collect();
    let mut seen = vec![false; (site.size.x * site.size.y) as usize];
    let mut openings = Vec::new();
    while let Some(p) = queue.pop() {
        let v = p - site.origin;
        if v.min_element() < 0 || v.cmpge(site.size).any() || seen[index(v, site.size.x)] {
            continue;
        }
        seen[index(v, site.size.x)] = true;
        let c = t.cells[index(p, t.side)];
        if c[2] != 5 || !matches!(c[8], 0 | 150 | 151 | 174 | 175 | 196 | 197 | 204) {
            continue;
        }
        for out in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
            let door = p + out;
            let next = t.cells[index(door, t.side)];
            if next[2] == 5 {
                queue.push(door);
            } else if c[8] == 0 && c[6] == 19 && next[4] == 9 {
                openings.push(Opening { door, out });
            }
        }
    }
    openings
}

impl Opening {
    fn point(self, x: i32, y: i32) -> IVec2 {
        self.door + self.out * y + ivec2(self.out.y.abs(), self.out.x.abs()) * x
    }

    // The threshold must have a clear approach in the original room.
    // Leave an air gap around the addition, especially at an older window.
    fn fit(self, t: &Terrain, rows: Wing) -> Option<i32> {
        let at = |p| t.cells[index(p, t.side)];
        let half = rows[0].len() as i32 / 2;
        if !(-half..=half).all(|x| {
            let c = at(self.point(x, 0));
            c[4] == 9 && c[8] == 0
        }) {
            return None;
        }
        self.space(t, rows, buildable)
    }

    // A street can be extended through an open gate or a new door.
    // Use the same dry, unoccupied footprint for either entrance.
    fn space(self, t: &Terrain, rows: Wing, available: fn(Cell) -> bool) -> Option<i32> {
        let half = rows[0].len() as i32 / 2;
        let depth = rows.len() as i32;
        let mut low = t.h[index(self.door, t.side)];
        let mut high = low;
        let mut cost = 0;
        for y in 1..=depth + 1 {
            for x in -half - 1..=half + 1 {
                let p = self.point(x, y);
                if !inside(p, t.side) {
                    return None;
                }
                let i = index(p, t.side);
                let c = t.cells[i];
                if c[4] == 9 || c[6] != 255 {
                    return None;
                }
                if x.abs() > half || y > depth {
                    continue;
                }
                if t.h[i] <= 0.
                    || !available(c)
                    || (p - t.center).length_squared() <= (t.clear + 2).pow(2)
                {
                    return None;
                }
                low = low.min(t.h[i]);
                high = high.max(t.h[i]);
                cost += i32::from(c[0] != 0) + 2 * i32::from(t.coast[i] < 2 || t.pool[i] < 2);
            }
        }
        let rise = high - low;
        (rise <= depth as f32 + 0.5).then_some(cost + (rise * 7.) as i32)
    }

    fn build(self, t: &mut Terrain, rows: Wing, id: u8, mirror: bool) {
        let side = self.out.x != 0;
        let door = &mut t.cells[index(self.door, t.side)];
        door[4] = 255;
        door[2] = 5;
        door[6] = 19;
        door[8] = if side { 197 } else { 196 };
        self.lot(t, rows, id, mirror, 3);
    }

    fn lot(self, t: &mut Terrain, rows: Wing, id: u8, mirror: bool, paving: u8) {
        let side = self.out.x != 0;
        let half = rows[0].len() as i32 / 2;
        let hand = if mirror { -1 } else { 1 };
        for (y, row) in rows.iter().enumerate() {
            for (x, glyph) in row.bytes().enumerate() {
                if glyph == b' ' {
                    continue;
                }
                let p = self.point((x as i32 - half) * hand, y as i32 + 1);
                let c = &mut t.cells[index(p, t.side)];
                lay_turned(c, glyph, id, hand, side, paving);
            }
        }
    }
}

pub(crate) fn extend(t: &mut Terrain, sites: &[Site]) {
    let id = t.island.traditions[0];
    let style = &STYLES[id as usize - 1];
    for site in sites.iter().filter(|s| s.kind == "village") {
        let mut rng = Rng::region(t.island.seed.into(), site.origin, "additions");
        let openings = approaches(t, site);
        let count = (site.size.x * site.size.y / 460).clamp(1, 3);
        let repair = if rng.unit() < 0.5 { STORE } else { GARDEN };
        let mut uses = [wing(style.plan), trade(site.name), repair];
        if rng.unit() < 0.35 {
            uses.swap(1, 2);
        }
        let mut built: Vec<IVec2> = Vec::new();
        for rows in uses.into_iter().take(count as usize) {
            let seed = rng.next_u32() as i32;
            let mut best = None;
            let mut score = i32::MAX;
            for &opening in &openings {
                let door = opening.door;
                if built.iter().any(|&p| (door - p).length_squared() < 12 * 12) {
                    continue;
                }
                if let Some(cost) = opening.fit(t, rows) {
                    let value = cost + (hash(door.x, door.y, seed) % 14) as i32;
                    if value < score {
                        score = value;
                        best = Some(opening);
                    }
                }
            }
            if let Some(opening) = best {
                opening.build(t, rows, id, rng.unit() < 0.5);
                built.push(opening.door);
            }
        }
    }
}

// Some lanes that did not grow on into a neighbouring district still
// lead to a small piece of working ground. Keep the throat of each
// court clear. Surviving low walls and worn slabs mark an older use.
#[rustfmt::skip]
fn end_lot(style: Plan, old: bool) -> Wing {
    if old {
        return &[
            " ~~~.~~~ ",
            " %%...~~ ",
            " %;?==~q ",
            " %%^=:~~ ",
            " ~v;==~j ",
            " ~;%^*%% ",
        ];
    }
    match style {
        Plan::Garden | Plan::Green | Plan::Veranda => &[
            "~~~~.~~~~", "|~~~..~q~", "|~r~r..~~", "|~~~~~.~~",
            "|~~~~~.b~", "|~M~r~~~~", "-----~~  ",
        ],
        Plan::Court | Plan::Ring | Plan::Cloister => &[
            "~~~.~~~", "%~...~%", "%q===m%", "%==:==%", "%~===~%", "%%~V~%%",
        ],
        Plan::Plaza | Plan::Arcade | Plan::Exchange => &[
            " ~~~.~~~ ", " ~.....~ ", " c~...~b ", " ~~...~~ ", " %~s~~U% ", " %%%  %% ",
        ],
        Plan::Terrace | Plan::Wing | Plan::Lane => &[
            "~~~.~~~", "~~..~j~", "~~.~~~|", "~f.~n~|", "~~.~~~|", "    ---",
        ],
        Plan::Longhouse | Plan::Hearth => &[
            "~~~.~~~", "~t~..~|", "~~~..~|", "~T~.~~|", "~~~~e~|", "   ----",
        ],
        Plan::Row | Plan::Workshop => &[
            "~~~.~~~", "~~~..~~", "~x~~.i~", "~~~~.~~", "~g~..~j", " ~~~~  ",
        ],
    }
}

// The working side of a loft faces the cross-street. Leave the other
// yard for drying sails and sorting gear, and the lane to the sea open.
#[rustfmt::skip]
fn waterfront(style: Plan) -> Wing {
    match style {
        // Shore offices keep the stores locked behind a public counter.
        Plan::Exchange | Plan::Arcade | Plan::Row => &[
            "~~~.~~~", "###D#~~", "#12_+~b", "#___#~~", "#####~U",
        ],
        // Low walls enclose a court for unloading parcels.
        Plan::Court | Plan::Ring | Plan::Cloister => &[
            "%~~.~~%", "%=====U", "%=====~", "%c===b~", "%%%~%%%",
        ],
        // Coopers and carpenters have a yard for mending spars.
        Plan::Workshop | Plan::Hearth | Plan::Longhouse => &[
            "~~~.~~~", "~e~.~~|", "~~~.~P|", "~T~..~|", "  -----",
        ],
        // Open washing and drying yard.
        Plan::Green | Plan::Veranda | Plan::Garden => &[
            "~~~.~~q", "~n~..~~", "~~~~.~~", "~N~~.b~", "~~~~~~~",
        ],
        // A narrow lane passes the door of a store.
        Plan::Lane | Plan::Terrace | Plan::Wing => &[
            "~~~..~~", "###D###", "#L___K#", "+__[]_#", "#######",
        ],
        Plan::Plaza => &[
            "~~~.~~~", "~c...~b", "~~...~~", "~s~.~U~", "~~~~~~~",
        ],
    }
}

// Only the loose cargo on the loft's own plan can be rearranged.
// A later well, garden, shortcut or extension already owns its plot.
fn outfit(t: &mut Terrain, site: &Site, id: u8, style: Plan) {
    let Some((end, out)) = site.approaches().last() else {
        return;
    };
    let junction = end - 7 * out;
    let rows = waterfront(style);
    let cargo = |c: Cell| {
        buildable(c) || (c[1..7] == [255; 6] && c[7] == 5 && matches!(c[8], 10 | 13 | 48 | 76 | 80))
    };
    let best = [-6, 6]
        .into_iter()
        .filter_map(|offset| {
            let door = junction + offset * out.perp();
            let road = t.cells[index(door, t.side)];
            if !matches!(road[1], 2 | 3) || road[8] > 1 {
                return None;
            }
            let lot = Opening { door, out };
            Some((lot.space(t, rows, cargo)?, lot, road[1]))
        })
        .min_by_key(|v| v.0);
    if let Some((_, lot, paving)) = best {
        let mirror = (lot.door - junction).dot(out.perp()) > 0;
        lot.lot(t, rows, id, mirror, paving);
    }
}

pub(crate) fn courts(t: &mut Terrain, sites: &[Site]) {
    let id = t.island.traditions[0];
    let style = STYLES[id as usize - 1].plan;
    for site in sites.iter().filter(|s| s.kind == "village") {
        let q = site.origin;
        let seed = hash(q.x, q.y, t.island.seed);
        if seed & 3 == 0 {
            continue;
        }
        let rows = end_lot(style, seed % 5 == 1 && sites.len() > 1);
        let best = site
            .approaches()
            .filter_map(|(p, out)| {
                let door = p - out;
                let road = t.cells[index(door, t.side)];
                if !matches!(road[1], 2 | 3) || road[8] > 1 {
                    return None;
                }
                let end = Opening { door, out };
                let cost = end.space(t, rows, buildable)?;
                Some((cost, end, road[1]))
            })
            .min_by_key(|e| e.0);
        if let Some((_, end, paving)) = best {
            end.lot(t, rows, id, seed & 4 != 0, paving);
            break;
        }
    }
    for site in sites.iter().filter(|s| s.name == "sail_loft") {
        outfit(t, site, id, style);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sites::tests::{check_wall_joins, plain};
    use std::collections::HashSet;

    #[test]
    fn every_addition_opens_from_the_house_in_both_hands_and_all_rotations() {
        let mut t = plain();
        let empty = t.cells[0];
        let mut types = HashSet::new();
        let plans = STYLES
            .iter()
            .map(|s| (s.id.as_str(), wing(s.plan)))
            .chain(
                STYLES
                    .iter()
                    .map(|s| (s.industry.as_str(), trade(&s.industry))),
            )
            .chain([("store", STORE), ("garden", GARDEN)])
            .chain(STYLES.iter().flat_map(|s| {
                [
                    ("street", end_lot(s.plan, false)),
                    ("earlier", end_lot(s.plan, true)),
                    ("landing", waterfront(s.plan)),
                ]
            }));
        for (name, rows) in plans {
            if !types.insert(rows) {
                continue;
            }
            let width = rows[0].len();
            assert!(width % 2 == 1 && rows.iter().all(|r| r.len() == width && r.is_ascii()));
            for out in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
                for mirror in [false, true] {
                    t.cells.fill(empty);
                    let opening = Opening {
                        door: ivec2(64, 64),
                        out,
                    };
                    let cell = |x, y| index(opening.point(x, y), t.side);
                    for x in -4..=4 {
                        lay(&mut t.cells[cell(x, 0)], b'#', 1, Use::Home, IVec2::ONE, 3);
                    }
                    lay(&mut t.cells[cell(0, -1)], b'_', 1, Use::Home, IVec2::ONE, 3);
                    assert!(opening.fit(&t, rows).is_some());
                    t.cells[cell(0, 2)][1] = 2;
                    assert!(opening.fit(&t, rows).is_none());
                    t.cells[cell(0, 2)] = empty;
                    // A former work yard may already have a finish.
                    for y in 1..=rows.len() as i32 {
                        for x in -3..=3 {
                            t.cells[cell(x, y)][7] = 5;
                        }
                    }
                    opening.build(&mut t, rows, 1, mirror);
                    check_wall_joins(&t.cells, t.side, name);
                    let at = |p| t.cells[index(p, t.side)];
                    let mut reached = HashSet::from([opening.door - out]);
                    let mut queue = vec![opening.door - out];
                    let free = |c: Cell| {
                        c[1] != 255
                            || c[2] == 5
                                && matches!(c[8], 0 | 150 | 151 | 174 | 175 | 196 | 197 | 204)
                    };
                    while let Some(p) = queue.pop() {
                        for j in neighbors(index(p, t.side), t.side) {
                            let q = xy(j, t.side);
                            if free(at(q)) && reached.insert(q) {
                                queue.push(q);
                            }
                        }
                    }
                    assert!(reached.contains(&(opening.door + out)));
                    for y in 0..=rows.len() as i32 {
                        for x in -4..=4 {
                            let p = opening.point(x, y);
                            let c = at(p);
                            if free(c) {
                                assert!(reached.contains(&p), "{} at ({x},{y})", name);
                            }
                            match c[8] {
                                208.. => assert_eq!(c[7], 0, "{name} object at {p}"),
                                196 | 197 => {
                                    let d = if c[8] == 196 { IVec2::X } else { IVec2::Y };
                                    for sign in [-1, 1] {
                                        assert_eq!(at(p + d * sign)[4], 9);
                                        assert!(
                                            reached.contains(&(p + d.perp() * sign)),
                                            "{name} door at ({x},{y})"
                                        );
                                    }
                                }
                                207 => {
                                    let valid = [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y]
                                        .into_iter()
                                        .filter(|&d| {
                                            at(p + d.perp())[4] == 9
                                                && at(p - d.perp())[4] == 9
                                                && at(p + d)[4] != 9
                                                && at(p + d)[6] == 255
                                                && at(p - d)[2] == 5
                                                && at(p - d)[6] == 19
                                        })
                                        .count();
                                    assert_eq!(valid, 1, "{} at ({x},{y})", name);
                                }
                                128..=175 => {
                                    let d = if c[8] < 152 { IVec2::X } else { IVec2::Y };
                                    let partner = if c[8] % 2 == 0 { p + d } else { p - d };
                                    assert_eq!(at(partner)[8], c[8] ^ 1);
                                }
                                _ => {}
                            }
                        }
                    }
                }
            }
        }
        assert_eq!(types.len(), 40);
    }
}
