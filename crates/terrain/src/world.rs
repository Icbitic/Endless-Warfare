use crate::{
    decoration::Paint, domain::Partition, landscape::Landscape, region::*, surface::Surface,
};
use glam::{IVec2, ivec2};
use lru::LruCache;
use serde_json::{Value, json};
use std::{
    hash::Hash,
    sync::{Arc, Mutex, OnceLock},
};

// Per-key publication. Never hold the LRU lock while building nested fields.
type Entry<V> = Arc<OnceLock<Arc<V>>>;
struct Cache<K, V>(Mutex<LruCache<K, Entry<V>>>);
impl<K: Eq + Hash, V> Cache<K, V> {
    fn new(n: usize) -> Self {
        Self(Mutex::new(LruCache::new(n.try_into().unwrap())))
    }
    fn get(&self, k: K, build: impl FnOnce() -> V) -> Arc<V> {
        let slot = self
            .0
            .lock()
            .unwrap()
            .get_or_insert(k, Entry::default)
            .clone();
        slot.get_or_init(|| Arc::new(build())).clone()
    }
    fn stats(&self, size: impl Fn(&V) -> usize) -> Value {
        let entries = self.0.lock().unwrap();
        let bytes = entries
            .iter()
            .filter_map(|(_, x)| x.get())
            .map(|x| size(x))
            .sum::<usize>();
        json!({"entries":entries.len(),"capacity":entries.cap().get(),"packed_bytes":bytes})
    }
}

mod map;
pub use map::Page;
pub struct World {
    atlas: Cache<IVec2, map::Atlas>,
    seed: i64,
    regions: Cache<IVec2, Option<Arc<Region>>>,
    partitions: Cache<IVec2, Partition>,
    features: Cache<(IVec2, i32), Landscape>,
    decoration: Cache<(IVec2, i32), Paint>,
    chunks: Cache<IVec2, Chunk>,
}

