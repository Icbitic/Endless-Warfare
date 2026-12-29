//! Fixed geographic ownership. Reservations are immutable. The coastal belt,
//! shallow shelves and enclosed lagoons expand only from connected sources.
use crate::region::*;
use glam::{IVec2, ivec2};
use std::{cmp::Reverse, collections::BinaryHeap};
pub struct Partition {
    origin: IVec2,
    side: i32,
    pub owners: Vec<i32>,
}
impl Partition {
    pub fn owner(&self, c: IVec2) -> i32 {
        let p = c - self.origin;
        if inside(p, self.side) {
            self.owners[index(p, self.side)]
        } else {
            0
        }
    }
    pub fn build(r: &Region) -> Self {
        let origin = r.chunk_origin - IVec2::splat(38);
        let s = r.chunk_side + 76;
        let n = (s * s) as usize;
        let mut owners = vec![0; n];
        for a in r.islands.iter().filter(|a| a.domain > 0) {
            for &c in &a.chunks {
                owners[index(c - origin, s)] = a.domain
            }
        }
        // Ownership is conservative at chunk scale. A reservation includes
        // the warp apron, so the belt also covers the final waterline even
        // where it crosses a chunk boundary. Every chunk centre is already
        // an exact vertex of the 16-cell regional elevation field.
        let reserved: Vec<_> = owners.iter().map(|&owner| owner != 0).collect();
        let distances = distance(&reserved, s, 24);
        let mut mask = vec![false; n];
        for i in 0..n {
            let d = distances[i];
            if d <= 36 {
                mask[i] = true
            } else if d <= 576 {
                let p = ((origin + xy(i, s)) * 32 + IVec2::splat(16) - r.origin) / STEP;
                let mean = square(2)
                    .map(|q| {
                        let v = p + 2 * q;
                        if inside(v, r.side) {
                            (-r.heights[index(v, r.side)] as f64).max(0.)
                        } else {
                            1000.
                        }
                    })
                    .sum::<f64>()
                    / 25.;
                mask[i] = d as f64 / 576. + (mean / 300.).powi(2) <= 1.;
            }
        }
        close(&mut mask, s, 12);
        assign(&mut owners, &mask, s);
        Self {
            origin,
            side: s,
            owners,
        }
    }
}
// Separable, truncated squared Euclidean distance transform.
pub fn distance(mask: &[bool], s: i32, r: i32) -> Vec<i32> {
    let max = r * r + 1;
    let mut x = vec![max; mask.len()];
    for (i, &v) in mask.iter().enumerate() {
        if v {
            let p = xy(i, s);
            for d in -r.min(p.x)..=r.min(s - 1 - p.x) {
                let j = (i as i32 + d) as usize;
                x[j] = x[j].min(d * d);
            }
        }
    }
    let mut out = vec![max; mask.len()];
    for (i, &cost) in x.iter().enumerate() {
        if cost >= max {
            continue;
        }
        let y = i as i32 / s;
        let height = mask.len() as i32 / s;
        for d in -r.min(y)..=r.min(height - 1 - y) {
            let j = (i as i32 + d * s) as usize;
            out[j] = out[j].min(cost + d * d)
        }
    }
    out
}
pub fn close(mask: &mut [bool], s: i32, r: i32) -> usize {
    let mut passes = 0;
    loop {
        passes += 1;
        let mut seen = vec![false; mask.len()];
        let mut changed = false;
        for i in 0..mask.len() {
            if seen[i] || !mask[i] {
                continue;
            }
            let mut queue = vec![i];
            seen[i] = true;
            let mut lo = xy(i, s);
            let mut hi = lo;
            let mut cur = 0;
            while cur < queue.len() {
                let v = queue[cur];
                cur += 1;
                let p = xy(v, s);
                lo = lo.min(p);
                hi = hi.max(p);
                for j in adjacent(v, s, mask.len()) {
                    if mask[j] && !seen[j] {
                        seen[j] = true;
                        queue.push(j)
                    }
                }
            }
            let origin = lo - IVec2::splat(r + 1);
            let dim = hi - lo + IVec2::splat(2 * r + 3);
            let side = dim.x;
            let mut part = vec![false; (side * dim.y) as usize];
            for j in queue {
                part[index(xy(j, s) - origin, side)] = true
            }
            let outside: Vec<_> = distance(&part, side, r)
                .iter()
                .map(|&x| x > r * r)
                .collect();
            let edge = distance(&outside, side, r);
            for y in lo.y..=hi.y {
                for x in lo.x..=hi.x {
                    let p = ivec2(x, y);
                    let j = index(p, s);
                    if !mask[j] && edge[index(p - origin, side)] > r * r {
                        changed = true;
                        mask[j] = true
                    }
                }
            }
        }
        let mut water = Vec::new();
        seen.copy_from_slice(mask);
        let width = s as usize;
        let n = mask.len();
        for i in (0..width)
            .flat_map(|x| [x, n - width + x])
            .chain((0..n).step_by(width).flat_map(|i| [i, i + width - 1]))
        {
            if !seen[i] {
                seen[i] = true;
                water.push(i)
            }
        }
        while let Some(i) = water.pop() {
            for j in adjacent(i, s, mask.len()) {
                if !seen[j] {
                    seen[j] = true;
                    water.push(j)
                }
            }
        }
        for (v, b) in mask.iter_mut().zip(seen) {
            if !b {
                *v = true;
                changed = true
            }
        }
        if !changed {
            return passes;
        }
    }
}
pub fn assign(owners: &mut [i32], mask: &[bool], s: i32) {
    let mut best = vec![(i64::MAX, 0); mask.len()];
    let mut heap = BinaryHeap::new();
    let offer = |i, root, owners: &[i32], heap: &mut BinaryHeap<_>, best: &mut [(i64, i32)]| {
        for j in adjacent(i, s, mask.len()) {
            if !mask[j] || owners[j] != 0 {
                continue;
            }
            let d = (xy(j, s) - xy(root, s)).as_i64vec2().length_squared();
            if (d, owners[i]) < best[j] {
                best[j] = (d, owners[i]);
                heap.push(Reverse((d, owners[i], j, root)))
            }
        }
    };
    for i in 0..owners.len() {
        if owners[i] != 0 {
            offer(i, i, owners, &mut heap, &mut best)
        }
    }
    while let Some(Reverse((_, id, j, root))) = heap.pop() {
        if owners[j] != 0 {
            continue;
        }
        owners[j] = id;
        offer(j, root, owners, &mut heap, &mut best)
    }
}

pub fn adjacent(i: usize, s: i32, n: usize) -> impl Iterator<Item = usize> {
    let w = s as usize;
    let x = i % w;
    [i.wrapping_sub(1), i + 1, i.wrapping_sub(w), i + w]
        .into_iter()
        .enumerate()
        .filter(move |&(k, j)| j < n && !(k == 0 && x == 0 || k == 1 && x + 1 == w))
        .map(|(_, j)| j)
}
