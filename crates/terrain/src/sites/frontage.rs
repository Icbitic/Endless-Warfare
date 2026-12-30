//! A detached house can stand back from the lane where this saves
//! cutting into a hillside. Keep party walls and entire furnished rooms
//! together. This runs on an unoccupied island, before rear extensions.
use super::*;
use crate::random::hash;

pub(super) fn site(t: &mut Terrain, site: &Site) {
    // Inspect only the original entrances. A moved door can otherwise
    // appear again over a floor tile later in the same traversal.
    let doors = site
        .positions()
        .filter(|&p| matches!(t.cells[index(p, t.side)][8], 196 | 197))
        .collect::<Vec<_>>();
    for door in doors {
        let axis = if t.cells[index(door, t.side)][8] == 196 {
            IVec2::Y
        } else {
            IVec2::X
        };
        if let Some(inward) = [axis, -axis]
            .into_iter()
            .find(|&d| matches!(t.cells[index(door - d, t.side)][1], 2 | 3))
        {
            house(t, door, inward);
        }
    }
}

fn house(t: &mut Terrain, door: IVec2, inward: IVec2) {
    let side = t.side;
    let cell = |x, y| door + inward.perp() * x + inward * y;
    let at = |x, y| index(cell(x, y), side);
    let wall = |x, y| inside(cell(x, y), side) && t.cells[at(x, y)][4] == 9;
    let [l, r] = [-1, 1].map(|sign| (1..=12).take_while(|&n| wall(n * sign, 0)).count() as i32);
    if l < 2 || r < 2 || l + r > 12 {
        return;
    }
    let Some(back) = (1..=12).find(|&y| wall(0, y)) else {
        return;
    };
    if back < 5 {
        return;
    }
    // Reject divided and adjoining plans. The front course must consist
    // of a single entrance between two continuous runs of wall.
    let width = -l..=r;
    for y in 0..=back {
        if wall(-l - 1, y) || wall(r + 1, y) {
            return;
        }
        for x in width.clone() {
            if !inside(cell(x, y), side) {
                return;
            }
            let c = t.cells[at(x, y)];
            let edge = x == -l || x == r || y == 0 || y == back;
            if x == 0 && y == 0 {
                continue;
            }
            if (edge && c[4] != 9)
                || (!edge && (c[2] != 5 || c[6] != 19 || matches!(c[8], 196 | 197)))
            {
                return;
            }
        }
    }
    // Minimise the rise under the actual footprint. If several lots
    // are already almost level, favour a short individual front yard.
    let rise = |offset| {
        let mut low = f32::MAX;
        let mut high = f32::MIN;
        for y in offset..=back + offset {
            for x in width.clone() {
                let h = t.h[at(x, y)];
                low = low.min(h);
                high = high.max(h);
            }
        }
        high - low
    };
    let preferred = (hash(door.x, door.y, t.island.seed) % 5) as i32;
    let original = rise(0);
    let score = |n: i32, grade: f32| grade + (n - preferred).abs() as f32 * 0.06;
    let mut run = 0;
    let mut best = score(0, original);
    for n in 1..=4 {
        let y = back + n;
        if !width.clone().all(|x| {
            commons::yard(t, cell(x, y)) && t.pool[at(x, y)] >= 2 && t.coast[at(x, y)] >= 2
        }) || (-l - 1..=r + 1).any(|x| wall(x, y) || wall(x, y + 1))
        {
            break;
        }
        let grade = rise(n);
        let value = score(n, grade);
        if grade <= original && value < best {
            best = value;
            run = n;
        }
    }
    if run == 0 {
        return;
    }
    // Carry construction layers only. The soil stays in place and
    // the paving continues straight from the same street to the sill.
    let paving = t.cells[at(0, -1)];
    for y in (0..=back).rev() {
        for x in width.clone() {
            let mut c = t.cells[at(x, y)];
            c[0] = t.cells[at(x, y + run)][0];
            t.cells[at(x, y + run)] = c;
        }
    }
    for y in 0..run {
        for x in width.clone() {
            let c = &mut t.cells[at(x, y)];
            c[1..7].fill(255);
            c[1] = if x == 0 { paving[1] } else { 255 };
            c[7] = paving[7];
            c[8] = 1;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sites::tests::plain;

    #[test]
    fn flatter_ground_moves_the_room_as_one_piece_but_never_into_a_field() {
        for inward in [IVec2::X, IVec2::Y, IVec2::NEG_X, IVec2::NEG_Y] {
            let mut t = plain();
            let door = ivec2(64, 64);
            let cell = |x, y| index(door + inward * y + inward.perp() * x, 128);
            t.cells[cell(0, -1)][1] = 2;
            for y in 0..=6 {
                for x in -3..=3i32 {
                    let c = &mut t.cells[cell(x, y)];
                    c[6] = 19;
                    c[7] = 8;
                    if x == 0 && y == 0 {
                        c[2] = 5;
                        c[8] = if inward.x == 0 { 196 } else { 197 };
                    } else if x.abs() == 3 || y == 0 || y == 6 {
                        c[4] = 9;
                    } else {
                        c[2] = 5;
                    }
                    t.h.to_mut()[cell(x, y)] = 4. + (3 - y).max(0) as f32;
                }
            }
            t.cells[cell(-1, 4)][8] = 179;
            let i = cell(2, 7);
            t.cells[i][0] = 13;
            t.cells[i][8] = 1;
            let before = t.cells.clone();
            house(&mut t, door, inward);
            assert!(t.cells == before);
            t.cells[i][8] = 0;
            house(&mut t, door, inward);
            let k = (3..=4)
                .find(|&y| t.cells[cell(0, y)][8] == before[cell(0, 0)][8])
                .unwrap();
            assert_eq!(t.cells[i][0], 13, "moved underlying soil");
            assert!((-1..k).all(|y| t.cells[cell(0, y)][1] == 2));
            for y in 0..=6 {
                for x in -3..=3i32 {
                    assert_eq!(&t.cells[cell(x, k + y)][1..], &before[cell(x, y)][1..]);
                }
            }
        }
    }
}