fn prefix(addr: IVec2) -> String {
    format!("{}:{}", (addr.x + 16).rem_euclid(32) - 16, addr.y)
}
impl World {
    pub fn new(seed: i64) -> Self {
        Self {
            seed,
            atlas: Cache::new(256),
            regions: Cache::new(8),
            partitions: Cache::new(8),
            features: Cache::new(12),
            decoration: Cache::new(8),
            chunks: Cache::new(512),
        }
    }
    pub fn stats(&self) -> Value {
        json!({"atlas":self.atlas.stats(|a|a.bytes()),"regions":self.regions.stats(|r|r.as_ref().map_or(0,|r|r.heights.len()*8+r.owners.len()*4)),
        "partitions":self.partitions.stats(|p|p.owners.len()*4),"features":self.features.stats(|f|f.heights.len()*9),
        "decoration":self.decoration.stats(|d|d.cells.len()*9),"chunks":self.chunks.stats(|_|std::mem::size_of::<Chunk>())})
    }
    pub fn region(&self, addr: IVec2) -> Option<Arc<Region>> {
        self.regions
            .get(addr, || {
                Parameters::at(self.seed, addr).map(|p| Arc::new(Region::new(p)))
            })
            .as_ref()
            .clone()
    }
    fn near(&self, c: IVec2, margin: i32) -> Option<Arc<Region>> {
        let p = c * 32 + IVec2::splat(16);
        let a = address(p);
        for d in square(1) {
            let addr = a + d;
            if (p - addr * SPAN).abs().max_element() > REACH + margin + 6000 {
                continue;
            }
            if let Some((center, _)) = plan(addr, self.seed)
                && (p - center).as_vec2().length_squared() <= ((REACH + margin).pow(2)) as f32
            {
                return self.region(addr);
            }
        }
        None
    }
    pub fn homes(&self, n: usize) -> Value {
        let Some(addr) = spiral(n) else {
            return json!([]);
        };
        let Some(r) = self.region(addr) else {
            return json!([]);
        };
        let name = prefix(addr);
        Value::Array(r.islands.iter().filter(|i|i.domain>0).map(|i|json!({
            "center":i.home.to_array(),"archipelago":name,"island":format!("{}/{}",name,i.code-1)
        })).collect())
    }
    pub fn domain(&self, coords: [i32; 2]) -> String {
        let c = IVec2::from_array(coords);
        if let Some(r) = self.near(c, 864) {
            let a = address(r.center);
            let p = c - r.chunk_origin;
            let mut owner = if inside(p, r.chunk_side) {
                r.owners[index(p, r.chunk_side)]
            } else {
                0
            };
            if owner == 0 {
                owner = self.partitions.get(a, || Partition::build(&r)).owner(c)
            }
            if owner > 0 {
                return format!("island:{}/{}", prefix(a), owner - 1);
            }
        }
        format!("ocean:{}:{}", c.x.div_euclid(32), c.y.div_euclid(32))
    }
    pub fn chunk(&self, coords: [i32; 2]) -> Arc<Chunk> {
        let c = IVec2::from_array(coords);
        self.chunks
            .get(c, || self.build_chunk(c * 32, self.near(c, 64).as_deref()))
    }
    fn build_chunk(&self, origin: IVec2, r: Option<&Region>) -> Chunk {
        let mut out = Chunk::default();
        let mut surface = Surface::new(self.seed, r);
        for (i, z) in out.height.iter_mut().enumerate() {
            *z = surface.sample(origin + xy(i, 32), 1.).0.min(-1.);
        }
        if let Some(r) = r {
            for island in &r.islands {
                let delta = origin - island.origin;
                if delta.max_element() >= island.side || delta.min_element() <= -32 {
                    continue;
                }
                let key = (r.center, island.code);
                let f = self
                    .features
                    .get(key, || Landscape::new(self.seed, r, island, 1., 1., 12));
                let mut paint = None;
                for y in (-delta.y).max(0)..(island.side - delta.y).min(32) {
                    for x in (-delta.x).max(0)..(island.side - delta.x).min(32) {
                        let v = ivec2(x, y);
                        let j = index(v + delta, island.side);
                        let i = index(v, 32);
                        let z = f.heights[j];
                        if f.ocean[j] != 0 {
                            if out.cells[i][0] == 1 && out.body[i] == 0 {
                                out.height[i] = out.height[i].max(z)
                            }
                            continue;
                        }
                        out.height[i] = z;
                        out.body[i] = u8::from(z <= 0.);
                        let d = paint.get_or_insert_with(|| {
                            self.decoration
                                .get(key, || Paint::new(self.seed, island, &f.heights, &f.ocean))
                        });
                        out.cells[i] = d.cells[j];
                    }
                }
            }
        }
        out
    }
}
const AREA: usize = 32 * 32;
pub type Cell = [u8; 9]; // ground, six object layers, finish, fixture
pub const EMPTY: Cell = [1, 255, 255, 255, 255, 255, 255, 0, 0];
#[derive(Clone)]
pub struct Chunk {
    pub height: [f32; AREA],
    pub body: [u8; AREA],
    pub cells: [Cell; AREA],
}
impl Default for Chunk {
    fn default() -> Self {
        Self {
            height: [-1.; AREA],
            body: [0; AREA],
            cells: [EMPTY; AREA],
        }
    }
}
fn local(x: i32, y: i32) -> usize {
    ((y & 31) * 32 + (x & 31)) as usize
}
impl Chunk {
    pub fn ground(&self, x: i32, y: i32) -> usize {
        self.cells[local(x, y)][0] as usize
    }
    pub fn edit(&mut self, [x, y, layer, tile]: [i32; 4]) {
        let c = &mut self.cells[local(x, y)];
        if layer != 6 && c[layer as usize] != tile as u8 {
            c[7..].fill(0)
        }
        c[layer as usize] = tile as u8;
    }
    pub fn bytes(&self) -> Vec<u8> {
        let mut data = Vec::with_capacity(14 * AREA);
        for h in self.height {
            data.extend(h.to_le_bytes())
        }
        data.extend(self.body);
        let n = if self.cells.iter().any(|c| c[7] != 0 || c[8] != 0) {
            9
        } else {
            7
        };
        for p in 0..n {
            data.extend(self.cells.iter().map(|c| c[p]))
        }
        data
    }
}
