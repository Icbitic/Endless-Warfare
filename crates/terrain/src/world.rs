use crate::{
    archipelago::{BELT, Layout},
    decoration::{self, Paint},
    domain::Partition,
    landscape::Landscape,
    region::*,
    sites::commons::{DECK, PIER_REACH},
    surface::Surface,
};
use glam::{IVec2, ivec2};
use lru::LruCache;
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, HashMap},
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
mod names;
pub use map::Page;
pub struct World {
    /// Reservation component of the disk chart key. Only the seabed, region
    /// names and 256 m survey are archived. Never key local data on this.
    pub geography_id: String,
    seabed: Arc<crate::seabed::Seabed>,
    layout: Layout,
    atlas: Cache<IVec2, map::Atlas>,
    seed: i64,
    saved: BTreeMap<String, i32>,
    prior_routes: HashMap<IVec2, [u8; 2]>,
    regions: Cache<IVec2, Option<Arc<Region>>>,
    partitions: Cache<IVec2, Partition>,
    features: Cache<(IVec2, i32), Landscape>,
    decoration: Cache<(IVec2, i32), Paint>,
    signs: Cache<(IVec2, i32), Vec<map::Marker>>,
    chunks: Cache<IVec2, Chunk>,
}

fn prefix(addr: IVec2) -> String {
    format!("{}:{}", identity(addr).x, addr.y)
}
impl World {
    pub fn new(seed: i64) -> Self {
        Self::with_saved_islands(seed, BTreeMap::new())
    }
    pub fn with_saved_islands(seed: i64, saved: BTreeMap<String, i32>) -> Self {
        // Only generation 56 predates the expanded geography. Replaying a
        // generation 57 port must never move a coastline or another claim.
        let original_islands = saved
            .iter()
            .filter(|&(_, v)| *v == 56)
            .map(|(id, _)| id.clone())
            .collect();
        let layout = Layout::new(seed, &original_islands);
        let prior_routes = if saved.values().any(|v| *v == 57) {
            crate::traditions::saved_routes(seed, &layout)
        } else {
            HashMap::new()
        };
        use sha2::{Digest, Sha256};
        // Key the survey on the same reservations used by the layout and
        // seabed. Later settlements keep their streets, but their claims
        // do not change these pages. Preserve the sorted v56 encoding.
        let pinned: Vec<_> = saved
            .keys()
            .filter(|id| original_islands.contains(*id))
            .map(|id| format!("56:{id}"))
            .collect();
        let geography_id = format!("{:x}", Sha256::digest(pinned.join("\n")));
        Self {
            geography_id,
            seed,
            seabed: Arc::new(crate::seabed::Seabed::new(
                seed as i32,
                &layout,
                !original_islands.is_empty(),
            )),
            atlas: Cache::new(layout.homes.len().max(1)),
            layout,
            saved,
            prior_routes,
            regions: Cache::new(8),
            partitions: Cache::new(8),
            features: Cache::new(12),
            decoration: Cache::new(8),
            signs: Cache::new(512),
            chunks: Cache::new(512),
        }
    }
    pub fn stats(&self) -> Value {
        json!({"atlas":self.atlas.stats(|a|a.bytes()),"regions":self.regions.stats(|r|r.as_ref().map_or(0,|r|r.heights.len()*8+r.owners.len()*4)),
        "partitions":self.partitions.stats(|p|p.owners.len()*4),"features":self.features.stats(|f|f.heights.len()*9),
        "signs":self.signs.stats(|v| std::mem::size_of_val(v.as_slice())),
        "decoration":self.decoration.stats(Paint::bytes),"chunks":self.chunks.stats(|_|std::mem::size_of::<Chunk>())})
    }
    pub fn region(&self, addr: IVec2) -> Option<Arc<Region>> {
        self.regions
            .get(addr, || {
                self.layout.get(addr).map(|p| {
                    let mut region = Region::new(p, Arc::clone(&self.seabed));
                    for island in &mut region.islands {
                        if self.saved_version(addr, island) == Some(57) {
                            island.traditions = self.prior_routes[&identity(addr)];
                        } else {
                            island.traditions[1] = crate::traditions::border(&self.layout, island);
                        }
                    }
                    Arc::new(region)
                })
            })
            .as_ref()
            .clone()
    }
    fn near(&self, c: IVec2, margin: i32) -> Option<Arc<Region>> {
        let p = c * 32 + IVec2::splat(16);
        self.region(self.layout.covering(p, margin)?)
    }
    pub fn plan(&self, key: IVec2) -> Option<Parameters> {
        self.layout.get(key)
    }
    pub fn group_count(&self) -> usize {
        self.layout.homes.len()
    }
    pub fn homes(&self, n: usize) -> Value {
        let Some(&addr) = self.layout.homes.get(n) else {
            return json!([]);
        };
        let Some(r) = self.region(addr) else {
            return json!([]);
        };
        let name = prefix(addr);
        Value::Array(r.islands.iter().filter(|i|i.domain>0 && i.traditions[0]!=0).map(|i|json!({
            "center":i.home.to_array(),"archipelago":name,"island":format!("{}/{}",name,i.code-1)
        })).collect())
    }
    pub fn domain(&self, coords: [i32; 2]) -> String {
        let c = IVec2::from_array(coords);
        if let Some(r) = self.near(c, BELT) {
            let a = r.key;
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
    fn saved_version(&self, addr: IVec2, island: &Island) -> Option<i32> {
        if self.saved.is_empty() {
            return None;
        }
        self.saved
            .get(&format!("{}/{}", prefix(addr), island.code - 1))
            .copied()
    }
    fn paint(&self, region: &Region, island: &Island, landscape: &Landscape) -> Arc<Paint> {
        self.decoration.get((region.center, island.code), || {
            Paint::build(
                self.seed,
                island,
                &landscape.heights,
                &landscape.ocean,
                match self.saved_version(region.key, island) {
                    Some(56) => decoration::Pass::Original,
                    Some(57) => decoration::Pass::Ports,
                    Some(58) => decoration::Pass::Regional,
                    Some(59) => decoration::Pass::Settled,
                    _ => decoration::Pass::Current,
                },
            )
        })
    }
    fn build_chunk(&self, origin: IVec2, r: Option<&Region>) -> Chunk {
        let mut out = Chunk::default();
        let mut surface = Surface::new(&self.seabed, r);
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
                    .get(key, || Landscape::new(r, island, 1., 1., 12));
                let mut paint = None;
                let waterfront = crate::sites::may_have_sites(island, true);
                for y in (-delta.y).max(0)..(island.side - delta.y).min(32) {
                    for x in (-delta.x).max(0)..(island.side - delta.x).min(32) {
                        let v = ivec2(x, y);
                        let j = index(v + delta, island.side);
                        let i = index(v, 32);
                        let z = f.heights[j];
                        if f.ocean[j] != 0 {
                            if out.cells[i][0] == 1 && out.body[i] == 0 {
                                out.height[i] = out.height[i].max(z);
                                // A pier can end in an entirely marine chunk.
                                // Open water beyond its reach needs no site pass.
                                if waterfront && f.distance[j] <= PIER_REACH as f32 {
                                    let d = paint.get_or_insert_with(|| self.paint(r, island, &f));
                                    if d.cells[j][1] == DECK {
                                        out.cells[i][1] = DECK;
                                    }
                                }
                            }
                            continue;
                        }
                        let d = paint.get_or_insert_with(|| self.paint(r, island, &f));
                        out.height[i] = d.heights(&f.heights)[j];
                        out.body[i] = u8::from(out.height[i] <= 0.);
                        out.cells[i] = d.cells[j];
                        out.tradition = d.tradition;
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
    /// Zero for open sea and uninhabited islands.
    pub tradition: u8,
}
impl Default for Chunk {
    fn default() -> Self {
        Self {
            height: [-1.; AREA],
            body: [0; AREA],
            cells: [EMPTY; AREA],
            tradition: 0,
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
        let mut data = Vec::with_capacity(14 * AREA + 1);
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
        data.push(self.tradition);
        data
    }
}
