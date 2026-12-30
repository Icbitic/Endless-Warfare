//! Offline snapshots for renderer regression tests. Never linked into the game.
use ew_terrain::{Chunk, decoration::Paint, landscape::Landscape};
use glam::IVec2;
use serde_json::json;
use std::{
    env,
    fs::File,
    io::{self, BufWriter, Write},
};

fn main() -> io::Result<()> {
    let args: Vec<_> = env::args().collect();
    let seed: i64 = args[2].parse().unwrap();
    if args[3] == "batch" {
        let world = ew_terrain::World::new(seed);
        let mut out = BufWriter::new(File::create(&args[1])?);
        for key in args[4..].chunks_exact(3) {
            let xy = [key[0].parse().unwrap(), key[1].parse().unwrap()];
            let step: i32 = key[2].parse().unwrap();
            let raw = match step {
                -100 => serde_json::to_vec(&world.homes(0))?,
                -101 => world.chunk(xy).bytes(),
                _ => world.page(ew_terrain::Page::new(step, xy).unwrap()),
            };
            out.write_all(&(raw.len() as u32).to_le_bytes())?;
            out.write_all(&raw)?;
        }
        return out.flush();
    }
    let wanted: i32 = args[3].parse().unwrap();
    let center = IVec2::new(args[4].parse().unwrap(), args[5].parse().unwrap());
    let region = args
        .get(7..9)
        .map(|xy| IVec2::new(xy[0].parse().unwrap(), xy[1].parse().unwrap()));
    let r = ew_terrain::World::new(seed)
        .region(region.unwrap_or_default())
        .ok_or_else(|| io::Error::other("region unavailable"))?;
    for (idx, original) in r.islands.iter().filter(|a| a.domain > 0).enumerate() {
        if wanted >= 0 && idx != wanted as usize {
            continue;
        }
        let f = Landscape::new(&r, original, 1., 1., 12);
        let mut a = original.clone();
        let start = a.home - a.origin;
        if region.is_none() {
            a.origin = center - IVec2::splat(a.side / 2);
            a.home = a.origin + start;
        }
        let paint = Paint::new(seed, &a, &f.heights, &f.ocean);
        if args[6] == "1" && paint.sites.is_empty() {
            continue;
        }
        let sites:Vec<_>=paint.sites.iter().map(|s|json!({"blueprint":s.name,"kind":s.kind,"pos":s.origin.to_array(),"size":s.size.to_array(),"rotation":s.turns})).collect();
        let heights = paint.heights(&f.heights);
        let header = serde_json::to_vec(
            &json!({"size":a.side,"start":start.to_array(),"seed":a.seed,"origin":original.origin.to_array(),"land_cells":heights.iter().filter(|&&z|z>0.).count(),"sites":sites,"floors":paint.cells.iter().filter(|c|c[6]!=255&&c[2]!=255).count()}),
        )?;
        let mut out = BufWriter::new(File::create(&args[1])?);
        out.write_all(&(header.len() as u32).to_le_bytes())?;
        out.write_all(&header)?;
        for h in heights {
            out.write_all(&h.to_le_bytes())?
        }
        let n = a.side as usize;
        for y in 0..n.div_ceil(32) {
            for x in 0..n.div_ceil(32) {
                let mut c = Chunk::default();
                for i in 0..1024 {
                    let (u, v) = (x * 32 + i % 32, y * 32 + i / 32);
                    if u < n && v < n {
                        let j = v * n + u;
                        c.height[i] = heights[j];
                        c.body[i] = u8::from(f.ocean[j] == 0 && heights[j] <= 0.);
                        c.cells[i] = paint.cells[j];
                        if f.ocean[j] == 0 {
                            c.tradition = paint.tradition;
                        }
                    }
                }
                let raw = c.bytes();
                for v in [x, y, raw.len()] {
                    out.write_all(&(v as u32).to_le_bytes())?
                }
                out.write_all(&raw)?;
            }
        }
        return out.flush();
    }
    Err(io::Error::other("island fixture unavailable"))
}
