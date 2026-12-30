//! Terrain work never runs on a socket/actor thread. Bound the number queued
//! separately so a camera sweep cannot turn into an unbounded backlog.
use crate::error::{Failure, Result};
use base64::{Engine, engine::general_purpose::STANDARD};
use ew_terrain::{Chunk, Page, World};
use lru::LruCache;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::sync::{
    Arc,
    atomic::{AtomicUsize, Ordering},
};
use tokio::sync::Semaphore;

// Packaged chart pages and network replies use exactly the same wire data.
pub(crate) fn encode_page(world: &World, key: Page) -> Result<Value> {
    let bytes = world.page(key);
    let packed = zstd::bulk::compress(&bytes, 3)?;
    // Large coast surveys are sparse. Bound the encoded reply
    // independently of the exact geographic record count.
    if packed.len() > 600_000 {
        return Err(Failure::BUSY);
    }
    let value = json!({
        "size": bytes.len(),
        "data": STANDARD.encode(packed),
        "hash": hex::encode(Sha256::digest(&bytes))
    });
    Ok(value)
}

pub struct Generation {
    world: Arc<World>,
    pages: tokio::sync::Mutex<LruCache<Page, Value>>,
    page_jobs: Arc<Semaphore>,
    queue: Arc<Semaphore>,
    workers: Arc<Semaphore>,
    capacity: usize,
    peak: AtomicUsize,
}
impl Generation {
    pub fn new(world: World, capacity: usize) -> Self {
        Self {
            pages: tokio::sync::Mutex::new(LruCache::new(256.try_into().unwrap())),
            page_jobs: Arc::new(Semaphore::new(capacity.min(2))),
            world: Arc::new(world),
            capacity,
            queue: Arc::new(Semaphore::new(256)),
            workers: Arc::new(Semaphore::new(capacity)),
            peak: AtomicUsize::new(0),
        }
    }
    pub fn stats(&self) -> Value {
        json!({"capacity":self.capacity,"peak":self.peak.load(Ordering::Relaxed),"active":self.capacity-self.workers.available_permits(),"pending":256-self.queue.available_permits()})
    }
    pub fn caches(&self) -> Value {
        self.world.stats()
    }
    async fn run<T: Send + 'static>(
        &self,
        job: impl FnOnce(&World) -> T + Send + 'static,
    ) -> Result<T> {
        let queued = self.queue.try_acquire().map_err(|_| Failure::BUSY)?;
        let permit = self
            .workers
            .clone()
            .acquire_owned()
            .await
            .map_err(|_| Failure::OFFLINE)?;
        drop(queued);
        self.peak.fetch_max(
            self.capacity - self.workers.available_permits(),
            Ordering::Relaxed,
        );
        let world = self.world.clone();
        tokio::task::spawn_blocking(move || {
            let _guard = permit;
            job(&world)
        })
        .await
        .map_err(|_| Failure::new("internal", "Terrain job failed"))
    }
    // Keep speculative atlas work out of the simulation queue. Waiting
    // clients share one immutable, compressed copy per spatial key.
    pub async fn page(&self, key: Page) -> Result<Value> {
        if let Some(hit) = self.pages.lock().await.get(&key) {
            return Ok(hit.clone());
        }
        let queued = self.queue.try_acquire().map_err(|_| Failure::BUSY)?;
        let permit = self
            .page_jobs
            .clone()
            .acquire_owned()
            .await
            .map_err(|_| Failure::OFFLINE)?;
        drop(queued);
        if let Some(hit) = self.pages.lock().await.get(&key) {
            return Ok(hit.clone());
        }
        let world = self.world.clone();
        let (value, _permit) = tokio::task::spawn_blocking(move || {
            encode_page(&world, key).map(|value| (value, permit))
        })
        .await
        .map_err(|_| Failure::OFFLINE)??;
        self.pages.lock().await.put(key, value.clone());
        Ok(value)
    }
    pub fn geography_id(&self) -> &str {
        &self.world.geography_id
    }
    pub fn group_count(&self) -> i64 {
        self.world.group_count() as i64
    }
    pub async fn homes(&self, n: i64) -> Result<Value> {
        self.run(move |w| w.homes(n as usize)).await
    }
    pub async fn domain(&self, c: [i32; 2]) -> Result<String> {
        self.run(move |w| w.domain(c)).await
    }
    pub async fn ground(&self, [x, y]: [i32; 2]) -> Result<usize> {
        self.run(move |w| w.chunk([x.div_euclid(32), y.div_euclid(32)]).ground(x, y))
            .await
    }
    pub async fn encode(&self, c: [i32; 2], edits: Vec<[i32; 4]>) -> Result<Value> {
        self.run(move |w|{
            let mut chunk:Chunk=(*w.chunk(c)).clone();
            for e in edits { chunk.edit(e); }
            let bytes=chunk.bytes();
            let packed=zstd::bulk::compress(&bytes,1)?;
            Ok(json!({"size":bytes.len(),"data":STANDARD.encode(packed),"hash":hex::encode(Sha256::digest(&bytes))}))
        }).await?
    }
}
