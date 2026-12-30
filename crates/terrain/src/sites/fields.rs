//! A working field is a continuation of a village lane. Earthworks,
//! planting and water are part of the island, even across chunk seams.
use super::*;
use crate::random::hash;
mod gardens;

const HALF: IVec2 = ivec2(12, 11);
const APPLE: u8 = 229;
const PEAR: u8 = 230;
const SLUICE: u8 = 231;
const FRUIT_CRATE: u8 = 243;
const VINE: u8 = 246;
const RICE: u8 = 253;
const BARLEY: u8 = 254;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Crop {
    Paddy,
    Orchard,
    Vineyard,
    Grain,
}

fn agrarian(site: &Site) -> bool {
    matches!(
        site.name,
        "farmstead"
            | "farm_compound"
            | "field_press"
            | "harvest_croft"
            | "market_garden"
            | "mill_court"
            | "orchard_row"
            | "fruit_press"
            | "winter_fold"
    )
}

pub(crate) fn plant(t: &mut Terrain, sites: &[Site]) {
    if t.climate.band > 2 {
        return;
    }
    let mut rng = Rng::region(t.island.seed.into(), IVec2::ZERO, "fields");
    let mut holdings = Vec::new();
    let villages = || sites.iter().filter(|s| s.kind == "village");
    for site in villages()
        .filter(|s| agrarian(s))
        .chain(villages().filter(|s| !agrarian(s)))
    {
        if !agrarian(site) && (!holdings.is_empty() || rng.unit() > 0.30) {
            continue;
        }
        let fronts: &[IVec2] = if t.pass.streets() {
            &SEAWARD
        } else {
            streets::HOUSE_FRONTS
        };
        let Some(lot) = streets::prefer(
            t,
            site,
            HALF,
            &[4, 10, 18, 26, 35, 46],
            fronts,
            |p, face| farmland(t, p, face),
        ) else {
            continue;
        };
        let crop = crop_for(t, site, lot.center, &mut rng);
        let farm = Farm {
            center: lot.center,
            across: lot.facing.perp().abs() * if rng.unit() < 0.5 { -1 } else { 1 },
            gate: lot.facing,
            seed: rng.next_u32() as i32,
        };
        streets::pave(&mut t.cells, t.side, &lot.lane, 2, 0);
        farm.build(t, crop);
        holdings.push((farm, site));
        if holdings.len() == 2 || sites.len() < 4 {
            break;
        }
    }
    // Lay out the main holdings before parceling the remaining slopes.
    if matches!(t.pass, crate::decoration::Pass::Current) {
        for (farm, site) in holdings {
            gardens::extend(t, &farm, site);
        }
    }
}

// Check the actual productive land on both sides of the cart track.
// Penalise exposed sand and give a well watered valley an advantage.
fn farmland(t: &Terrain, p: IVec2, face: IVec2) -> Option<i32> {
    let mut cost = 0;
    let across = face.perp().abs();
    let span = across * 11 + face.abs() * 10;
    if t.pass.streets() {
        // Prefer a walk across the hill to a straight run downhill.
        // Compare several cross sections so a hollow counts as relief.
        for offset in [-6, 0, 6] {
            let q = p + face * offset;
            let h = |x| t.h[index(q + across * x, t.side)];
            cost += (((h(0) - h(-7)).abs() + (h(0) - h(7)).abs()) * 8.) as i32;
        }
    }
    let mut dry = 0;
    let mut low = f32::MAX;
    let mut high = f32::MIN;
    for d in square(2) {
        let i = index(p + d * span / 2, t.side);
        let h = t.h[i];
        low = low.min(h);
        high = high.max(h);
        if t.coast[i] < 2 || t.cells[i][0] == 18 {
            return None;
        }
        if t.cells[i][0] == 0 {
            dry += 1;
        }
        cost -=
            i32::from(t.pool[i] <= 9) * 9 + i32::from((-0.10..0.39).contains(&t.moisture[i])) * 5;
    }
    let rise = high - low;
    (dry >= 11 && rise < 18.).then_some(cost + (rise * 18.) as i32)
}

