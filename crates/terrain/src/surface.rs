//! Monotone cubic interpolation avoids raising land between submerged nodes.
//! Keep addresses integral until after subtraction to retain shoreline precision.
use crate::{
    noise::{Noise, mix, smooth},
    region::{Region, STEP, index, inside},
    seabed::Seabed,
};
use glam::{IVec2, Vec2, ivec2, vec2};

type Curve = [f64; 4];
fn curve([a, b, c, d]: Curve) -> Curve {
    fn t(a: f64, b: f64) -> f64 {
        if a * b > 0. { 2. * a * b / (a + b) } else { 0. }
    }
    let span = c - b;
    let start = t(b - a, span);
    let end = t(span, d - c);
    [
        b,
        start,
        3. * span - 2. * start - end,
        start + end - 2. * span,
    ]
}
fn value([a, b, c, d]: Curve, t: f64) -> f64 {
    a + t * (b + t * (c + t * d))
}
fn slope([_, b, c, d]: Curve, t: f64) -> f64 {
    b + t * (2. * c + t * 3. * d)
}

#[derive(Copy, Clone)]
struct Patch {
    at: IVec2,
    rows: [Curve; 4],
    mixed: bool,
}

#[derive(Clone, Copy)]
pub struct Grid<'a> {
    pub center: IVec2,
    pub origin: IVec2,
    pub reach: i32,
    pub seed: i32,
    pub side: i32,
    pub heights: &'a [f32],
    pub features: &'a [i32],
}
impl<'a> From<&'a Region> for Grid<'a> {
    fn from(r: &'a Region) -> Self {
        Self {
            center: r.center,
            origin: r.origin,
            reach: r.reach,
            seed: r.seed,
            side: r.side,
            heights: &r.heights,
            features: &r.features,
        }
    }
}
pub struct Surface<'a> {
    region: Option<Grid<'a>>,
    seabed: &'a Seabed,
    detail: Noise,
    patches: [Option<Patch>; 16],
}
impl<'a> Surface<'a> {
    pub(crate) fn new(seabed: &'a Seabed, region: Option<&'a Region>) -> Self {
        let region = region.map(Grid::from);
        let detail = Noise::new(region.map_or(0, |r| r.seed) ^ 0x434f4153, 39., 2);
        Self {
            region,
            seabed,
            detail,
            patches: [None; 16],
        }
    }
    fn at(&self, p: IVec2) -> f64 {
        if let Some(r) = self.region {
            let local = (p - r.origin) / STEP;
            if inside(local, r.side)
                && (p - r.center).as_vec2().length_squared() < (r.reach * r.reach) as f32
            {
                return r.heights[index(local, r.side)] as f64;
            }
        }
        self.seabed.at(p)
    }
    /// Monotone interpolation between wholly submerged controls cannot
    /// create land. The 4x4 stencil also rules out coastal displacement.
    pub(crate) fn open_water(&self, lo: IVec2, hi: IVec2) -> bool {
        let start = lo.div_euclid(IVec2::splat(STEP)) - IVec2::ONE;
        let end = hi.div_euclid(IVec2::splat(STEP)) + IVec2::splat(2);
        (start.y..=end.y).all(|y| (start.x..=end.x).all(|x| self.at(ivec2(x, y) * STEP) < 0.))
    }
    fn patch(&mut self, q: IVec2) -> Patch {
        let slot = ((q.x & 3) + 4 * (q.y & 3)) as usize;
        if let Some(p) = self.patches[slot]
            && p.at == q
        {
            return p;
        }
        let mut pos = false;
        let mut neg = false;
        let rows = std::array::from_fn(|y| {
            curve(std::array::from_fn(|x| {
                let h = self.at((q + ivec2(x as i32 - 1, y as i32 - 1)) * STEP);
                pos |= h > 0.;
                neg |= h <= 0.;
                h
            }))
        });
        let patch = Patch {
            at: q,
            rows,
            mixed: pos && neg,
        };
        self.patches[slot] = Some(patch);
        patch
    }
    pub fn sample(&mut self, p: IVec2, complexity: f64) -> (f32, i32) {
        let mut q = p.div_euclid(IVec2::splat(STEP));
        let mut uv = (p - q * STEP).as_dvec2() / STEP as f64;
        let patch = self.patch(q);
        let col = curve(patch.rows.map(|r| value(r, uv.x)));
        let mut h = value(col, uv.y);
        let Some(r) = self.region else {
            return (h as f32, 0);
        };
        if patch.mixed && complexity > 0. {
            let dx = mix(slope(patch.rows[1], uv.x), slope(patch.rows[2], uv.x), uv.y);
            let grade = vec2((dx / 16.) as f32, (slope(col, uv.y) / 16.) as f32).length() as f64;
            let dist = h.abs() / grade.max(0.7);
            if dist < 22. {
                let v = (p - r.center).as_vec2();
                let n = |v: Vec2| self.detail.at(v);
                let a = vec2(n(v), n(v + vec2(371., -817.)));
                let b = vec2(
                    n(v * 2.6 + vec2(113., -59.)),
                    n(v * 2.6 + vec2(-257., 197.)),
                );
                let offset =
                    (a * 0.7 + b * 0.3) * (12. * complexity * (1. - smooth(10., 22., dist))) as f32;
                uv += offset.as_dvec2() / 16.;
                q += uv.floor().as_ivec2();
                uv -= uv.floor();
                h = value(curve(self.patch(q).rows.map(|row| value(row, uv.x))), uv.y);
            }
        }
        let mut best = 0.;
        let mut feature = 0;
        let origin = q - r.origin / STEP;
        if h > -1. && inside(origin, r.side - 1) {
            for y in 0..2 {
                for x in 0..2 {
                    let i = index(origin + ivec2(x, y), r.side);
                    let w = if x == 1 { uv.x } else { 1. - uv.x }
                        * if y == 1 { uv.y } else { 1. - uv.y }
                        * r.heights[i] as f64;
                    if w > best && r.features[i] != 0 {
                        best = w;
                        feature = r.features[i]
                    }
                }
            }
        }
        (h as f32, feature)
    }
}
