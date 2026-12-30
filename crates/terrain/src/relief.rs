//! Ridge networks, warped valleys and submerged channels on the regional lattice.
use crate::{
    noise::{Noise, mix, smooth},
    random::{Rng, hash},
    region::{Parameters, REACH},
};
use glam::{IVec2, Vec2, vec2};
use std::f64::consts::{PI, TAU};

fn point(x: f64, y: f64) -> Vec2 {
    vec2(x as f32, y as f32)
}
fn unit(a: f64) -> Vec2 {
    Vec2::from_angle(a as f32)
}
#[derive(Clone, Copy)]
struct Peak {
    p: Vec2,
    width: f64,
    height: f64,
}
struct Segment {
    a: Peak,
    b: Peak,
    axis: Vec2,
    len_sq: f64,
}
impl Segment {
    fn project(&self, p: Vec2) -> (f64, f64) {
        let t = (((p - self.a.p).dot(self.axis) as f64) / self.len_sq).clamp(0., 1.);
        (t, p.distance(self.a.p + self.axis * t as f32) as f64)
    }
}
#[derive(Default)]
struct Bin {
    segments: Vec<usize>,
    active: bool,
}
pub struct Relief {
    seed: i32,
    pub family: i32,
    pub composition: i32,
    scale: f64,
    reach: f64,
    erosion_strength: f64,
    angle: f64,
    fracture_span: f64,
    extent: f64,
    warp: Noise,
    broad: Noise,
    erosion: Noise,
    grain: Noise,
    ridges: Vec<Vec<Peak>>,
    segments: Vec<Segment>,
    lagoon: Vec<(Vec2, f64)>,
    gates: Vec<(Vec2, Vec2)>,
    bins: Vec<Bin>,
    radius: i32,
    margin: f64,
}