fn crop_for(t: &Terrain, site: &Site, p: IVec2, rng: &mut Rng) -> Crop {
    let i = index(p, t.side);
    let bank = square(1)
        .map(|d| t.pool[index(p + d * 8, t.side)])
        .min()
        .unwrap();
    let level = square(1).all(|d| (t.h[index(p + d * 8, t.side)] - t.h[i]).abs() < 6.);
    // The cell's elevation is measured above the ocean. Upland paddies
    // can store rain on a level bench just as well as a low valley can.
    let supplied = if t.pass.streets() {
        t.climate.wet >= 0.58 || bank <= 6
    } else {
        (t.climate.wet > 0.63 || bank <= 7) && t.h[i] < 22.
    };
    if t.climate.band < 2 && supplied && level && (t.climate.band == 0 || rng.unit() < 0.68) {
        Crop::Paddy
    } else if t.climate.band != 0 && matches!(site.name, "fruit_press" | "orchard_row") {
        if site.name == "fruit_press" && t.climate.wet < 0.65 {
            Crop::Vineyard
        } else {
            Crop::Orchard
        }
    } else if t.climate.band > 0 && t.climate.wet < 0.60 && rng.unit() < 0.61 {
        Crop::Vineyard
    } else if t.climate.band != 0 && rng.unit() < 0.34 {
        Crop::Orchard
    } else {
        Crop::Grain
    }
}

struct Farm {
    center: IVec2,
    across: IVec2,
    gate: IVec2,
    seed: i32,
}

impl Farm {
    fn at(&self, t: &Terrain, x: i32, y: i32) -> usize {
        debug_assert!(x.abs() < HALF.x && y.abs() <= HALF.y);
        index(self.center + self.across * x + self.gate * y, t.side)
    }
    fn prop(&self, t: &mut Terrain, x: i32, y: i32, fixture: u8) {
        let i = self.at(t, x, y);
        let c = &mut t.cells[i];
        debug_assert!(
            c[0] != 1 && c[1] == 255 && c[3..7] == [255; 4] && c[7] == 0 && c[8] <= 1,
            "intrusion at {x}, {y} by {fixture}"
        );
        c[8] = fixture;
    }
    fn build(&self, t: &mut Terrain, crop: Crop) {
        // Leave the corners wild. Slightly uneven headlands on the left
        // taper to a narrower service yard by the gate.
        for y in -10..=9i32 {
            for x in -11..=11i32 {
                if x.abs() + y.abs() > 17 + (hash(x, y, self.seed) % 3) as i32 {
                    continue;
                }
                let i = self.at(t, x, y);
                t.cells[i][8] = 1;
            }
        }
        // A path starts at the village gate and ends beside the work.
        let bend = 7 + self.seed.rem_euclid(3);
        let track = 2 + i32::from(self.seed & 4 == 0);
        for y in (-7 + (self.seed & 3))..=HALF.y {
            for x in (if y < bend { track } else { 0 })..=(if y <= bend { track } else { 0 }) {
                let i = self.at(t, x, y);
                t.cells[i][1] = 2;
            }
        }
        // A fence returns along one side of some holdings. Keep the
        // full width of the cart entrance, including a turn at the gate.
        if self.seed & 8 == 0 {
            for x in -11..=-3 {
                let i = self.at(t, x, 10);
                t.cells[i][3] = 8;
            }
            for y in 6..10 {
                let i = self.at(t, -11, y);
                t.cells[i][3] = 8;
            }
        }
        // A turn-in on the cart road shelters tools and produce by the
        // gate. The far corner is left open on small, unfenced holdings.
        if crop != Crop::Orchard && self.seed & 48 != 0 {
            for x in -5..=track {
                let i = self.at(t, x, 7);
                t.cells[i][1] = 2;
            }
            let shelter = match self.seed & 48 {
                16 => 95, // barrow
                32 => 24, // cart
                _ => 26,  // thatch
            };
            self.prop(t, -7, 7, shelter);
            self.prop(t, -4, 9, if crop == Crop::Vineyard { 2 } else { 16 });
        }
        match crop {
            Crop::Paddy => self.paddy(t),
            Crop::Orchard => self.orchard(t),
            Crop::Vineyard => self.vineyard(t),
            Crop::Grain => self.terraces(t),
        }
        // The crossing goes to the work surface, leaving a free step
        // between a press or the millstone and the last wheel rut.
        let (work_x, work_y) = match crop {
            Crop::Paddy => (7, 2),
            Crop::Orchard => (6, 2),
            Crop::Vineyard => (8, 4),
            Crop::Grain => (6, 3),
        };
        for x in track + 1..work_x {
            let i = self.at(t, x, work_y);
            t.cells[i][1] = 2;
        }
        // A few groups of clay jars, cut straw and tools stand on the
        // leeward margin, not on top of the forming crops.
        match crop {
            Crop::Paddy => self.prop(t, 9, 2, 3),
            Crop::Orchard if self.seed & 4 == 0 => self.prop(t, 8, 6, 3),
            Crop::Grain if self.seed & 4 != 0 => self.prop(t, 10, 5, 5),
            _ => {}
        }
    }

