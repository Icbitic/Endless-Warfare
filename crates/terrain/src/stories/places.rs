//! Small outdoor compositions. All coordinates are in 16-pixel game cells,
//! relative to the centre of a fitted patch. Fixture numbers are the stable
//! SettlementArt wire IDs. No new simulation tiles or animated actors.
use super::{History, Patch, index, square};
use glam::IVec2;

const ADIT: u8 = 226;
const ORE_CART: u8 = 227;
const COPPER: u8 = 228;
const APPLE: u8 = 229;
const PEAR: u8 = 230;
const SLUICE: u8 = 231;
const SHRINE: u8 = 232;
const WINDTHROW: u8 = 233;
const SCALES: u8 = 234;
const QUARRY: u8 = 235;
const HOT_SPRING: u8 = 236;
const SPIRES: u8 = 237;
const OLD_GROWTH: u8 = 238;
const SNAG: u8 = 239;
const BEACON: u8 = 240;
const GUARDIAN: u8 = 241;
const AWNING: u8 = 242;
const FRUIT_BOX: u8 = 243;
const CHUTE: u8 = 244;
const WHEEL: u8 = 245;
const VINE: u8 = 246;
const MILL: u8 = 247;
const SULPHUR: u8 = 248;
const GATE: u8 = 249;
const ROOT: u8 = 250;
const AWNING_RUIN: u8 = 251;
const HOIST: u8 = 252;

const BASALT: u8 = 58;
const SPRING: u8 = 123;
const TRAVERTINE: u8 = 208;
const MUDPOT: u8 = 209;
const LAVA: u8 = 213;

#[derive(PartialEq)]
enum Building {
    Smithy,
    Watch,
    Store,
    Exchange,
}

impl History {
    // Trade some of the usual rocks and plants for clues, keeping the same
    // spacing and total number of details. No piers on uninhabited shores.
    pub(crate) fn outcrop(self, t: &super::Terrain, i: usize, kind: u8) -> u8 {
        use History::*;
        let p = super::xy(i, t.side);
        let roll = super::hash(p.x, p.y, t.island.seed);
        let choose = |a, b| if roll & 1 == 0 { a } else { b };
        let shore = t.coast[i] <= 3;
        let woods = t.climate.band < 3;
        match self {
            Wild if kind == 62 => 56,
            Caldera if kind == 62 => BASALT,
            Storm if shore && !roll.is_multiple_of(3) => choose(61, 55),
            _ if roll % 5 >= 2 => kind,
            Mine if t.h[i] > 14. => choose(COPPER, 212),
            Storm if woods && t.coast[i] < 10 => choose(SNAG, WINDTHROW),
            Caldera if t.h[i] > 18. => choose(SPIRES, LAVA),
            Caldera if shore => BASALT,
            Orchard if !shore && t.moisture[i] > 0. => choose(PEAR, VINE),
            Wild if woods && !shore && t.moisture[i] >= 0. => choose(ROOT, OLD_GROWTH),
            Sanctuary if !shore && t.h[i] > 16. => choose(35, 124),
            Port if shore => choose(65, 59),
            _ => kind,
        }
    }
}

impl Patch<'_, '_> {
    // The quarry's flooded sump sits below two cut benches. The adit faces
    // the cart track. A broken workshop still has a hearth and anvil.
    pub(super) fn mine(&mut self) {
        self.clearing(0, 0, 11, 10);
        for d in square(6) {
            let (x, y) = (d.x - 3, d.y - 1);
            let rim = ((d.x as f32 + d.y as f32 * if self.seed & 2 == 0 { 0.18 } else { -0.3 })
                * 0.18)
                .powi(2)
                + (d.y as f32 * 0.225).powi(2)
                + (self.draw(x, y) % 11) as f32 * 0.022;
            if rim > 1.08 {
                continue;
            }
            if rim < 0.29 {
                self.water(x, y, 0.65 + (0.29 - rim) * 5., true);
            } else {
                let i = index(self.at(x, y), self.terrain.side);
                let z = &mut self.terrain.h.to_mut()[i];
                *z = (*z - if rim < 0.68 { 5. } else { 2. }).max(0.7);
                self.cell(x, y)[0] = if rim < 0.54 { 13 } else { 0 };
            }
        }
        let bench = if self.seed & 2 == 0 { -6 } else { -7 };
        self.prop(-6, bench, QUARRY);
        self.prop(-2, bench, COPPER);
        self.prop(-8, -2, 212);
        self.prop(-7, 4, CHUTE);
        self.prop(-4, 3, if self.seed & 4 == 0 { COPPER } else { 212 });
        self.prop(2, -6, ADIT);
        for y in -5..=8 {
            self.cell(2, y)[1] = 2;
        }
        for x in 3..=7 {
            self.cell(x, 8)[1] = 2;
        }
        self.prop(2, -2 + self.seed.rem_euclid(4), ORE_CART);
        self.prop(6, -5, 75);
        self.prop(7, -1, if self.seed & 8 == 0 { 212 } else { 78 });
        self.prop(9, -4, 93);
        self.prop(-2, 4, 27);
        self.prop(0, 6, 115);
        self.shell(7, 5, Building::Smithy);
    }

