use ew_terrain::{
    Page, World,
    region::{self, CIRCUMFERENCE, COLUMNS, HALF_ROWS},
};
use glam::{IVec2, ivec2};

#[test]
fn polar_station_is_wilderness_on_the_land_and_chart() {
    use ew_terrain::{decoration::Paint, landscape::Landscape};
    // There was a Sichuan-style winter station here at 80 S.
    let seed = 12345;
    let world = World::new(seed);
    let p = ivec2(741992, 174998);
    let region = world.region(ivec2(60, 14)).unwrap();
    let island = region
        .islands
        .iter()
        .filter(|i| i.domain > 0)
        .nth(1)
        .unwrap();
    let f = Landscape::new(&region, island, 1., 1., 12);
    assert_eq!(island.origin + ivec2(328, 214), p);
    assert_eq!(island.traditions, [0, 0]);
    assert!(Paint::survey(seed, island, &f.heights, &f.ocean).is_empty());
    let paint = Paint::new(seed, island, &f.heights, &f.ocean);
    assert!(paint.sites.is_empty());
    assert_eq!(paint.tradition, 0);
    for cell in paint.cells {
        assert_eq!(cell[1..5], [255; 4], "road or building: {cell:?}");
        assert_eq!(cell[7], 0);
        assert!(
            matches!(cell[8], 0 | 1 | 55..=58 | 61 | 123 | 208..=225 | 236..=239 | 248 | 250),
            "artificial fixture: {cell:?}"
        );
    }
    let tile = p.div_euclid(IVec2::splat(2048));
    assert!(
        world
            .page(Page::new(-1, tile.to_array()).unwrap())
            .is_empty()
    );
    let chunk = world.chunk(p.div_euclid(IVec2::splat(32)).to_array());
    let q = p.rem_euclid(IVec2::splat(32));
    assert!(chunk.height[(q.x + 32 * q.y) as usize] > 0.);
    assert_eq!(chunk.tradition, 0);
}

fn signs(raw: &[u8]) -> impl Iterator<Item = (i32, i32, u8, i32, u8, &str)> {
    assert_eq!(raw.len() % 24, 0);
    raw.chunks_exact(24).map(|row| {
        let get = |n: usize| i32::from(u16::from_le_bytes([row[n], row[n + 1]]));
        let name = std::str::from_utf8(&row[8..])
            .unwrap()
            .trim_end_matches('\0');
        assert!(name.bytes().all(|b| b.is_ascii_alphabetic() || b == b' '));
        assert!(row[6] != 0 || name.is_empty(), "camps stay unnamed");
        (get(0), get(2), row[6], get(4), row[7], name)
    })
}

#[test]
fn neighbouring_ruins_have_distinct_local_names() {
    // Both ruins used to read "Motu Oldgate" only 275 metres apart.
    let a = ivec2(-90659, -3396);
    let b = ivec2(-90621, -3668);
    let world = World::new(12345);
    let tile = a.div_euclid(IVec2::splat(2048));
    let raw = world.page(Page::new(-1, tile.to_array()).unwrap());
    let name = |p| {
        signs(&raw)
            .find(|s| s.2 == 1 && tile * 2048 + ivec2(s.0, s.1) == p)
            .expect("ruined district")
            .5
    };
    assert_ne!(name(a), name(b));
    for p in [a, b] {
        assert_eq!(name(p).split_whitespace().count(), 2);
    }
}

#[test]
fn upland_rice_holds_fresh_water_across_chunk_seams() {
    use std::collections::HashSet;
    let world = World::new(12345);
    let center = ivec2(612228, -13792);
    let mut wet = HashSet::new();
    let mut chunks = HashSet::new();
    let mut tufts = 0;
    let mut gate = None;
    for y in -12..=12 {
        for x in -12..=12 {
            let p = center + ivec2(x, y);
            let k = p.div_euclid(IVec2::splat(32));
            let c = world.chunk(k.to_array());
            let i = (p.x.rem_euclid(32) + 32 * p.y.rem_euclid(32)) as usize;
            let fixture = c.cells[i][8];
            if fixture == 231 {
                gate = Some(p);
            }
            if c.height[i] > 0. {
                assert!(c.height[i] > 100., "a high, rain-fed terrace");
                assert_ne!(fixture, 253);
                continue;
            }
            assert_eq!((c.body[i], c.cells[i][0]), (1, 1));
            tufts += usize::from(fixture == 253);
            wet.insert(p);
            chunks.insert(k);
        }
    }
    assert!(tufts >= 10 && chunks.len() >= 3);
    let mut queue = vec![gate.expect("sluice beside the header")];
    while let Some(pos) = queue.pop() {
        for delta in [IVec2::X, IVec2::NEG_X, IVec2::Y, IVec2::NEG_Y] {
            if wet.remove(&(pos + delta)) {
                queue.push(pos + delta);
            }
        }
    }
    assert!(wet.is_empty(), "all the beds connect to the same sluice");
}