impl Relief {
    pub fn new(args: &Parameters) -> Self {
        let Parameters {
            land_seed: seed,
            scale,
            family,
            composition,
            erosion: erosion_strength,
            ..
        } = *args;
        let reach = f64::from(args.reach);
        let mut r = Rng::new(seed as u64);
        let pick = r.unit() as f64;
        let family = if family >= 0 {
            family
        } else if pick < 0.45 {
            0
        } else if pick < 0.7 {
            1
        } else if pick < 0.9 {
            2
        } else {
            3
        };
        let composition = if composition >= 0 {
            composition
        } else {
            r.int(0, 3)
        };
        let mut f = Self {
            seed,
            family,
            composition,
            scale,
            reach,
            erosion_strength,
            angle: args.bearing.unwrap_or_else(|| r.range(0., TAU)),
            fracture_span: (280. + 280. * scale) * r.range(0.85, 1.15),
            extent: reach / f64::from(REACH),
            warp: Noise::new(seed ^ 10331, 820., 2),
            broad: Noise::new(seed ^ 19793, 640., 3),
            erosion: Noise::new(seed ^ 39163, 180., 3),
            grain: Noise::new(seed ^ 81701, 65., 2),
            ridges: vec![],
            segments: vec![],
            lagoon: vec![],
            gates: vec![],
            bins: vec![],
            radius: (reach / 512.).ceil() as i32 + 1,
            margin: 0.,
        };
        if args.bearing.is_some() {
            f.fracture_span *= r.range(0.85, 1.25);
        }
        f.layout(&mut r);
        // Spread the ridges with the shelf. A small shelf still has room for
        // substantial islands and its channels stay navigable.
        if f.extent != 1.0 {
            let s = f.extent as f32;
            for peak in f.ridges.iter_mut().flatten() {
                peak.p *= s;
                peak.width *= f.extent.sqrt();
            }
            for (p, radius) in &mut f.lagoon {
                *p *= s;
                *radius *= f.extent;
            }
            for (a, b) in &mut f.gates {
                *a *= s;
                *b *= s;
            }
        }
        f.index();
        f
    }
    fn line(&mut self, points: Vec<Vec2>, w: f64, h: f64, r: &mut Rng) {
        let len = points.len();
        let ridge = points
            .into_iter()
            .enumerate()
            .map(|(i, p)| {
                let taper = 0.72 + 0.28 * (PI * (i + 1) as f64 / (len + 1) as f64).sin();
                Peak {
                    p,
                    width: w * taper * r.range(0.82, 1.18),
                    height: h * r.range(0.86, 1.14),
                }
            })
            .collect();
        self.ridges.push(ridge);
    }
    fn arm(&mut self, p: Vec2, a: f64, l: f64, w: f64, h: f64, r: &mut Rng) {
        let bend = r.range(-0.35, 0.35) * l;
        let points = (0..5)
            .map(|i| {
                let t = i as f64 / 4.;
                p + unit(a).rotate(point(t * l, (t * PI).sin() * bend))
            })
            .collect();
        self.line(points, w, h, r)
    }
    #[allow(clippy::too_many_arguments)]
    fn crescent(
        &mut self,
        p: Vec2,
        size: f64,
        start: f64,
        sweep: f64,
        w: f64,
        h: f64,
        r: &mut Rng,
    ) {
        let stretch = r.range(0.7, 1.15);
        let phase = r.range(0., TAU);
        let points = (0..13)
            .map(|i| {
                let a = start + sweep * i as f64 / 12.;
                let radius =
                    size * (1. + 0.13 * (a * 3. + phase).sin() + 0.07 * (a * 5. - phase).sin());
                p + point(a.cos() * radius, a.sin() * radius * stretch)
            })
            .collect();
        self.line(points, w, h, r)
    }
    fn province(&mut self, p: Vec2, s: f64, a: f64, w: f64, h: f64, r: &mut Rng) {
        let root = p - unit(a).rotate(point(s * 0.8, 0.));
        match self.family {
            1 => {
                self.crescent(p, s, a - 1.6, r.range(2.7, 3.9), w, h, r);
                if (r.unit() as f64) < 0.7 {
                    self.crescent(
                        p + unit(a).rotate(vec2(250., -450.)),
                        s * 0.62,
                        a - 1.3,
                        r.range(1.2, 2.3),
                        w * 0.55,
                        h * 0.8,
                        r,
                    )
                }
            }
            2 => {
                let n = r.int(4, 7);
                for i in 0..n {
                    let offset = unit(a).rotate(point(
                        r.range(-0.25, 0.25) * s,
                        (i as f64 - (n - 1) as f64 * 0.5) * s * 0.22,
                    ));
                    self.arm(
                        p + offset - unit(a).rotate(point(s * 0.8, 0.)),
                        a + r.range(-0.12, 0.12),
                        s * r.range(1.1, 1.85),
                        w * r.range(0.2, 0.4),
                        h,
                        r,
                    );
                }
            }
            3 => {
                self.crescent(p, s * 0.74, a, TAU, w * 0.45, h * 0.88, r);
                self.lagoon.push((p, s * 0.8));
                let mut i = 0;
                while i < r.int(2, 4) {
                    let theta = a + r.range(0., TAU);
                    self.gates.push((
                        p + unit(theta) * s as f32 * 0.43,
                        p + unit(theta + r.range(-0.12, 0.12)) * s as f32 * 1.15,
                    ));
                    i += 1;
                }
            }
            _ => {
                self.arm(root, a, s * 1.7, w, h, r);
                for i in 0..r.int(3, 5) {
                    let q = p + unit(a).rotate(point(r.range(-0.65, 0.65) * s, 0.));
                    let side = if i % 2 == 0 { -1. } else { 1. };
                    self.arm(
                        q,
                        a + side * r.range(0.7, 1.5),
                        s * r.range(0.55, 1.1),
                        w * r.range(0.45, 0.75),
                        h * 0.9,
                        r,
                    )
                }
            }
        }
    }
    fn layout(&mut self, r: &mut Rng) {
        let mut w = r.range(650., 1050.);
        if self.family == 1 {
            w *= 0.72
        }
        let h = r.range(130., 180.);
        match self.composition {
            0 => {
                let radius = r.range(2300., 3100.);
                let start = r.range(-PI, PI);
                let sweep = r.range(4.2, 5.45);
                match self.family {
                    3 => {
                        self.province(vec2(-1400., -700.), 2050., start, w, h, r);
                        self.province(vec2(1900., 1200.), 1350., start + 1., w, h, r);
                    }
                    2 => {
                        for i in 0..4 {
                            let a = start + sweep * i as f64 / 3.;
                            self.province(
                                point(a.cos() * radius, a.sin() * radius * 0.8),
                                r.range(1100., 1600.),
                                start + 0.5,
                                w * 0.85,
                                h,
                                r,
                            );
                        }
                    }
                    _ => {
                        let p = point(r.range(-400., 400.), r.range(-300., 300.));
                        self.crescent(p, radius, start, sweep, w, h, r);
                        let a = start + sweep * 0.35;
                        self.arm(
                            unit(a) * radius as f32,
                            a - 1.,
                            r.range(1300., 2300.),
                            w * 0.65,
                            h,
                            r,
                        );
                        let a = start + sweep * 0.8;
                        self.arm(
                            unit(a) * radius as f32,
                            a + 1.,
                            r.range(1300., 2100.),
                            w * 0.45,
                            h * 0.8,
                            r,
                        );
                    }
                }
            }
            1 => {
                self.province(
                    vec2(-2450., -700.),
                    r.range(1700., 2200.),
                    r.range(-0.45, 0.45),
                    w,
                    h,
                    r,
                );
                self.province(
                    vec2(2450., 700.),
                    r.range(1200., 1750.),
                    r.range(-0.8, 0.8),
                    w * 0.8,
                    h * 0.88,
                    r,
                );
                self.arm(
                    vec2(-250., -1850.),
                    r.range(-0.2, 0.5),
                    r.range(600., 1000.),
                    w * 0.28,
                    h * 0.8,
                    r,
                );
            }
            2 => {
                self.province(
                    vec2(-1900., 0.),
                    r.range(1800., 2350.),
                    r.range(-0.4, 0.4),
                    w,
                    h,
                    r,
                );
                self.arm(
                    vec2(-300., -200.),
                    r.range(-0.25, 0.25),
                    r.range(3800., 4400.),
                    w * 0.4,
                    h * 0.82,
                    r,
                );
                self.arm(
                    vec2(2400., 600.),
                    r.range(0.6, 1.3),
                    1500.,
                    w * 0.2,
                    h * 0.7,
                    r,
                );
            }
            3 => {
                self.province(
                    vec2(-800., -200.),
                    r.range(1300., 1750.),
                    r.range(-0.4, 0.4),
                    w,
                    h,
                    r,
                );
                let n = r.int(3, 5);
                let start = r.range(0., TAU);
                for i in 0..n {
                    let a = start + i as f64 * 2. * PI / n as f64 + r.range(-0.4, 0.4);
                    let root = unit(a) * r.range(600., 1100.) as f32;
                    if self.family == 3 {
                        self.province(root + unit(a) * 1700., r.range(900., 1500.), a, w, h, r)
                    } else {
                        self.arm(
                            root,
                            a,
                            r.range(2300., 3900.),
                            w * r.range(0.35, 0.75),
                            h * r.range(0.7, 1.),
                            r,
                        )
                    }
                }
            }
            4 => {
                // A curving spine, with short spurs on the inland side.
                let bend = r.range(-2200., 2200.);
                let ridge = (0..=10)
                    .map(|i| {
                        let t = i as f64 / 5.0 - 1.;
                        point(
                            4850. * t,
                            bend * (1.55 * t * t - 0.65) + r.range(-240., 240.),
                        )
                    })
                    .collect::<Vec<_>>();
                for i in [3, 6, 8] {
                    self.arm(
                        ridge[i],
                        bend.signum() * r.range(0.65, 1.95),
                        r.range(650., 1800.),
                        w * 0.47,
                        h * 0.87,
                        r,
                    );
                }
                self.line(ridge, w * 0.78, h * 1.1, r);
            }
            5 => {
                // Stepped, slightly overlapping fault blocks.
                let n = r.int(3, 6);
                for i in 0..n {
                    let t = i as f64 / (n - 1) as f64 - 0.5;
                    let a = r.range(-0.37, 0.16);
                    let len = r.range(2500., 4700.);
                    let p = point(t * 5600. - 0.5 * len, t * 4650. + r.range(-380., 380.));
                    self.arm(p, a, len, w * r.range(0.4, 0.79), h, r);
                }
            }
            6 => {
                // Breached ring with a drowned interior and a smaller remnant.
                let radius = r.range(1550., 3220.);
                let start = r.range(-PI, PI);
                let sweep = r.range(3.55, 5.9);
                self.crescent(Vec2::ZERO, radius, start, sweep, w * 0.76, h * 1.09, r);
                self.lagoon.push((Vec2::ZERO, radius * 0.68));
                let a = start + sweep * 0.67;
                self.gates
                    .push((unit(a) * (radius * 0.45) as f32, unit(a) * 4900.));
                self.arm(
                    unit(start - 0.32) * radius as f32,
                    start - 1.4,
                    r.range(590., 1490.),
                    w * 0.47,
                    h * 0.93,
                    r,
                );
            }
            7 => {
                // Asymmetric fan of peninsulas separated by long inlets.
                let p = point(-2550., r.range(-950., 950.));
                let n = r.int(3, 5);
                for i in 0..n {
                    let a = (i as f64 / (n - 1) as f64 - 0.5) * 1.67 + r.range(-0.1, 0.1);
                    self.arm(p, a, r.range(3080., 6450.), w * r.range(0.37, 0.84), h, r);
                }
            }
            _ => {
                // A remote high island, sometimes with a few outlying stacks.
                self.arm(vec2(-140., 0.), 0., 320., 460., 212., r);
                for _ in 0..r.int(0, 3) {
                    let a = r.range(-PI, PI);
                    self.arm(
                        unit(a) * r.range(1750., 3890.) as f32,
                        a + 1.,
                        470.,
                        310.,
                        153.,
                        r,
                    );
                }
            }
        }
    }
    fn index(&mut self) {
        let mut lo = f64::INFINITY;
        let mut high = 0.0_f64;
        for ridge in &self.ridges {
            for p in ridge {
                lo = lo.min(p.height);
                high = high.max(p.height);
            }
            for pair in ridge.windows(2) {
                let (a, b) = (pair[0], pair[1]);
                let axis = b.p - a.p;
                self.segments.push(Segment {
                    a,
                    b,
                    axis,
                    len_sq: (axis.length_squared() as f64).max(0.001),
                });
            }
        }
        self.margin = (high / lo).ln() / 1.65;
        let half = 512. * std::f64::consts::FRAC_1_SQRT_2 + 1.;
        let warped = half + 520.;
        let mut bounds = vec![0.; self.segments.len()];
        for y in -self.radius..self.radius {
            for x in -self.radius..self.radius {
                let mut bin = Bin::default();
                let p = vec2(x as f32 + 0.5, y as f32 + 0.5) * 512.;
                if p.length() as f64 <= self.reach + warped {
                    let mut upper: f64 = 3.5;
                    for &(center, radius) in &self.lagoon {
                        let d = p.distance(center) as f64 - 1.3 * radius;
                        if d <= half {
                            upper = 1e20
                        }
                        bin.active |= d <= warped;
                    }
                    for (i, seg) in self.segments.iter().enumerate() {
                        let (_, d) = seg.project(p);
                        upper = upper.min((d + half) / seg.a.width.min(seg.b.width));
                        let width = seg.a.width.max(seg.b.width);
                        bounds[i] = (d - half) / width;
                        bin.active |= d <= warped + 3.5 * width;
                    }
                    let max = (upper * upper + self.margin).sqrt();
                    bin.segments
                        .extend((0..self.segments.len()).filter(|&i| bounds[i] <= max));
                }
                self.bins.push(bin)
            }
        }
    }
    fn bin(&self, p: Vec2) -> &Bin {
        let q = (p / 512.).floor().as_ivec2() + IVec2::splat(self.radius);
        &self.bins[(q.y * 2 * self.radius + q.x) as usize]
    }
    fn fracture(&self, mut p: Vec2) -> f64 {
        p += vec2(
            self.warp.at(p * 1.8),
            self.warp
                .at(point(p.x as f64 * 1.8 + 371., p.y as f64 * 1.8 - 817.)),
        ) * 145.;
        if self.family == 2 {
            p = point(p.x as f64 / 1.45, p.y as f64 * 1.25)
        }
        p /= self.fracture_span as f32;
        let base = p.floor().as_ivec2();
        let mut first = 1e20f32;
        let mut second = 1e20f32;
        for j in -2..=2 {
            for i in -2..=2 {
                let x = base.x + i;
                let y = base.y + j;
                let h = hash(x, y, self.seed ^ 0x4641554c);
                let site = point(
                    x as f64 + 0.5 + ((h & 65535) as f64 / 65535. - 0.5) * 0.88,
                    y as f64 + 0.5 + ((h >> 16) as f64 / 65535. - 0.5) * 0.88,
                );
                let d = p.distance_squared(site);
                if d < first {
                    second = first;
                    first = d
                } else {
                    second = second.min(d)
                }
            }
        }
        (second.sqrt() as f64 - first.sqrt() as f64) * self.fracture_span
    }