    fn paddy(&self, t: &mut Terrain) {
        // A sluice feeds three flooded beds through a shared header
        // channel. Leave earthen banks between beds and along the lane.
        let fall = if t.h[self.at(t, -2, 6)] > t.h[self.at(t, -2, -7)] {
            -1
        } else {
            1
        };
        for y in -8..=5 {
            let i = self.at(t, -1, y);
            t.flood(i, 0.36, 1);
        }
        // On a flat bench two wide pools suffice. Stepped land keeps
        // shorter beds and a dry strip between each pair of banks.
        let level = (t.h[self.at(t, -6, -7)] - t.h[self.at(t, -6, 5)]).abs() < 2.;
        let beds: &[(i32, i32)] = if t.pass.streets() && level {
            &[(-8, 6), (-1, 7)]
        } else if self.seed & 2 == 0 {
            &[(-8, 5), (-2, 3), (2, 4)]
        } else {
            &[(-8, 3), (-4, 4), (1, 5)]
        };
        for (j, &(y, depth)) in beds.iter().enumerate() {
            let length = 6 + (hash(7, y, self.seed) % 4) as i32;
            for dy in 0..depth {
                let mut trim = i32::from(dy == 0 || dy == depth - 1) + i32::from(dy == 0 && j == 0);
                if t.pass.streets() && depth >= 4 {
                    trim += i32::from((dy < depth / 2) == (fall > 0));
                }
                for x in 2..=length + 1 - trim {
                    let i = self.at(t, -x, y + dy);
                    let tuft = (dy + depth) % 2 == 1
                        && (x + (j as i32 & 1)) % 2 == 0
                        && !hash(x, dy + y, self.seed).is_multiple_of(8);
                    t.flood(i, 0.16, if tuft { RICE } else { 1 });
                }
            }
        }
        if t.pass.streets() {
            // The holding pool sits at the high end of the common channel.
            // Its intake, gate and flooded beds share the same water cells.
            let top = if fall > 0 { -9 } else { 6 };
            for x in -4..=0 {
                let i = self.at(t, x, top);
                t.flood(i, 0.64, 1);
            }
            let head = if fall > 0 { -6 } else { 1 };
            self.prop(t, head, top, 85);
        }
        self.prop(t, 0, -1 - 6 * fall, SLUICE);
        self.prop(t, 0, -1, 89); // pail
        // A dry seedbed and a few baskets of harvested grain on the
        // higher side of the bank.
        for y in -7..=-4 {
            let trim = i32::from(y == -7 || y == -4);
            self.row(
                t,
                y,
                5 + trim,
                10 - trim,
                if y == -6 || y == -5 { 16 } else { 255 },
            );
        }
        self.prop(t, 5, 0, 41);
        self.prop(t, 8, 0, 41);
        self.prop(t, 5, 4, 5);
        self.prop(t, 8, 4, 10);
        self.prop(t, 6, 7, 80);
    }