#[test]
fn pier_crosses_a_chunk_boundary_without_filling_the_sea() {
    // A west-facing berth at Fig Wharf. Load the outer span before its road.
    let world = World::new(12345);
    let old = World::with_saved_islands(12345, [("32:-5/23".to_owned(), 58)].into());
    let bank = ivec2(390853, -60101);
    let survey = Page::new(256, [11, -2]).unwrap();
    assert_eq!(old.geography_id, world.geography_id);
    assert_eq!(old.page(survey), world.page(survey));
    let mut spans = Vec::new();
    for n in (0..=8).rev() {
        let p = bank - n * IVec2::X;
        let k = p.div_euclid(IVec2::splat(32)).to_array();
        let c = world.chunk(k);
        let i = (p.x.rem_euclid(32) + 32 * p.y.rem_euclid(32)) as usize;
        assert_eq!(world.domain(k), "island:32:-5/23");
        if n == 0 {
            assert!(c.height[i] > 0. && c.cells[i][1] == 2);
        } else {
            assert!(c.height[i] < 0.);
            assert_eq!((c.cells[i][0], c.body[i]), (1, 0));
            assert_eq!(c.cells[i][1], if n <= 7 { 14 } else { 255 });
            assert_eq!(old.chunk(k).cells[i][1], 255);
        }
        if n <= 7 {
            spans.push(p);
        }
    }
    for step in [4, 8] {
        let tile = bank.div_euclid(IVec2::splat(128 * step));
        let page = world.page(Page::new(step, tile.to_array()).unwrap());
        for p in &spans {
            let local = (*p - tile * (128 * step)) / step;
            let offset = (local.x + 128 * local.y) as usize * 8;
            assert!(page[offset + 6] > 0, "missing road at {p}");
        }
    }
}

#[test]
fn occupied_villages_keep_their_doorways_when_new_islands_expand() {
    use sha2::{Digest, Sha256};
    // Nine chunks across the former caravan court, captured on generation 58.
    let existing = World::with_saved_islands(12345, [("-50:-8/2".to_owned(), 58)].into());
    let fresh = World::new(12345);
    let p = ivec2(-613281, -102567);
    let center = p.div_euclid(IVec2::splat(32));
    let digest = |world: &World| {
        let mut h = Sha256::new();
        for dx in -1..=1 {
            for dy in -1..=1 {
                h.update(world.chunk([center.x + dx, center.y + dy]).bytes());
            }
        }
        format!("{:x}", h.finalize())
    };
    let original = digest(&existing);
    assert_eq!(
        original,
        "273ecf3470e7574d014e9f3c68d15d3434ce01042aa1204840eed10cbd4f82e6"
    );
    assert_ne!(original, digest(&fresh));
    assert_eq!(existing.homes(0), fresh.homes(0));
    let tile = p.div_euclid(IVec2::splat(2048));
    let page = Page::new(-1, tile.to_array()).unwrap();
    let raw = existing.page(page);
    let local = p - tile * 2048;
    let market = signs(&raw)
        .find(|s| ivec2(s.0, s.1) == local)
        .expect("original town");
    assert_eq!((market.2, market.3, market.4), (3, 36 * 28, 4));
    assert!(!market.5.is_empty());
}

