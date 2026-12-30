use image::RgbaImage;

pub struct Body {
    pub bounds: [usize; 4],
    pixels: Vec<usize>,
}

pub fn components(img: &RgbaImage) -> Vec<Body> {
    let (w, h) = (img.width() as usize, img.height() as usize);
    let mut active: Vec<bool> = img.pixels().map(|p| p[3] > 0).collect();
    let mut parts = vec![];
    for start in 0..active.len() {
        if !active[start] {
            continue;
        }
        let mut todo = vec![start];
        active[start] = false;
        let [mut x0, mut y0, mut x1, mut y1] = [w, h, 0, 0];
        let mut part = vec![];
        while let Some(i) = todo.pop() {
            let (x, y) = (i % w, i / w);
            part.push(i);
            x0 = x0.min(x);
            x1 = x1.max(x + 1);
            y0 = y0.min(y);
            y1 = y1.max(y + 1);
            for oy in y.saturating_sub(1)..=(y + 1).min(h - 1) {
                for ox in x.saturating_sub(1)..=(x + 1).min(w - 1) {
                    let loc = oy * w + ox;
                    if active[loc] {
                        active[loc] = false;
                        todo.push(loc);
                    }
                }
            }
        }
        parts.push(Body {
            bounds: [x0, y0, x1, y1],
            pixels: part,
        });
    }
    parts
}

pub fn crop(obj: &Body, sheet: &RgbaImage) -> RgbaImage {
    let w = sheet.width() as usize;
    let [l, t, r, b] = obj.bounds;
    let mut image = RgbaImage::new((r - l) as u32, (b - t) as u32);
    for i in &obj.pixels {
        let (x, y) = (i % w, i / w);
        image.put_pixel(
            (x - l) as u32,
            (y - t) as u32,
            *sheet.get_pixel(x as u32, y as u32),
        );
    }
    image
}