    // A broken diversion gate, header pond and narrow furrows. Missing fruit
    // trees, short rows and an incomplete fence break the old planting grid.
    pub(super) fn orchard(&mut self) {
        self.clearing(0, 0, 12, 11);
        self.pond(0, -7, 3, 2, false);
        let reach = 5 + self.seed.rem_euclid(4);
        for y in -6..=8 {
            self.water(0, y, 0.7, true);
            if y == -2 || y == 5 {
                for x in 1..=reach {
                    self.water(x, y, 0.44, true);
                }
            }
        }
        self.prop(-1, -4, SLUICE);
        // Seat the axle on the last dry ledge. The paddles overhang the pond.
        let wheel = (1..=4).find(|&x| self.cell(x, -6)[0] != 1).unwrap();
        self.prop(wheel, -6, WHEEL);
        for row in 0..4 {
            for col in 0..3 {
                let x = -10 + col * 4;
                let y = -7 + row * 5;
                let roll = self.draw(x, y);
                if col == 2 && row < 2 || (row + col) % 3 != 0 && roll.is_multiple_of(4) {
                    continue;
                }
                let species = if row == self.seed.rem_euclid(3) && col == 0 {
                    VINE
                } else if self.terrain.climate.band == 0 && roll.is_multiple_of(3) {
                    42
                } else if (row + 2 * col + self.seed.rem_euclid(3)) % 3 == 0 {
                    PEAR
                } else {
                    APPLE
                };
                let drift = if roll.is_multiple_of(7) { 1 } else { 0 };
                self.prop(x, y + drift, species);
            }
        }
        // A few raised beds survive. The last furrows are being reclaimed.
        for (i, y) in [-4, 1, 7].into_iter().enumerate() {
            let x = 3 + (self.draw(i as i32, y) % (if i == 1 { 2 } else { 3 })) as i32;
            self.prop(x, y, 40);
            self.prop(x + 2, y, 43);
            if i == 1 {
                self.prop(x + 4, y, 40);
            }
        }
        let end = 5 + self.seed.rem_euclid(4);
        for x in 3..=end {
            for y in 2..=3 {
                if (x == 3 || x == end) && self.draw(x, y).is_multiple_of(3) {
                    continue;
                }
                let c = self.cell(x, y);
                c[2] = 15;
                if y == 3 {
                    c[5] = if x % 2 == 0 { 17 } else { 16 };
                }
                c[8] = 0;
            }
        }
        for y in -6..=8 {
            if !matches!(y, -3 | 0 | 1 | 5) {
                self.cell(10, y)[3] = 8;
            }
        }
        for x in 5..=10 {
            if x != 7 {
                self.cell(x, 10)[3] = 8;
            }
        }
        self.prop(6, -7, 104);
        self.prop(9, -7, FRUIT_BOX);
        self.prop(-2, -1, VINE);
        self.prop(1, 4, 89);
        self.prop(-8, 1, 10);
        self.prop(-5, -4, 77);
        self.prop(-6, 6, 223);
        self.prop(9, 4, 44);
    }