    fn orchard(&self, t: &mut Terrain) {
        // Two cultivars share a staggered planting. A lateral flume
        // stops short of the cart path and the press.
        let irrigated = if t.pass.streets() {
            let inlet = self.at(t, -9, 0);
            let lift = (t.h[inlet] - t.h[self.at(t, 0, 0)]).abs();
            (t.climate.wet > 0.56 || t.pool[inlet] < 8) && lift < 4.
        } else {
            t.h[self.at(t, -4, 0)] < 22.
        };
        if irrigated {
            for x in -9..=0 {
                let i = self.at(t, x, 0);
                t.flood(i, 0.32, 1);
            }
            for (x, y) in [(-8, -1), (-8, -2), (-6, 1), (-2, -1)] {
                let i = self.at(t, x, y);
                t.flood(i, 0.24, 1);
            }
            self.prop(t, 0, -1, SLUICE);
        } else {
            // On the ridges the water goes into barrels by the hand pump.
            self.prop(t, -8, 0, 76);
            self.prop(t, -1, -1, 89);
        }
        self.prop(t, -10, 0, 85);
        for (j, y) in [-8, -4, 3, 7].into_iter().enumerate() {
            let fruit = if (j as i32 + (self.seed & 1)) % 3 == 1 {
                PEAR
            } else {
                APPLE
            };
            for x in [-9, -5, -1] {
                if (y == 7 && x == -1) || hash(x, y, self.seed).is_multiple_of(9) {
                    continue;
                }
                let offset = if t.pass.streets() && self.seed & 4 != 0 {
                    (self.seed >> (6 + j)) & 1
                } else {
                    j as i32 & 1
                };
                self.prop(t, x + offset, y, fruit);
            }
        }
        for y in [-7, -3] {
            for x in [5, 9] {
                self.prop(t, x, y, if self.seed & 2 == 0 { PEAR } else { APPLE });
            }
        }
        self.prop(t, 6, 2, 104);
        self.prop(t, 9, 3, FRUIT_CRATE);
        self.prop(t, 5, 6, 77);
        self.prop(t, -4, 1, 10);
        if t.pass.streets() && self.seed & 8 != 0 {
            // A short return of fencing protects the older trees.
            for x in -11..=-3 {
                let i = self.at(t, x, -10);
                t.cells[i][3] = 8;
            }
            for y in -9..=-6 {
                let i = self.at(t, -11, y);
                t.cells[i][3] = 8;
            }
        }
    }

    fn vineyard(&self, t: &mut Terrain) {
        // Follow the side of a hill in short, uneven lines. Leave a
        // break at the head of each row for workers turning with baskets.
        for (j, y) in [-8, -4, 0, 4].into_iter().enumerate() {
            let y = y + i32::from(j > 1 && self.seed & 1 == 0);
            let x = -10 + (hash(1, y, self.seed) % 3) as i32;
            let long = t.pass.streets() && x == -10 && hash(-3, y, self.seed) & 1 == 0;
            let last = if long { 3 } else { 2 };
            self.row(t, y, x, x + 3 * last + 1, 255);
            for c in 0..=last {
                if c == 1 && hash(x, y, self.seed).is_multiple_of(7) {
                    continue;
                }
                self.prop(t, x + 3 * c, y, VINE);
            }
        }
        for y in [-6, -2] {
            self.row(t, y, 5, 9, 255);
            self.prop(t, 5, y, VINE);
            self.prop(t, 8, y, VINE);
        }
        self.prop(t, 5, 3, 104);
        self.prop(t, 8, 4, 76);
        self.prop(t, 5, 6, 2);
        self.prop(t, -2, 6, 10);
    }

