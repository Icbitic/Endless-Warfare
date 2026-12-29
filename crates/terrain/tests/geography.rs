use ew_terrain::{
    Page, World,
    region::{self, SPAN},
};
use glam::{IVec2, ivec2};

#[test]
fn date_line_and_polar_limits() {
    for seed in [1, 42, 99, 12345] {
        for y in -4..=4 {
            for x in -16..16 {
                let a = ivec2(x, y);
                let p = region::plan(a, seed);
                assert_eq!(
                    p,
                    region::plan(a + ivec2(32, 0), seed).map(|(c, s)| (c - ivec2(SPAN * 32, 0), s))
                );
                if y.abs() == 4 {
                    assert!(p.is_none());
                }
            }
        }
    }
}

#[test]
fn map_agrees_with_authoritative_cells_in_both_hemispheres() {
    for seed in [42, 77, 99, 12345] {
        let world = World::new(seed);
        let r = world.region(IVec2::ZERO).unwrap();
        let home = r.islands[0].home;
        for i in &r.islands {
            if i.domain == 0 {
                continue;
            }
            assert!(!i.chunks.is_empty());
            let key = format!("island:0:0/{}", i.code - 1);
            for &c in &i.chunks {
                assert_eq!(world.domain(c.to_array()), key);
            }
        }
        for step in [1, 4, 8] {
            let tile = home.div_euclid(IVec2::splat(128 * step));
            let page = Page::new(step, tile.to_array()).unwrap();
            let data = world.page(page);
            for n in 0..16 {
                let c = home.div_euclid(IVec2::splat(128)) * 4 + ivec2(n % 4, n / 4);
                let chunk = world.chunk(c.to_array());
                let mut previous = 0_i16;
                for j in 0..1024 {
                    let p = c * 32 + ivec2(j % 32, j / 32);
                    if p.rem_euclid(IVec2::splat(step)) != IVec2::splat(step / 2) {
                        continue;
                    }
                    let q = (p - tile * 128 * step) / step;
                    let z = if step == 1 {
                        let offset = ((q.x / 32 + q.y / 32 * 4) * 12288) as usize;
                        let k = offset + 2 * j as usize;
                        previous =
                            previous.wrapping_add(i16::from_le_bytes([data[k], data[k + 1]]));
                        assert_eq!(data[offset + 2048 + j as usize], chunk.body[j as usize]);
                        for layer in 0..9 {
                            assert_eq!(
                                data[offset + (3 + layer) * 1024 + j as usize],
                                chunk.cells[j as usize][layer]
                            );
                        }
                        previous
                    } else {
                        let k = ((q.x + q.y * 128) * 8) as usize;
                        // Check material and structure counts against the actual gameplay
                        // block, including bins that straddle a beach or forest edge.
                        let mut expected = [0u8; 6];
                        let first = j - (step / 2) * 33;
                        for y in 0..step {
                            for x in 0..step {
                                let c = chunk.cells[(first + y * 32 + x) as usize];
                                for (n, present) in expected.iter_mut().zip([
                                    c[5] == 10,
                                    c[0] == 18,
                                    c[4] != 255,
                                    c[2] != 255,
                                    c[1] != 255,
                                    c[6] != 255,
                                ]) {
                                    *n += u8::from(present);
                                }
                            }
                        }
                        assert_eq!(data[k + 2..k + 8], expected);
                        i16::from_le_bytes([data[k], data[k + 1]])
                    };
                    assert_eq!(z > 0, chunk.height[j as usize] > 0.);
                    assert!((z as f32 / 16. - chunk.height[j as usize]).abs() <= 0.063);
                }
            }
        }
    }
}

#[test]
fn coast_integrals_and_replay() {
    let w = World::new(42);
    let r = w.region(IVec2::ZERO).unwrap();
    let home = r.islands[0].home;
    let c = home.div_euclid(IVec2::splat(32)).to_array();
    let before = w.chunk(c).bytes();
    for step in [16, 32, 64, 128, 256, 512, 1024] {
        let side = if step == 1024 { 64 } else { 128 };
        let q = home.div_euclid(IVec2::splat(step));
        let page = q.div_euclid(IVec2::splat(side));
        let key = Page::new(step, page.to_array()).unwrap();
        let data = w.page(key);
        let local = q - page * side;
        let i = (local.x + local.y * side) as usize * 6;
        assert!(data[i + 4] > 0, "home has land coverage at {step} m");
        assert_eq!(data.len(), (side * side * 6) as usize);
    }
    assert_eq!(before, World::new(42).chunk(c).bytes());
}

#[test]
fn authored_stops_have_complete_chunks() {
    let w = World::new(1);
    for id in 0..10 {
        let bytes = w.page(Page::new(-2, [id, 0]).unwrap());
        let mut offset = 8;
        let mut furnished = false;
        for _ in 0..16 {
            let len = u32::from_le_bytes(bytes[offset..offset + 4].try_into().unwrap());
            assert!(matches!(len, 12288 | 14336));
            furnished |= len == 14336;
            offset += 4 + len as usize;
        }
        assert_eq!(offset, bytes.len());
        assert!(furnished);
    }
}

#[test]
fn chart_markers_match_authoritative_settlements() {
    use ew_terrain::{decoration::Paint, landscape::Landscape};
    let seed = 12345;
    let world = World::new(seed);
    let region = world.region(IVec2::ZERO).unwrap();
    let (island, paint) = region
        .islands
        .iter()
        .filter(|i| i.domain > 0)
        .find_map(|island| {
            let survey = Landscape::new(seed, &region, island, 1., 1., 12);
            let paint = Paint::new(seed, island, &survey.heights, &survey.ocean);
            (!paint.sites.is_empty()).then_some((island, paint))
        })
        .expect("this archipelago includes a settlement");
    let mut pages = std::collections::HashMap::new();
    for site in paint.sites {
        let center = island.origin + site.origin + site.size / 2;
        let tile = center.div_euclid(IVec2::splat(2048));
        let p = center - tile * 2048;
        let data = pages
            .entry(tile)
            .or_insert_with(|| world.page(Page::new(-1, tile.to_array()).unwrap()));
        let kind = match site.kind {
            "camp" => 0,
            "ruin" => 1,
            "outpost" => 2,
            _ => 3,
        };
        let row: Vec<_> = [p.x, p.y, kind, site.size.x * site.size.y]
            .into_iter()
            .flat_map(i32::to_le_bytes)
            .collect();
        assert_eq!(
            data.chunks_exact(16).filter(|s| *s == row).count(),
            1,
            "{}",
            site.name
        );
        let c = center.div_euclid(IVec2::splat(32));
        let local = center - c * 32;
        let chunk = world.chunk(c.to_array());
        let i = (local.x + local.y * 32) as usize;
        assert!(chunk.height[i] > 0., "marker for {} at sea", site.name);
        let q = center - island.origin;
        assert_eq!(
            chunk.cells[i],
            paint.cells[(q.x + q.y * island.side) as usize]
        );
    }
}