    pub fn height(&self, local: Vec2, background: f64) -> f64 {
        let radius = local.length() as f64;
        if radius >= self.reach - 32. {
            return background;
        }
        let mut p = unit(-self.angle).rotate(local);
        if !self.bin(p).active {
            return background;
        }
        p += vec2(self.warp.at(p), self.warp.at(p + vec2(1731., -517.))) * 260.;
        let mut lagoon = 0.0_f64;
        for &(center, r) in &self.lagoon {
            lagoon = lagoon.max(1. - smooth(0.8, 1.3, p.distance(center) as f64 / r));
        }
        let mut nearest = if lagoon > 0. { 1e20 } else { 3.5 };
        let mut uplift = 0.0_f64;
        for &i in &self.bin(p).segments {
            let s = &self.segments[i];
            let (t, d) = s.project(p);
            let d = d / mix(s.a.width, s.b.width, t);
            if d * d > nearest * nearest + self.margin {
                continue;
            }
            nearest = nearest.min(d);
            uplift = uplift.max((-d * d * 1.65).exp() * mix(s.a.height, s.b.height, t));
        }
        let support = (1. - smooth(1.25, 3.5, nearest)).max(lagoon)
            * (1. - smooth(self.reach * 0.86, self.reach - 32., radius));
        if support <= 0. {
            return background;
        }
        let mut platform = (-160. - self.broad.at(p * 0.32).abs() * 100.) as f64;
        for &(center, r) in &self.lagoon {
            let d = p.distance(center) as f64 / r;
            if d < 1.2 {
                let basin = (-35. - self.erosion.at(p * 0.55).abs() * 65.) as f64;
                platform = mix(platform, basin, 1. - smooth(0.8, 1.2, d))
            }
        }
        let texture = (self.broad.at(p) * 155. + self.erosion.at(p) * 80. + self.grain.at(p) * 18.)
            as f64
            * mix(1., 0.35, lagoon);
        let mut land = platform + uplift * (if self.family == 3 { 2. } else { 1.8 }) + texture;
        let incision = 1. - smooth(0.035, 0.15, (self.erosion.at(p * 0.7) as f64 - 0.15).abs());
        land -= incision * (if self.family == 3 { 45. } else { 85. });
        if land > -42. && self.composition != 8 {
            let mut w = 64. + 24. * self.scale;
            let d = self.fracture(p);
            if self.erosion_strength > 0. && d < w + 225. {
                let bed = self.erosion.at(p * 0.83 + vec2(3841., -1079.)) as f64;
                let joint = self.grain.at(p * 0.75 + vec2(557., 911.)) as f64;
                w += self.erosion_strength
                    * (76. * smooth(-0.08, 0.58, bed * 0.78 + joint * 0.45) + 29. * joint - 17.);
            }
            land = land.min(-42. + smooth(w, w + 100., d) * 270.);
        }
        for &(a, b) in &self.gates {
            let axis = b - a;
            let t = (((p - a).dot(axis) as f64) / (axis.length_squared() as f64)).clamp(0., 1.);
            land = mix(
                land.min(-110.),
                land,
                smooth(65., 180., p.distance(a + axis * t as f32) as f64),
            )
        }
        if self.family != 3 && self.composition == 0 {
            land = mix(
                land.min(-240.),
                land,
                smooth(1000., 1700., p.length() as f64 / self.extent),
            )
        }
        if self.composition == 1 {
            let crossing = (1. - smooth(300., 700., p.x.abs() as f64 / self.extent))
                * (1. - smooth(1100., 1700., p.y.abs() as f64 / self.extent));
            land = mix(land, land.min(-420.), crossing)
        }
        mix(background, land, support)
    }
    pub fn ridges(&self) -> Vec<Vec<Vec2>> {
        self.ridges
            .iter()
            .map(|path| path.iter().map(|v| unit(self.angle).rotate(v.p)).collect())
            .collect()
    }
    pub fn waters(&self) -> Vec<(&'static str, Vec2)> {
        let mut v: Vec<_> = self
            .lagoon
            .iter()
            .map(|&(p, _)| ("lagoon", unit(self.angle).rotate(p)))
            .collect();
        if self.family != 3 && self.composition == 0 {
            v.push(("inner_sea", Vec2::ZERO))
        }
        if self.composition == 1 {
            v.push(("deep_crossing", Vec2::ZERO))
        }
        v
    }
}