    fn row(&self, t: &mut Terrain, y: i32, start: i32, last: i32, stage: u8) {
        for x in start..=last {
            let i = self.at(t, x, y);
            t.cells[i][2] = 15;
            t.cells[i][5] = stage;
            t.cells[i][8] = 1;
        }
    }

    fn terraces(&self, t: &mut Terrain) {
        let rise = t.h[self.at(t, -7, 5)] - t.h[self.at(t, -7, -7)];
        let across = t.h[self.at(t, -1, -2)] - t.h[self.at(t, -10, -2)];
        let shift = if rise < 0. { 1 } else { -1 };
        // A tread can turn twice along the contour. Use the same breaks
        // on every bench so the grassy headlands stay connected.
        let bend = if across.abs() < 0.85 {
            0
        } else {
            shift * across.signum() as i32
        };
        let corner = -5 + self.seed.rem_euclid(3) - 1;
        let banks: &[(i32, i32)] = match self.seed.rem_euclid(3) {
            0 => &[(-9, 5), (-2, 6)],
            1 => &[(-9, 3), (-5, 5), (2, 3)],
            _ => &[(-8, 4), (-2, 3), (2, 4)],
        };
        for (j, &(y, depth)) in banks.iter().enumerate() {
            let x = -9 + (j as i32 - 1) * shift;
            let end = -((hash(1, y, self.seed) % 3) as i32);
            let height = t.h[self.at(t, (x + end) / 2, y + depth / 2)];
            // Level the tread, preserving the original rise in between.
            // A break at one end of each furrow leaves room to turn.
            for dy in 0..depth {
                let left = x + i32::from(dy == 0 || dy == depth - 1) + i32::from(dy > 2 && x < -8);
                let right = end - i32::from(dy == depth - 1);
                for col in left..=right {
                    let step = ((col - corner) / 3).clamp(-1, 1);
                    let row = y + dy + bend * step;
                    let i = self.at(t, col, row);
                    t.h.to_mut()[i] = height;
                    let c = &mut t.cells[i];
                    c[2] = 15;
                    c[8] = 1;
                    if j == 0 && self.seed & 4 == 0 {
                        if dy % 2 == 1 && (col - left) % 2 == 0 {
                            c[8] = BARLEY;
                        }
                    } else if dy % 2 == 1 || depth == 3 && dy == 2 {
                        c[5] = if j == 1 { 16 } else { 17 };
                    }
                }
            }
        }
        let barley = if self.seed & 16 == 0 {
            [-7, -5, -3]
        } else {
            [-7, -5, -1]
        };
        for (j, y) in barley.into_iter().enumerate() {
            let start = 5 + (self.seed & 1);
            let n = if j == 2 || j == 0 && self.seed & 2 == 0 {
                2
            } else {
                3
            };
            let max = start + 2 * (n - 1);
            self.row(t, y, start, max, 255);
            if j < 2 && barley[j + 1] == y + 2 {
                self.row(t, y + 1, start, max, 255);
            }
            for k in 0..n {
                self.prop(t, start + 2 * k, y, BARLEY);
            }
        }
        self.prop(t, 6, 3, 29);
        self.prop(t, 9, 3, 5);
        self.prop(t, 5, 6, 10);
    }
}

#[cfg(test)]
mod tests {
    use super::super::tests::plain;
    use super::*;