#[test]
fn saved_trading_port_keeps_its_joinery_and_street() {
    use sha2::{Digest, Sha256};
    // Captured with the generation 57 server at the wheelwright's door.
    let existing = World::with_saved_islands(12345, [("0:0/3".to_owned(), 57)].into());
    let fresh = World::new(12345);
    let chunk = existing.chunk([71, -59]);
    assert_eq!(chunk.tradition, 127);
    assert_eq!(
        format!("{:x}", Sha256::digest(chunk.bytes())),
        "ba14dc2ecda9b19327007ac3ff4b1292ed70fee2a29cdf89b40905da02fe3c2e"
    );
    assert_ne!(chunk.bytes(), fresh.chunk([71, -59]).bytes());
    assert_eq!(existing.geography_id, fresh.geography_id);
    for (step, address) in [(0, [0, 0]), (-4, [0, 0]), (256, [0, -1])] {
        let page = Page::new(step, address).unwrap();
        assert_eq!(existing.page(page), fresh.page(page));
    }
    assert_eq!(existing.homes(0), fresh.homes(0));
    for y in -HALF_ROWS..HALF_ROWS {
        for x in -COLUMNS / 2..COLUMNS / 2 {
            assert_eq!(existing.plan(ivec2(x, y)), fresh.plan(ivec2(x, y)));
        }
    }
}

