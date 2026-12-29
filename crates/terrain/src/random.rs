use glam::IVec2;
use sha2::{Digest, Sha256};

// PCG XSH-RR with an independent stream for each feature and generation pass.
pub struct Rng(u64);
impl Rng {
    pub fn new(seed: u64) -> Self {
        let mut rng = Self(0);
        rng.next_u32();
        rng.0 = rng.0.wrapping_add(seed);
        rng.next_u32();
        rng
    }
    pub fn region(seed: i64, at: IVec2, stage: &str) -> Self {
        let hash = Sha256::digest(format!("{seed}:{}:{}:{stage}", at.x, at.y));
        Self::new(u64::from_be_bytes(hash[..8].try_into().unwrap()) >> 4)
    }
    pub fn next_u32(&mut self) -> u32 {
        let old = self.0;
        self.0 = old
            .wrapping_mul(6364136223846793005)
            .wrapping_add(2885390081777926815);
        (((old >> 18 ^ old) >> 27) as u32).rotate_right((old >> 59) as u32)
    }
    pub fn int(&mut self, a: i32, b: i32) -> i32 {
        if a == b {
            return a;
        }
        let bound = a.abs_diff(b) + 1;
        loop {
            let v = self.next_u32();
            if v >= bound.wrapping_neg() % bound {
                return a.min(b) + (v % bound) as i32;
            }
        }
    }
    pub fn unit(&mut self) -> f32 {
        let n = self.next_u32();
        if n == 0 {
            return 0.0;
        }
        ((self.next_u32() | 0x80000001) as f32) * f32::from_bits((95 - n.leading_zeros()) << 23)
    }
    pub fn range(&mut self, lo: f64, hi: f64) -> f64 {
        let a = lo as f32;
        (self.unit() * (hi as f32 - a) + a) as f64
    }
}
pub fn hash(x: i32, y: i32, seed: i32) -> u32 {
    let v = ((x as u32).wrapping_mul(73856093)
        ^ (y as u32).wrapping_mul(19349663)
        ^ (seed as u32).wrapping_mul(83492791))
        & 0x7fffffff;
    let v = (v ^ (v >> 16)).wrapping_mul(0x45d9f3b) & 0x7fffffff;
    v ^ (v >> 16)
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reference_stream() {
        let mut r = Rng::new(12345);
        assert_eq!(r.next_u32(), 1321476956);
        assert_eq!(r.next_u32(), 17539747);
        assert_eq!(r.unit(), 0.666673);
        assert_eq!(r.range(2., 7.), 2.1154096126556396);
        let mut r = Rng::region(12345, IVec2::ZERO, "regional-geography-v3");
        assert_eq!(r.int(0, i32::MAX), 312092171);
        assert_eq!(r.int(0, i32::MAX), 1462675951);
    }
}
