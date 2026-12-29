//! Wall clock probes of production code. Run with --release and one thread.
use ew_terrain::World;
use std::{hint::black_box, time::Instant};
fn elapsed<T>(f: impl FnOnce() -> T) -> (T, f64) {
    let start = Instant::now();
    let v = black_box(f());
    (v, start.elapsed().as_secs_f64() * 1e3)
}
fn main() {
    for seed in [12345, 42, 77, 99, 1, 5] {
        let w = World::new(seed);
        let (homes, region) = elapsed(|| w.homes(0));
        let p = &homes[0]["center"];
        let [x, y] = serde_json::from_value::<[i32; 2]>(p.clone())
            .unwrap()
            .map(|i| i.div_euclid(32));
        let (chunk, first) = elapsed(|| w.chunk([x, y]));
        let trees = chunk.cells.iter().filter(|c| c[5] == 10).count();
        let (_, view) = elapsed(|| {
            for j in -2..=2 {
                for i in -2..=2 {
                    black_box(w.chunk([x + i, y + j]));
                }
            }
        });
        let (_, hits) = elapsed(|| {
            for _ in 0..10000 {
                black_box(w.chunk([x, y]));
            }
        });
        let (_, ownership) = elapsed(|| {
            for i in 0..32 {
                black_box(w.domain([x + i, y]));
            }
        });
        println!(
            "seed={seed} region={region:.1}ms first={first:.1}ms trees={trees} surrounding24={view:.1}ms hot={:.0}ns coast32={ownership:.1}ms",
            hits * 100.
        );
    }
}