    pub(super) fn storm(&mut self) {
        self.clearing(0, 0, 8, 7);
        self.shell(4, -3, Building::Watch);
        self.prop(-4, -4, if self.seed & 4 == 0 { MILL } else { BEACON });
        self.prop(-1, 0, WINDTHROW);
        self.prop(-5, 3, SNAG);
        self.prop(4, 4, 27);
        self.prop(1, 6, if self.seed & 2 == 0 { 34 } else { 61 });
        self.prop(-6, -1, 116);
        if self.terrain.climate.forest >= 0.2 {
            for (x, y) in [(-1, -6), (7, 2), (-4, 6)] {
                if self.draw(x, y).is_multiple_of(2) {
                    self.prop(x, y, 61);
                }
            }
        }
    }

    pub(super) fn caldera(&mut self) {
        self.clearing(0, 0, 10, 8);
        self.pond(1, 1, 4 + (self.seed & 1), 3, true);
        self.prop(-6, -1, SPIRES);
        self.prop(-3, -5, LAVA);
        self.prop(-5, 2, SULPHUR);
        self.prop(1, -6, BASALT);
        self.prop(6, -4, 212);
        self.prop(7, 0, MUDPOT);
        self.prop(-5, 4, HOT_SPRING);
        self.prop(5, 5, if self.seed & 2 == 0 { TRAVERTINE } else { 212 });
        self.grove(-2, 8);
        self.grove(5, 8);
    }

    pub(super) fn sanctuary(&mut self) {
        self.clearing(0, 0, 9, 9);
        for y in -6..=2 {
            for x in -6i32..=6 {
                let roll = self.draw(x, y);
                if (y == -6 || x.abs() == 6 && y <= 0) && !roll.is_multiple_of(6) {
                    self.cell(x, y)[4] = 9;
                    self.cell(x, y)[7] = 6;
                } else if x.abs() + (y + 3).abs() <= 2 && y <= -2 {
                    let c = self.cell(x, y);
                    c[2] = if roll.is_multiple_of(3) { 6 } else { 5 };
                }
            }
        }
        for y in -1..=9 {
            if y != 6 && y != 8 {
                self.cell(0, y)[1] = 3;
            }
        }
        self.grove(1, -9);
        self.grove(-6, 6);
        self.grove(7, 4);
        self.prop(0, -3, SHRINE);
        self.prop(-3, -1, 90);
        self.prop(3, -1, 90);
        self.prop(-4, 2, GUARDIAN);
        self.prop(4, 2, if self.seed & 2 == 0 { 9 } else { 8 });
        self.prop(0, 4, GATE);
        self.prop(-3, 7, 124);
        self.prop(6, 6, 49);
    }

    pub(super) fn wetland(&mut self) {
        self.clearing(0, 0, 7, 6);
        self.pond(1, 0, 5, 4, false);
        if self.terrain.climate.band < 3 {
            self.prop(-3, -5, OLD_GROWTH);
            self.prop(7, 3, if self.seed & 4 == 0 { OLD_GROWTH } else { 223 });
        } else {
            self.prop(
                -3,
                -5,
                if self.terrain.climate.band == 3 {
                    225
                } else {
                    215
                },
            );
        }
        self.prop(-6, 0, SPRING);
        self.prop(
            -3,
            5,
            if self.terrain.climate.band < 3 {
                ROOT
            } else {
                214
            },
        );
        self.prop(
            6,
            -4,
            if self.terrain.climate.band == 0 {
                218
            } else {
                214
            },
        );
        self.grove(-6, -7);
        self.grove(4, 7);
        self.grove(-6, 8);
        self.grove(4, -8);
        self.grove(-7, -2);
    }

