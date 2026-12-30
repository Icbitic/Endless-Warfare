use super::*;
use crate::decoration::Climate;
use std::borrow::Cow;

#[test]
fn market_moves_to_the_village_side_of_a_blocked_approach() {
    let first = ivec2(96, 70);
    let alternate = ivec2(50, 74);
    for with_alternate in [false, true] {
        let mut t = crate::sites::tests::plain();
        let village = sites::exhibit(&mut t, "wheelwright");
        t.center = ivec2(20, 106); // Keep the protected start off the road.
        // A full-height barrier prevents roads from reaching the first plot.
        for y in 0..t.side {
            t.h.to_mut()[index(ivec2(74, y), t.side)] = 12.;
        }
        let choice = if with_alternate { alternate } else { first };
        t.dry = vec![index(choice, t.side)];
        let original = t.cells.clone();
        let center = market_site(&mut t, first, &[village], &mut Rng::new(1203));
        assert_eq!(center, choice);
        for (i, &c) in t.cells.iter().enumerate() {
            if original[i][1..] != EMPTY[1..] {
                assert_eq!(c, original[i]);
            }
            if xy(i, t.side).x >= 74 && c != original[i] {
                assert!(!with_alternate);
                assert_eq!(c[1..7], EMPTY[1..7]);
            }
        }
        assert!(
            t.cells.iter().enumerate().any(|(i, c)| {
                let p = xy(i, t.side);
                p.y > 50 && matches!(c[8], 196 | 197)
            }) == with_alternate
        );
        if !with_alternate {
            assert!(t.cells[index(first, t.side)][8] > 1);
        }
    }
}

#[test]
fn every_layout_fits_its_reserved_space_and_has_valid_layers() {
    use History::*;
    let island = Island {
        traditions: [0; 2],
        home: IVec2::ZERO,
        origin: IVec2::ZERO,
        side: 32,
        chunks: vec![],
        samples: 0,
        code: 1,
        domain: 1,
        seed: 42,
    };
    let land = [0, 255, 255, 255, 255, 255, 255, 0, 0];
    let mut t = Terrain {
        pass: crate::decoration::Pass::Current,
        history: None,
        seed: 12345,
        island: Cow::Borrowed(&island),
        side: 32,
        h: Cow::Borrowed(&[8.; 1024]),
        ocean: &[0; 1024],
        coast: vec![4; 1024],
        pool: vec![12; 1024],
        moisture: vec![0.6; 1024],
        center: IVec2::ZERO,
        cells: vec![land; 1024],
        dry: (0..1024).collect(),
        clear: 0,
        climate: Climate::at(IVec2::ZERO, 12345),
    };
    let mut rng = Rng::new(12345);
    let mut seen = [false; 256];
    for seed in 0..80 {
        t.climate = Climate::at(ivec2(0, (seed % 5) * 19000), 12345);
        for story in [Mine, Orchard, Storm, Caldera, Wild, Port, Sanctuary] {
            for trace in [None, Some(0), Some(1), Some(2)] {
                t.cells.fill(land);
                t.h = Cow::Borrowed(&[8.; 1024]);
                let center = IVec2::splat(16);
                let mut patch = Patch::new(&mut t, center, &mut rng);
                if let Some(k) = trace {
                    patch.trace(story, k);
                } else {
                    patch.compose(story);
                }
                let bound = if trace.is_some() { 5 } else { story.radius() };
                for (i, c) in t.cells.iter().enumerate() {
                    if *c == land {
                        continue;
                    }
                    assert!(
                        (xy(i, t.side) - center).abs().max_element() <= bound,
                        "{story:?} exceeds reserved radius"
                    );
                    assert_eq!(t.h[i] <= 0., c[0] == 1);
                    if c[0] == 1 {
                        assert!(c[1..7] == [255; 6] && c[8] <= 1);
                    }
                    if (128..208).contains(&c[8]) {
                        assert!(c[7] > 0 && (c[2] != 255 || c[4] == 9));
                    }
                    if c[8] >= 208 {
                        assert_eq!(c[7], 0);
                    }
                    seen[c[8] as usize] = true;
                }
            }
        }
    }
    for (id, &used) in seen.iter().enumerate().take(253).skip(226) {
        assert!(used, "unused drawing {id}");
    }
}
