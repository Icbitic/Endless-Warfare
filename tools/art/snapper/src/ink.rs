use image::{Rgba, RgbaImage};

// Keep the original vote intact. Offer a second transparent layer for ink
// split between neighbouring cells. Every overlay pixel is sampled from
// the same source cell, and must be supported by actual dark paint there.
pub fn contour(quant: &RgbaImage, base: &RgbaImage, xs: &[usize], ys: &[usize]) -> RgbaImage {
    let w = base.width() as usize;
    let h = base.height() as usize;
    let mut layer = RgbaImage::new(w as u32, h as u32);
    let ink = |c: [u8; 4]| c[3] > 0 && (c[0] as u32 + 2 * c[1] as u32 + c[2] as u32) < 4 * 80;
    let mut votes = vec![([0u8; 4], 0.); w * h];
    for y in 0..h {
        for x in 0..w {
            let mut counts = std::collections::BTreeMap::new();
            let total = (xs[x + 1] - xs[x]) * (ys[y + 1] - ys[y]);
            let mut nr = 0;
            for oy in ys[y]..ys[y + 1] {
                for ox in xs[x]..xs[x + 1] {
                    let c = quant.get_pixel(ox as u32, oy as u32).0;
                    if ink(c) {
                        *counts.entry(c).or_insert(0usize) += 1;
                        nr += 1;
                    }
                }
            }
            if let Some((col, _)) = counts.into_iter().max_by_key(|(_, k)| *k) {
                votes[y * w + x] = (col, nr as f64 / total as f64);
            }
        }
    }
    let off = [(-1, 0), (0, -1), (1, 0), (0, 1)];
    let at = |x: isize, y: isize| {
        if x < 0 || y < 0 || x >= w as isize || y >= h as isize {
            None
        } else {
            Some(y as usize * w + x as usize)
        }
    };
    let use_at = |out: &mut RgbaImage, i: usize| {
        out.put_pixel((i % w) as u32, (i / w) as u32, Rgba(votes[i].0))
    };
    let pixels: Vec<_> = base.pixels().map(|c| c.0).collect();
    for i in 0..pixels.len() {
        if pixels[i][3] == 0 || ink(pixels[i]) {
            continue;
        }
        let x = (i % w) as isize;
        let y = (i / w) as isize;
        let mut needs_inside = false;
        let mut external = vec![];
        for (dx, dy) in off.iter().copied() {
            match at(x + dx, y + dy) {
                Some(j) if pixels[j][3] > 0 => continue,
                Some(j) if votes[j].1 > 0.22 && votes[j].1 > votes[i].1 + 0.015 => external.push(j),
                _ => needs_inside = true,
            }
        }
        if needs_inside && votes[i].1 >= 0.135 {
            use_at(&mut layer, i);
        } else {
            for &j in &external {
                use_at(&mut layer, j)
            }
        }
    }
    layer
}