    pub(super) fn market(&mut self) -> [IVec2; 3] {
        self.clearing(0, 0, 12, 10);
        if self.terrain.pass.streets()
            && self.terrain.island.traditions[0] != 0
            && !self.draw(0, 0).is_multiple_of(6)
        {
            return crate::traditions::market(self.terrain, self.center, self.sign, self.seed);
        }
        let offset = (self.seed & 3).min(2);
        self.shell(-6, -5 - offset, Building::Store);
        self.shell(6, -5, Building::Exchange);
        for y in -1..=10 {
            if !(0..=4).contains(&y) {
                self.cell(0, y)[1] = 3;
            }
        }
        // An old weighing court. Erosion works in from the corners, leaving
        // a continuous passage across the flagstones to the loading yard.
        for x in -3i32..=2 {
            for y in 0i32..=4 {
                let radius = x.abs() + (y - 2).abs();
                let roll = self.draw(x, y);
                if radius <= 3 || (radius == 4 && roll.is_multiple_of(3)) {
                    let c = self.cell(x, y);
                    c[2] = if roll.is_multiple_of(4) { 6 } else { 5 };
                    c[7] = 6;
                    c[8] = 0;
                }
            }
        }
        self.cell(6, -2)[1] = 3;
        for y in -2 - offset..=-2 {
            self.cell(-6, y)[1] = 3;
        }
        for x in -10i32..=10 {
            self.cell(x, -1)[1] = 3;
            if (-9..=8).contains(&x) {
                self.cell(x, 6)[1] = 2;
            }
            if x == -9 {
                for y in 0..6 {
                    self.cell(x, y)[1] = 2;
                }
            }
        }
        self.prop(
            -6,
            2,
            if self.seed & 8 == 0 {
                AWNING
            } else {
                AWNING_RUIN
            },
        );
        self.prop(-5, 4, 59);
        self.cell(-1, 2)[7] = 0;
        self.prop(-1, 2, SCALES);
        self.prop(4, 2, if self.draw(4, 2) & 1 == 0 { 99 } else { 101 });
        self.prop(7, 2, 76);
        self.prop(4, 4, if self.seed & 4 == 0 { 3 } else { 16 });
        self.prop(0, -5, 114);
        self.prop(-6, 8, 24);
        self.prop(-3, 8, 16);
        self.prop(4, 8, HOIST);
        self.prop(8, 8, 88);
        [self.at(-10, -1), self.at(10, -1), self.at(0, 10)]
    }

    // Broken shells have no closed roof or working stove. The intact store
    // keeps its sill and loading door. The old exchange lost an outer corner.
    fn shell(&mut self, cx: i32, cy: i32, building: Building) {
        use Building::*;
        let warehouse = matches!(building, Store | Exchange);
        let intact = building == Store;
        let width = if building == Exchange { 4 } else { 3 };
        for y in -3..=2 {
            for x in -width..=width {
                let edge = x == -width || x == width || y == -3 || y == 2;
                let gap = y == 2 && x == 0;
                let roll = self.draw(cx + x, cy + y);
                if building == Exchange && x >= 2 && x + y >= 4 + (roll & 1) as i32 {
                    continue;
                }
                if !warehouse
                    && (x > 0 && y >= 1 && roll % 4 != 1 || edge && roll.is_multiple_of(5))
                {
                    continue;
                }
                let c = self.cell(cx + x, cy + y);
                c[7] = match building {
                    Store => 2,
                    Watch => 5,
                    Smithy | Exchange => 6,
                };
                c[8] = 0;
                if edge && !gap {
                    c[4] = 9;
                    if intact && y == 2 && x.abs() == 1 {
                        c[8] = 198;
                    }
                } else {
                    c[2] = if intact || !roll.is_multiple_of(3) {
                        5
                    } else {
                        6
                    };
                    if gap && intact {
                        c[8] = 196;
                    }
                }
                if intact {
                    c[6] = 19;
                }
            }
        }
        let goods = match building {
            Exchange => [180, 178, 195], // writing desk, chest, fallen timber
            Store => [183, 185, 182],    // box, keg, sack
            Watch => [192, 186, 195],    // tackle, wood and debris
            Smithy => [188, 200, 195],   // anvil and cold hearth
        };
        for ((x, y), id) in [(-2, -2), (1, -2), (-1, 0)].into_iter().zip(goods) {
            self.cell(cx + x, cy + y)[8] = id;
        }
        if warehouse {
            // Keep the central aisle and both approaches to the door open.
            let stack = if building == Exchange {
                [183, 182, 184]
            } else {
                [190, 185, 183]
            };
            for ((x, y), id) in [(2, -2), (2, -1), (-2, 0)].into_iter().zip(stack) {
                self.cell(cx + x, cy + y)[8] = id;
            }
        }
    }

