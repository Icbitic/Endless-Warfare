//! The same depth grid underlies chart soundings, offshore chunks and the
//! margins of the regional relief. Samples lie at the centres of chart bins.
use crate::{
    archipelago::{Layout, Ridges, wrap},
    noise::{Noise, background, mix, smooth},
    region::{CIRCUMFERENCE, HALF_HEIGHT, index, xy},
    runtime::{Layer, Runtime},
};
use glam::{IVec2, Vec2, ivec2};

const STEP: i32 = 1024;
const WIDTH: i32 = CIRCUMFERENCE / STEP;
const HEIGHT: i32 = 2 * HALF_HEIGHT / STEP;
const ORIGIN: IVec2 = ivec2(-CIRCUMFERENCE / 2 + STEP / 2, -HALF_HEIGHT + STEP / 2);

pub(crate) enum Seabed {
    Original(i32),
    Survey(Vec<f32>),
}

impl Seabed {
    pub fn new(
        seed: i32,
        layout: &Layout,
        original: bool,
        runtime: &Runtime,
        key: [u8; 32],
    ) -> Self {
        if original {
            return Self::Original(seed);
        }
        Self::Survey(
            runtime.heights(Layer::Bed, key, (WIDTH * HEIGHT) as usize, || {
                Self::generate(seed, layout, runtime)
            }),
        )
    }

    fn generate(seed: i32, layout: &Layout, runtime: &Runtime) -> Vec<f32> {
        let ridges = Ridges::new(seed);
        let basin = Noise::new(seed ^ 101, 61300., 3);
        let fault = Noise::new(seed ^ 307, 30900., 2);
        let shelf = Noise::new(seed ^ 803, 15800., 3);
        let rough = Noise::new(seed ^ 521, 7400., 2);
        let samples = runtime.rows(HEIGHT as usize, move |rows| {
            let range = rows.start * WIDTH as usize..rows.end * WIDTH as usize;
            range
                .map(|i| {
                    let p = (ORIGIN + xy(i, WIDTH) * STEP).as_vec2();
                    // Crossfade the periodic copies once near the date line.
                    let sample = |n: &Noise| {
                        let other = p.x - p.x.signum() * (WIDTH * STEP) as f32;
                        let a = n.at(p);
                        let seam = CIRCUMFERENCE as f32 / 2.;
                        if p.x.abs() < seam - 44000. {
                            return a;
                        }
                        let w = smooth((seam - 44000.) as f64, seam as f64, p.x.abs() as f64)
                            as f32
                            * 0.5;
                        a + (n.at(Vec2::new(other, p.y)) - a) * w
                    };
                    let ridge = (1.0 - 3.2 * sample(&fault).abs()).max(0.0);
                    let grain = sample(&rough);
                    let seam = ridges.sample(p).abs();
                    let bank = 1.0 - smooth(0.04, 0.52, seam as f64) as f32;
                    let z = (-1900.
                        + 830. * bank
                        + sample(&basin) * 630.
                        + ridge * ridge * 190.
                        + grain * 55.)
                        .min(-300.);
                    (z, sample(&shelf) * 0.53 + grain * 0.24)
                })
                .collect()
        });
        let (mut bed, relief): (Vec<_>, Vec<_>) = samples.into_iter().unzip();

        // Shelves follow the direction of the exposed ridges. Nearby
        // island groups can share a bank but isolated outliers stay steep.
        for p in layout.fields() {
            let axis = Vec2::from_angle(-p.bearing.unwrap_or(0.) as f32);
            let width = p.reach as f32;
            let stretch = match p.composition {
                4 | 5 => 1.7,
                8 => 1.05,
                _ => 1.3,
            };
            let links = layout
                .fields()
                .filter(|q| q.key != p.key && q.province == p.province)
                .map(|q| {
                    let offset = q.center - p.center;
                    ivec2(wrap(offset.x), offset.y).as_vec2()
                })
                .filter(|d| d.length_squared() < 26000. * 26000.)
                .collect::<Vec<_>>();
            let radius = ((width * 8.0).max(31000.) / STEP as f32).ceil() as i32;
            let center = (p.center - ORIGIN).div_euclid(IVec2::splat(STEP));
            for y in (center.y - radius).max(0)..=(center.y + radius).min(HEIGHT - 1) {
                for x in center.x - radius..=center.x + radius {
                    let q = ORIGIN + ivec2(x, y) * STEP;
                    let i = index(ivec2(x.rem_euclid(WIDTH), y), WIDTH);
                    let delta = (q - p.center).as_vec2();
                    let local = axis.rotate(delta);
                    let mut d = Vec2::new(local.x / stretch, local.y).length() / width;
                    for &link in &links {
                        // Each end supplies its own half of the saddle.
                        let t = (delta.dot(link) / link.length_squared()).clamp(0., 0.5);
                        let ridge = (delta - t * link).length() / width;
                        d = d.min(ridge + t * link.length() / 14600.);
                    }
                    let bank = -335.0 - d * (500.0 - p.scale as f32 * 140.) + relief[i] * 470.0;
                    bed[i] = bed[i].max(bank.min(-285.));
                }
            }
        }
        bed
    }

    // Only distant depth washes use these 10 m increments. Keep the full
    // resolution bed for every terrain sample and stay inside one wire frame.
    pub fn soundings(&self) -> Vec<u8> {
        let depth = |z: f32| (-z * (255. / 2560.)).round() as u8;
        match self {
            Self::Original(seed) => (0..(WIDTH * HEIGHT) as usize)
                .map(|i| depth(background(ORIGIN + xy(i, WIDTH) * STEP, *seed) as f32))
                .collect(),
            Self::Survey(s) => s.iter().map(|&z| depth(z)).collect(),
        }
    }

    pub fn at(&self, p: IVec2) -> f64 {
        match self {
            Self::Original(seed) => background(p, *seed),
            Self::Survey(s) => {
                let pos = p - ORIGIN;
                let cell = pos.div_euclid(IVec2::splat(STEP));
                let f = (pos - cell * STEP).as_dvec2() / STEP as f64;
                let row = |y: i32| {
                    let j = (y.clamp(0, HEIGHT - 1) * WIDTH) as usize;
                    let x = cell.x.rem_euclid(WIDTH) as usize;
                    mix(s[j + x] as f64, s[j + (x + 1) % WIDTH as usize] as f64, f.x)
                };
                mix(row(cell.y), row(cell.y + 1), f.y)
            }
        }
    }
}