    #[test]
    fn headlands_remain_dry_and_paddies_share_a_single_channel() {
        for crop in [Crop::Paddy, Crop::Orchard, Crop::Vineyard, Crop::Grain] {
            for seed in -64..64 {
                for gate in SEAWARD {
                    for dx in [-1, 1] {
                        let dy = gate.element_sum();
                        let farm = Farm {
                            center: ivec2(64, 64),
                            across: gate.perp().abs() * dx,
                            gate,
                            seed,
                        };
                        let mut t = plain();
                        if crop == Crop::Orchard {
                            t.climate.wet = 0.75;
                        }
                        if crop == Crop::Paddy && seed % 3 == 0 {
                            let inlet = farm.at(&t, -2, 6);
                            let head = farm.at(&t, -6, -7);
                            t.h.to_mut()[inlet] = 7.;
                            t.h.to_mut()[head] = 8.;
                        }
                        if crop == Crop::Grain {
                            // Exercise both uphill directions, including the
                            // furrow nearest the turn-in on the cart road.
                            for y in -11..=11 {
                                for x in -11..=11 {
                                    let k = farm.at(&t, x, y);
                                    t.h.to_mut()[k] = 25. + (x * dy + y * dx) as f32;
                                }
                            }
                        }
                        farm.build(&mut t, crop);
                        let mut wet = 0;
                        let mut plants = 0;
                        let mut road = 0;
                        for (i, c) in t.cells.iter().enumerate() {
                            assert_eq!(c[0] == 1, t.h[i] <= 0.);
                            if c[1] != 255 {
                                road += 1;
                                assert!(t.h[i] > 0. && c[8] <= 1 && c[2..7] == [255; 5]);
                            }
                            if c[0] == 1 {
                                assert_eq!(c[1..7], [255; 6]);
                                assert!(matches!(c[8], 1 | RICE));
                                wet += 1;
                            }
                            if matches!(c[8], APPLE | PEAR | BARLEY | RICE | VINE) {
                                assert_eq!(c[7], 0);
                                assert_eq!(c[8] == RICE, c[0] == 1);
                                plants += 1;
                            }
                            if c[2] != 255 || c[5] != 255 {
                                assert_eq!(c[2], 15);
                                assert!(c[0] != 1);
                            }
                        }
                        assert!(plants >= 6 && road >= 16);
                        if matches!(crop, Crop::Paddy | Crop::Orchard) {
                            let first = t.cells.iter().position(|c| c[0] == 1).unwrap();
                            let mut queue = vec![first];
                            t.cells[first][0] = 0;
                            let mut count = 0;
                            while let Some(i) = queue.pop() {
                                count += 1;
                                for j in neighbors(i, t.side) {
                                    if t.cells[j][0] == 1 {
                                        t.cells[j][0] = 0;
                                        queue.push(j);
                                    }
                                }
                            }
                            assert_eq!(count, wet);
                        } else {
                            assert_eq!(wet, 0);
                        }
                    }
                }
            }
        }
    }

    #[test]
    fn climate_and_land_use_limit_farming() {
        let mut t = plain();
        let mut site = Site {
            name: "bakehouse",
            kind: "camp",
            turns: 0,
            origin: ivec2(48, 52),
            size: ivec2(21, 18),
            landing: None,
        };
        let before = t.cells.clone();
        plant(&mut t, std::slice::from_ref(&site));
        assert_eq!(t.cells, before);
        site.kind = "village";
        t.climate.band = 3;
        plant(&mut t, std::slice::from_ref(&site));
        assert_eq!(t.cells, before);
        t.climate.band = 0;
        t.climate.wet = 0.86;
        let p = ivec2(65, 64);
        let mut rng = Rng::new(1);
        assert_eq!(crop_for(&t, &site, p, &mut rng), Crop::Paddy);
        t.h.to_mut().fill(150.);
        assert_eq!(crop_for(&t, &site, p, &mut rng), Crop::Paddy);
        t.pass = crate::decoration::Pass::Regional;
        assert_ne!(crop_for(&t, &site, p, &mut rng), Crop::Paddy);
        t.pass = crate::decoration::Pass::Current;
        t.coast[index(p, t.side)] = 0;
        assert_eq!(farmland(&t, p, IVec2::Y), None);
        t.climate.band = 2;
        for _ in 0..16 {
            assert_ne!(crop_for(&t, &site, p, &mut rng), Crop::Paddy);
        }
    }
}