#[test]
fn date_line_and_polar_limits() {
    for seed in [1, 42, 99, 12345] {
        let world = World::new(seed);
        for y in -HALF_ROWS..=HALF_ROWS {
            for x in -COLUMNS / 2..COLUMNS / 2 {
                let a = ivec2(x, y);
                let p = world.plan(a).map(|b| (b.center, b.land_seed));
                assert_eq!(
                    p,
                    world
                        .plan(a + ivec2(COLUMNS, 0))
                        .map(|b| (b.center - ivec2(CIRCUMFERENCE, 0), b.land_seed))
                );
                if y.abs() == HALF_ROWS {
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
        let base = (side * side * 6) as usize;
        if step == 256 {
            // The pinned survey also carries the exact wet/dry vertices of
            // each occupied bin, even where this page's mean is below zero.
            let mut blocks = std::collections::BTreeMap::new();
            let records = data[base..].chunks_exact(258);
            assert!(records.remainder().is_empty());
            for record in records {
                let id = u16::from_le_bytes([record[0], record[1]]) as i32;
                assert!(id < side * side);
                assert!(blocks.insert(id, &record[2..]).is_none());
            }
            assert!(!blocks.is_empty());
            let start = page * side * 16;
            for (i, height) in r.heights.iter().enumerate() {
                let xy = ivec2(i as i32 % r.side, i as i32 / r.side);
                let pos = r.origin / region::STEP + xy - start;
                if pos.min_element() < 0 || pos.max_element() >= side * 16 {
                    continue;
                }
                let id = pos.x / 16 + (pos.y / 16) * side;
                let v = (pos.x % 16 + (pos.y % 16) * 16) as usize;
                let dry = blocks.get(&id).is_some_and(|block| block[v] >= 128);
                assert_eq!(dry, *height > 0., "coastal vertex at {pos}");
            }
        } else {
            assert_eq!(data.len(), base);
        }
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
            assert!(matches!(len, 12289 | 14337));
            furnished |= len == 14337;
            assert_eq!(bytes[offset + 4 + len as usize - 1], 0);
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
            let survey = Landscape::new(&region, island, 1., 1., 12);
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
        let mark = signs(data).filter(|s| {
            ivec2(s.0, s.1) == p
                && s.2 == kind
                && s.3 == site.size.x * site.size.y
                && s.4 == site.sign() as u8
        });
        assert_eq!(mark.count(), 1, "{}", site.name);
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

#[test]
fn prior_claim_keeps_the_original_chunk_and_chart() {
    use sha2::{Digest, Sha256};
    // Recorded with the v56 release fixture at the site of a new wetland.
    let existing = World::with_saved_islands(12345, [("0:0/0".to_owned(), 56)].into());
    let fresh = World::new(12345);
    assert_ne!(existing.geography_id, fresh.geography_id);
    let upgraded = World::with_saved_islands(
        12345,
        [("0:0/0".to_owned(), 56), ("0:0/3".to_owned(), 58)].into(),
    );
    assert_eq!(existing.geography_id, upgraded.geography_id);
    let key = Page::new(1, [23, 5]).unwrap();
    let c = existing.chunk([92, 23]).bytes();
    let p = existing.page(key);
    // The new protocol appends a music ID after the exact v56 payload.
    // Keep the original golden digest to catch any change to a saved tile.
    let (&tradition, original) = c.split_last().unwrap();
    assert!((1..=128).contains(&tradition));
    assert_eq!(
        format!("{:x}", Sha256::digest(original)),
        "6a6f6c6c9b29a1e78523a1f0ffd0b29e748692d4b2325d973498a00a26a6a185"
    );
    assert_eq!(
        format!("{:x}", Sha256::digest(&p)),
        "21220badf41af573c19bb603f8f921872fe774195f84687d0a49301e0de441e8"
    );
    assert_ne!(c, fresh.chunk([92, 23]).bytes());
    assert_ne!(p, fresh.page(key));
    assert_eq!(existing.homes(0), fresh.homes(0));
}

#[test]
fn larger_sheets_match_local_signs_and_skip_temporary_camps() {
    use std::collections::BTreeSet;
    let world = World::new(12345);
    let sheet = |tile: IVec2, step, span| {
        let raw = world.page(Page::new(step, tile.to_array()).unwrap());
        signs(&raw)
            .map(|(x, y, kind, area, symbol, name)| {
                (
                    x + tile.x * span,
                    y + tile.y * span,
                    kind,
                    area,
                    symbol,
                    name.to_owned(),
                )
            })
            .collect::<BTreeSet<_>>()
    };
    let tile = ivec2(172343, 39610).div_euclid(IVec2::splat(4096));
    // Exercise the cheaper preflight before a full survey can warm it.
    let permanent = sheet(tile, -5, 4096);
    let mut local = BTreeSet::new();
    for y in 0..2 {
        for x in 0..2 {
            local.extend(sheet(tile * 2 + ivec2(x, y), -1, 2048));
        }
    }
    assert!(permanent.iter().any(|s| s.4 != 0));
    assert!(permanent.iter().any(|s| !s.5.is_empty()));
    assert!(local.iter().any(|s| s.2 == 0));
    local.retain(|s| s.2 != 0);
    assert_eq!(permanent, local);
    assert_eq!(permanent, sheet(tile, -5, 4096));
}

#[test]
fn existing_farm_keeps_its_generation_59_headland() {
    use sha2::{Digest, Sha256};
    // A rice settlement with a new adjoining market garden. Recorded
    // across 25 chunks with the shipping generation 59 terrain library.
    let old = World::with_saved_islands(12345, [("50:-1/15".to_owned(), 59)].into());
    let new = World::new(12345);
    let center = ivec2(612228, -13792).div_euclid(IVec2::splat(32));
    let mut digest = Sha256::new();
    let mut beds = 0;
    for dx in -2..=2 {
        for dy in -2..=2 {
            let chunk = [center.x + dx, center.y + dy];
            digest.update(old.chunk(chunk).bytes());
            beds += new
                .chunk(chunk)
                .cells
                .iter()
                .filter(|c| c[2] == 15 && matches!(c[8], 41 | 44))
                .count();
        }
    }
    assert_eq!(
        format!("{:x}", digest.finalize()),
        "2ef4152c2e1909b5bf22f38739e496a2f9e32586217bc24f5488c782a1e3e9cf"
    );
    assert!(beds >= 8);
    assert_eq!(old.geography_id, new.geography_id);
}

#[test]
fn page_dependencies_track_local_changes_and_ignore_settlement_versions() {
    let version = |id: &str, v| {
        World::with_saved_islands(12345, [("0:0/0".to_owned(), 56), (id.to_owned(), v)].into())
    };
    let base = version("0:0/1", 57);
    let new_streets = version("0:0/1", 59);
    let keys = base.survey_keys();
    assert_eq!(keys.len(), 578);
    assert!(keys == new_streets.survey_keys());
    let other = version("ocean:42:18", 56);
    let changed = other.survey_keys();
    assert_eq!(keys[576], changed[576]);
    let delta = (0..576).filter(|&i| keys[i] != changed[i]).count();
    assert!((1..576).contains(&delta), "changed {delta} coasts");
    for different in [false, true] {
        let i = (0..576)
            .find(|&i| (keys[i] != changed[i]) == different)
            .unwrap() as i32;
        let key = Page::new(256, [i % 48 - 24, i / 48 - 6]).unwrap();
        assert_eq!(base.page(key) != other.page(key), different, "page {i}");
    }
}
