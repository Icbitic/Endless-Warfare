use image::RgbaImage;

// Accumulate short, strong color or alpha transitions. Histogram the
// distance between adjacent transitions on each scanline.
pub fn edges(im: &RgbaImage, vertical: bool, hist: &mut [f64]) -> Vec<f64> {
    let (w, h) = im.dimensions();
    let (n, rows) = if vertical { (w, h) } else { (h, w) };
    let mut energy = vec![0.; n as usize + 1];
    for row in 0..rows {
        let at = |i| {
            if vertical {
                im.get_pixel(i, row).0
            } else {
                im.get_pixel(row, i).0
            }
        };
        let mut a = at(0);
        let mut last = None;
        let mut start = 0;
        let mut weight = 0.;
        let mut moment = 0.;
        let mut peak: f64 = 0.;
        for i in 1..=n {
            let b = if i < n { at(i) } else { a };
            let c = if a[3] != b[3] {
                205.
            } else if a[3] == 0 {
                0.
            } else {
                (0..3)
                    .map(|k| (a[k] as f64 - b[k] as f64).powi(2))
                    .sum::<f64>()
                    .sqrt()
                    .min(190.)
            };
            if c > 12. {
                if peak == 0. {
                    start = i
                }
                moment += c * i as f64;
                weight += c;
                peak = peak.max(c);
            } else if peak > 0. {
                if weight >= 38. && i - start <= 6 {
                    let x = (moment / weight).round() as usize;
                    let v = weight.min(205.);
                    energy[x] += v;
                    if let Some((prev, pv)) = last {
                        let d = x - prev;
                        if d >= 3 && d < hist.len() {
                            hist[d] += v.min(pv);
                        }
                    }
                    last = Some((x, v));
                }
                peak = 0.;
                weight = 0.;
                moment = 0.;
            }
            a = b;
        }
    }
    energy
}

pub fn spacing(hist: &[f64]) -> f64 {
    // Use the gaps between consecutive edges within the same line. Pool their
    // votes across axes to avoid doubling the resolution where details overlap.
    let mut best = (0., 0.);
    for quarter in 16..(hist.len() * 4) {
        let d = quarter as f64 / 4.;
        let spread = (d * 0.085).max(0.85);
        let votes = hist
            .iter()
            .enumerate()
            .map(|(i, v)| v * (-0.5 * ((i as f64 - d) / spread).powi(2)).exp())
            .sum::<f64>()
            / spread.sqrt();
        if votes > best.0 {
            best = (votes, d)
        }
    }
    best.1
}

// Maximize evidence of the original grid from the generated pixel steps.
// A cell can be a little narrower or wider. This lets the recovered grid
// follow a run of well-aligned steps even if it wanders a pixel over a sprite.
pub fn fitted(profile: &[f64], d: f64) -> Vec<usize> {
    let n = profile.len() - 1;
    let sigma = (0.09 * d).max(0.7);
    let radius = (sigma * 2.7).ceil() as usize;
    let mut signal: Vec<f64> = (0..=n)
        .map(|i| {
            (i.saturating_sub(radius)..=(i + radius).min(n))
                .map(|j| {
                    let z = i.abs_diff(j) as f64 / sigma;
                    profile[j] * (-0.5 * z * z).exp()
                })
                .sum::<f64>()
        })
        .collect();
    let typical = profile.iter().sum::<f64>() * d / n as f64 + 1.;
    for v in &mut signal {
        *v = (*v / typical).min(3.).sqrt();
    }
    let mut cost = vec![-1.0e8; n + 1];
    let mut prev = vec![0; n + 1];
    cost[0] = 0.;
    let min_step = (d * 0.65).ceil() as usize;
    let max_step = (d * 1.44).floor() as usize;
    for i in min_step..=n {
        for j in i.saturating_sub(max_step)..=i - min_step {
            let error = (i - j) as f64 / d - 1.;
            let score = cost[j] + signal[i] - 0.34 - 5.5 * error * error;
            if score > cost[i] {
                cost[i] = score;
                prev[i] = j;
            }
        }
    }
    if cost[n] < -1.0e7 {
        return Vec::new();
    }
    let mut cuts = vec![n];
    let mut pos = n;
    while pos > 0 {
        pos = prev[pos];
        cuts.push(pos)
    }
    cuts.reverse();
    cuts
}
