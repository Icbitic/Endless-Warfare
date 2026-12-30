use crate::{
    archipelago::{BELT, Layout},
    decoration::{self, Paint, Plan},
    domain::Partition,
    landscape::Landscape,
    region::*,
    runtime::{Layer, Runtime},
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

mod keys;
mod map;
mod names;
pub use map::Page;
pub struct World {
    /// Legacy whole-world chart identity. New archives use survey_keys.
    pub geography_id: String,
    runtime: Runtime,
    bed_key: [u8; 32],
    chunk_key: sha2::Sha256,
    survey_keys: OnceLock<Vec<String>>,
    seabed: Arc<crate::seabed::Seabed>,
    layout: Layout,
    atlas: Cache<IVec2, map::Atlas>,
    seed: i64,
    saved: BTreeMap<String, i32>,
    prior_routes: HashMap<IVec2, [u8; 2]>,
    regions: Cache<IVec2, Option<Arc<Region>>>,
    partitions: Cache<IVec2, Partition>,
    features: Cache<(IVec2, i32), Landscape>,
    decoration: Cache<(IVec2, i32), Plan>,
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
        Self::with_runtime(seed, saved, Runtime::default())
    }
    pub fn with_runtime(seed: i64, saved: BTreeMap<String, i32>, runtime: Runtime) -> Self {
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
        let original = !original_islands.is_empty();
        let bed_key = keys::basin(seed, original);
        Self {
            bed_key,
            survey_keys: OnceLock::new(),
            chunk_key: keys::chunks(&bed_key, &saved),
            geography_id,
            seed,
            seabed: Arc::new(crate::seabed::Seabed::new(
                seed as i32,
                &layout,
                original,
                &runtime,
                bed_key,
            )),
            runtime,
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
    pub fn disk_hits(&self) -> u64 {
        self.runtime.cache.as_ref().map_or(0, |s| s.hits())
    }
    pub fn stats(&self) -> Value {
        json!({"atlas":self.atlas.stats(|a|a.bytes()),"regions":self.regions.stats(|r|r.as_ref().map_or(0,|r|r.heights.len()*8+r.owners.len()*4)),
        "partitions":self.partitions.stats(|p|p.owners.len()*4),"features":self.features.stats(|f|f.heights.len()*9),
        "signs":self.signs.stats(|v| std::mem::size_of_val(v.as_slice())),
        "decoration":self.decoration.stats(Plan::bytes),"chunks":self.chunks.stats(|_|std::mem::size_of::<Chunk>())})
    }
    pub fn region(&self, addr: IVec2) -> Option<Arc<Region>> {
        self.regions
            .get(addr, || {
                self.layout.get(addr).map(|p| {
                    let mut region = Region::new(
                        p,
                        Arc::clone(&self.seabed),
                        &self.runtime,
                        keys::region(&self.bed_key, &p),
                    );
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
        self.chunks.get(c, || {
            use sha2::Digest;
            let build = || self.build_chunk(c * 32, self.near(c, 64).as_deref());
            let Some(store) = &self.runtime.cache else {
                return build();
            };
            let key = self
                .chunk_key
                .clone()
                .chain_update(c.x.to_le_bytes())
                .chain_update(c.y.to_le_bytes())
                .finalize()
                .into();
            if let Some(bytes) = store.read(Layer::Chunk, &key, 14 * AREA + 1) {
                return Chunk::from_cache(&bytes);
            }
            let chunk = build();
            // Mutable edits are applied to a separate copy by the host.
            store.put(Layer::Chunk, &key, &chunk.cache_bytes());
            chunk
        })
    }
    fn saved_version(&self, addr: IVec2, island: &Island) -> Option<i32> {
        if self.saved.is_empty() {
            return None;
        }
        self.saved
            .get(&format!("{}/{}", prefix(addr), island.code - 1))
            .copied()
    }
    fn paint(&self, region: &Region, island: &Island, landscape: &Landscape) -> Arc<Plan> {
        self.decoration.get((region.center, island.code), || {
            Plan::new(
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
                let f = self.features.get(key, || Landscape::streamed(r, island));
                let waterfront = crate::sites::may_have_sites(island, true);
                let lo = (-delta).max(IVec2::ZERO);
                let hi = (IVec2::splat(island.side) - delta).min(IVec2::splat(32));
                let needs_plan = (lo.y..hi.y).any(|y| {
                    (lo.x..hi.x).any(|x| {
                        let j = index(ivec2(x, y) + delta, island.side);
                        f.ocean[j] == 0 || (waterfront && f.distance[j] <= PIER_REACH as f32)
                    })
                });
                let plan = needs_plan.then(|| self.paint(r, island, &f));
                let patch = plan.as_ref().map(|p| p.area(lo + delta, hi + delta));
                for y in lo.y..hi.y {
                    for x in lo.x..hi.x {
                        let v = ivec2(x, y);
                        let j = index(v + delta, island.side);
                        let i = index(v, 32);
                        if f.ocean[j] != 0 {
                            if out.cells[i][0] == 1 && out.body[i] == 0 {
                                out.height[i] =
                                    out.height[i].max(f.depth(&mut surface, island, v + delta));
                                // A pier can end in an entirely marine chunk.
                                // Open water beyond its reach needs no site pass.
                                if waterfront && f.distance[j] <= PIER_REACH as f32 {
                                    let d = &patch.as_ref().unwrap().terrain;
                                    if d.cells[j][1] == DECK {
                                        out.cells[i][1] = DECK;
                                    }
                                }
                            }
                            continue;
                        }
                        let d = &patch.as_ref().unwrap().terrain;
                        out.height[i] = d.h[j];
                        out.body[i] = u8::from(out.height[i] <= 0.);
                        out.cells[i] = d.cells[j];
                        out.tradition = plan.as_ref().unwrap().tradition;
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
    fn cache_bytes(&self) -> Vec<u8> {
        let mut bytes = Vec::with_capacity(14 * AREA + 1);
        bytes.extend(self.height.iter().flat_map(|z| z.to_le_bytes()));
        bytes.extend(self.body);
        bytes.extend_from_slice(self.cells.as_flattened());
        bytes.push(self.tradition);
        bytes
    }
    fn from_cache(bytes: &[u8]) -> Self {
        let mut out = Self::default();
        for (v, b) in out.height.iter_mut().zip(bytes.chunks_exact(4)) {
            *v = f32::from_le_bytes(b.try_into().unwrap());
        }
        out.body.copy_from_slice(&bytes[4 * AREA..5 * AREA]);
        out.cells
            .as_flattened_mut()
            .copy_from_slice(&bytes[5 * AREA..14 * AREA]);
        out.tradition = bytes[14 * AREA];
        out
    }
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
