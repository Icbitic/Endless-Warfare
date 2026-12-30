mod grid;
mod ink;
mod split;
mod spritefusion;

use serde_json::json;
use split::{components, crop};
use std::{env, error::Error, fs};

type Result<T> = std::result::Result<T, Box<dyn Error>>;

// The runner supplies a fresh working directory and one pitch per slot.
// A zero pitch requests automatic grid recovery for that sprite.
fn main() -> Result<()> {
    let mut args = env::args().skip(1);
    let path = args.next().ok_or("expected a PNG sheet")?;
    let columns: usize = args.next().ok_or("missing column count")?.parse()?;
    let colors: usize = args.next().ok_or("missing color count")?.parse()?;
    let pitches = args
        .map(|s| s.parse::<f64>())
        .collect::<std::result::Result<Vec<_>, _>>()?;
    let count = pitches.len();
    if columns == 0 || count == 0 || !count.is_multiple_of(columns) || !(1..=255).contains(&colors)
    {
        return Err("expected a rectangular layout and 1 to 255 colors".into());
    }

    let mut sheet = image::open(path)?.into_rgba8();
    for p in sheet.pixels_mut() {
        if p[3] < 128 {
            p.0 = [0; 4];
        } else {
            p[3] = 255;
        }
    }
    let mut sprites = components(&sheet);
    // Reject ambiguous sheets instead of silently dropping a detached part.
    if sprites.len() != count {
        return Err(format!(
            "expected {count} separate sprites, found {}. Check transparency, stray pixels and gutters.",
            sprites.len()
        ).into());
    }
    sprites.sort_by_key(|t| t.bounds[1] + 2 * t.bounds[3]);
    let mut last_bottom = 0;
    for row in sprites.chunks_mut(columns) {
        row.sort_by_key(|t| t.bounds[0]);
        let mut previous_right = 0;
        for sprite in row.iter() {
            let [left, top, right, bottom] = sprite.bounds;
            if left <= previous_right
                || top <= last_bottom
                || right == sheet.width() as usize
                || bottom == sheet.height() as usize
            {
                return Err(
                    format!("missing outer padding or clear gutter near {left},{top}").into(),
                );
            }
            previous_right = right;
        }
        last_bottom = row.iter().map(|t| t.bounds[3]).max().unwrap();
    }

    // Fit colors once on the full sheet, but find the grid on the unquantized crop.
    let quantized = spritefusion::quantize(&sheet, colors)?;
    let mut details = Vec::new();
    fs::create_dir("parts")?;
    for (index, (sprite, requested)) in sprites.iter().zip(pitches).enumerate() {
        let slot = index + 1;
        let raw = crop(sprite, &sheet);
        let quant = crop(sprite, &quantized);
        let mut histogram = [0.; 64];
        let x = grid::edges(&raw, true, &mut histogram);
        let y = grid::edges(&raw, false, &mut histogram);
        let inferred = grid::spacing(&histogram);
        let pitch = if requested == 0. { inferred } else { requested };
        if !(4.0..=64.0).contains(&pitch) {
            return Err(
                format!("slot {slot} has no usable grid. Supply a pitch from 4 to 64").into(),
            );
        }
        let cols = grid::fitted(&x, pitch);
        let rows = grid::fitted(&y, pitch);
        if cols.len() < 3 || rows.len() < 3 {
            return Err(format!("grid too small for slot {slot}, check its pitch").into());
        }
        let base = spritefusion::vote(&quant, &cols, &rows);
        let joins = ink::contour(&quant, &base, &cols, &rows);
        if components(&base).len() != 1 {
            return Err(format!(
                "slot {slot} split after snapping, inspect its grid or use a pitch override"
            )
            .into());
        }
        base.save(format!("parts/{slot}-snap.png"))?;
        joins.save(format!("parts/{slot}-ink.png"))?;
        details.push(json!({
            "source_box":sprite.bounds, "inferred_pitch":inferred, "pitch":pitch,
            "columns":cols, "rows":rows, "native":[base.width(),base.height()]
        }));
    }
    fs::write("grid.json", serde_json::to_vec_pretty(&details)?)?;
    Ok(())
}