    fn pond(&mut self, x: i32, y: i32, a: i32, b: i32, hot: bool) {
        let skew = if self.seed & 1 == 0 { 0.23 } else { -0.33 };
        for j in -b - 1..=b + 1 {
            for i in -a - 1..=a + 1 {
                let dx = (i as f32 + j as f32 * skew) / a as f32;
                let dy = j as f32 / b as f32;
                let d = dx * dx + dy * dy + (self.draw(x + i, y + j) % 17) as f32 * 0.019;
                if d < 1.1 {
                    self.water(x + i, y + j, 0.55 + 1.65 * (1.1 - d), hot);
                } else if d < 1.6 {
                    self.cell(x + i, y + j)[0] = 13;
                }
            }
        }
    }
    fn grove(&mut self, x: i32, y: i32) {
        if self.terrain.climate.forest < 0.2 {
            return;
        }
        for (a, b) in [(x - 3, y), (x, y + 1), (x + 3, y - 1)] {
            let c = self.cell(a, b);
            if c[0] == 0 && c[8] <= 1 && c[1..7] == [255; 6] {
                c[5] = 10;
                c[8] = 0;
            }
        }
    }

    // Smaller echoes follow the terrain into a different part of the island.
    pub(super) fn trace(&mut self, story: History, k: usize) {
        use History::*;
        self.clearing(0, 0, 5, 4);
        // There is one main site. Outlying traces change with distance and
        // local conditions, so walking inland reveals the history in pieces.
        let first = k == 0;
        let side = self.draw(2, 4) & 1 == 0;
        match story {
            Mine if first || k % 3 == 1 => {
                self.prop(-2, -2, if first { ADIT } else { QUARRY });
                self.prop(2, -1, COPPER);
                self.prop(0, 2, if first { ORE_CART } else { CHUTE });
            }
            Mine => {
                self.prop(-2, 0, if side { 75 } else { ORE_CART });
                self.prop(1, 2, if side { 27 } else { 115 });
                self.prop(3, -2, 212);
            }
            Orchard if !first && k % 2 == 1 => {
                for x in -3..=3 {
                    if x != 0 {
                        self.cell(x, -2)[3] = 8;
                    }
                }
                self.prop(-2, 0, VINE);
                self.prop(1, 0, if side { VINE } else { 223 });
                self.prop(2, 3, FRUIT_BOX);
            }
            Orchard => {
                self.prop(-2, -1, APPLE);
                self.prop(2, 0, if side { PEAR } else { 223 });
                self.prop(-1, 3, if first { SLUICE } else { 77 });
            }
            Storm => {
                if k == 1 {
                    self.prop(-2, -2, if side { MILL } else { BEACON });
                    self.prop(2, 1, 27);
                } else {
                    self.prop(0, 0, WINDTHROW);
                    self.prop(3, 2, if side { 61 } else { 34 });
                    self.prop(-3, -2, SNAG);
                }
            }
            Caldera if k % 2 == 1 => {
                // Low wet pockets support growth below the exposed vents.
                self.grove(0, -2);
                self.grove(-1, 3);
                self.prop(2, 1, TRAVERTINE);
                self.prop(
                    -1,
                    0,
                    if self.terrain.climate.band == 0 {
                        217
                    } else {
                        214
                    },
                );
            }
            Caldera => {
                self.prop(-2, -1, if first || side { BASALT } else { SPIRES });
                self.prop(2, 2, if first { MUDPOT } else { SULPHUR });
            }
            Sanctuary => {
                self.prop(
                    -2,
                    -1,
                    if first {
                        SHRINE
                    } else if side {
                        35
                    } else {
                        124
                    },
                );
                self.prop(2, 1, if side { GUARDIAN } else { 69 });
                for y in 1..=3 {
                    self.cell(-2, y)[1] = 3;
                }
                self.grove(1, -4);
            }
            Wild => {
                let woody = self.terrain.climate.band < 3;
                self.prop(
                    0,
                    0,
                    if first || k == 1 {
                        SPRING
                    } else if woody {
                        ROOT
                    } else {
                        214
                    },
                );
                self.grove(0, -3);
                if woody {
                    self.prop(3, 2, if side { OLD_GROWTH } else { 125 });
                }
                self.grove(-2, 3);
            }
            Port => {
                self.prop(
                    0,
                    0,
                    if first {
                        SCALES
                    } else if side {
                        AWNING_RUIN
                    } else {
                        HOIST
                    },
                );
                self.prop(-3, 2, if side { 4 } else { 59 });
                self.prop(3, -2, if side { 88 } else { 24 });
            }
        }
    }
}
