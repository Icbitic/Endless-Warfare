use crate::random::hash;
use fastnoise_lite::{FastNoiseLite, FractalType, NoiseType};
use glam::{IVec2, Vec2};
pub fn smooth(a: f64, b: f64, x: f64) -> f64 {
    let t = ((x - a) / (b - a)).clamp(0., 1.);
    t * t * (3. - 2. * t)
}
pub(crate) fn mix(a: f64, b: f64, t: f64) -> f64 {
    a + (b - a) * t
}

pub struct Noise(FastNoiseLite);
impl Noise {
    pub fn new(seed: i32, span: f32, octaves: i32) -> Self {
        let mut n = FastNoiseLite::with_seed(seed);
        n.set_noise_type(Some(NoiseType::OpenSimplex2S));
        n.set_frequency(Some(1. / span));
        n.set_fractal_type(Some(FractalType::FBm));
        n.set_fractal_octaves(Some(octaves));
        Self(n)
    }
    #[inline]
    pub fn at(&self, p: Vec2) -> f32 {
        self.0.get_noise_2d(p.x, p.y)
    }
}
fn lattice<const SPAN: i32>(p: IVec2, seed: i32) -> f64 {
    // Old save bathymetry keeps its original period.
    let period = crate::region::CIRCUMFERENCE / 2 / SPAN;
    let node = |x: i32, y: i32| {
        (hash((x + period / 2).rem_euclid(period) - period / 2, y, seed) & 65535) as f64 / 65535.
    };
    let (x, y) = (p.x.div_euclid(SPAN), p.y.div_euclid(SPAN));
    let (tx, ty) = (
        smooth(0., SPAN as f64, (p.x - x * SPAN) as f64),
        smooth(0., SPAN as f64, (p.y - y * SPAN) as f64),
    );
    mix(
        mix(node(x, y), node(x + 1, y), tx),
        mix(node(x, y + 1), node(x + 1, y + 1), tx),
        ty,
    )
}
pub fn background(p: IVec2, seed: i32) -> f64 {
    let warp = Vec2::new(
        (lattice::<8192>(p, seed ^ 31) - 0.5) as f32,
        (lattice::<8192>(p, seed ^ 73) - 0.5) as f32,
    ) * 1800.;
    let q = p + warp.round().as_ivec2();
    let basin =
        850. + lattice::<16384>(p, seed ^ 101) * 800. + lattice::<4096>(p, seed ^ 211) * 240.;
    let ridge = (1. - (lattice::<4096>(q, seed ^ 307) - 0.5).abs() * 7.)
        .max(0.)
        .powi(2)
        * 420.;
    let trench = (1. - (lattice::<8192>(q, seed ^ 419) - 0.43).abs() * 18.)
        .max(0.)
        .powi(3)
        * 360.;
    -basin + ridge - trench + (lattice::<256>(p, seed ^ 521) - 0.5) * 28.
}
#[test]
fn reference_noise() {
    assert!((Noise::new(0, 100., 5).at(Vec2::new(445., -49.)) + 0.03126056).abs() < 1e-6);
}
