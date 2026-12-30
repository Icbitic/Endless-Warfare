//! Execution and disposable caches for immutable terrain. Neither is needed
//! by reference generation, and neither may influence a sampling decision.
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File},
    io::{Read, Write},
    ops::Range,
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering::Relaxed},
        mpsc,
    },
};

pub type Job = Box<dyn FnOnce() + Send>;
/// A dispatcher must either enqueue on a spare worker or return false immediately.
/// Waiting for admission here can deadlock two concurrent region builders.
pub type Dispatch = Arc<dyn Fn(Job) -> bool + Send + Sync>;

#[derive(Default)]
pub struct Runtime {
    pub(crate) cache: Option<Store>,
    dispatch: Option<Dispatch>,
}

impl Runtime {
    pub fn new(directory: Option<PathBuf>, dispatch: Option<Dispatch>) -> Self {
        let cache = directory.and_then(|dir| {
            fs::create_dir_all(&dir).ok()?;
            Some(Store {
                dir,
                hits: AtomicU64::new(0),
            })
        });
        Self { cache, dispatch }
    }

    pub(crate) fn rows<T: Send + 'static>(
        &self,
        n: usize,
        build: impl Fn(Range<usize>) -> Vec<T> + Send + Sync + 'static,
    ) -> Vec<T> {
        let Some(dispatch) = &self.dispatch else {
            return build(0..n);
        };
        let build = Arc::new(build);
        let other = Arc::clone(&build);
        let (tx, rx) = mpsc::sync_channel(1);
        if !dispatch(Box::new(move || {
            let _ = tx.send(other(n / 2..n));
        })) {
            return build(0..n);
        }
        let mut first = build(0..n / 2);
        first.append(&mut rx.recv().unwrap_or_else(|_| build(n / 2..n)));
        first
    }
}

// Direct-mapped slots cap disk use across seeds, upgrades and processes.
// A collision only replaces disposable data. The full key and checksum are
// verified before decoding, even when another host replaces the same slot.
pub(crate) struct Store {
    dir: PathBuf,
    hits: AtomicU64,
}
#[derive(Clone, Copy)]
pub(crate) enum Layer {
    Bed,
    Survey,
    Chunk,
}
impl Layer {
    fn slots(self) -> (&'static str, u32) {
        match self {
            Self::Bed => ("bed", 4),
            Self::Survey => ("survey", 32),
            Self::Chunk => ("chunk", 4096),
        }
    }
}

impl Store {
    pub(crate) fn hits(&self) -> u64 {
        self.hits.load(Relaxed)
    }
    fn slot(&self, layer: Layer, key: &[u8; 32]) -> PathBuf {
        let (name, count) = layer.slots();
        let slot = u32::from_le_bytes(key[..4].try_into().unwrap()) % count;
        self.dir.join(format!("{name}-{slot}.bin"))
    }
    pub(crate) fn read(&self, layer: Layer, key: &[u8; 32], size: usize) -> Option<Vec<u8>> {
        let mut file = File::open(self.slot(layer, key)).ok()?;
        if file.metadata().ok()?.len() != (64 + size) as u64 {
            return None;
        }
        let mut header = [0; 64];
        file.read_exact(&mut header).ok()?;
        if header[..32] != *key {
            return None;
        }
        let mut data = vec![0; size];
        file.read_exact(&mut data).ok()?;
        if Sha256::digest(&data)[..] != header[32..] {
            return None;
        }
        self.hits.fetch_add(1, Relaxed);
        Some(data)
    }
    pub(crate) fn put(&self, layer: Layer, key: &[u8; 32], data: &[u8]) {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let id = NEXT.fetch_add(1, Relaxed);
        let tmp = self.dir.join(format!(".{}-{id}.tmp", std::process::id()));
        let Ok(mut file) = File::create_new(&tmp) else {
            return;
        };
        let written = file
            .write_all(key)
            .and_then(|_| file.write_all(&Sha256::digest(data)))
            .and_then(|_| file.write_all(data));
        drop(file);
        if written.is_err() || fs::rename(&tmp, self.slot(layer, key)).is_err() {
            let _ = fs::remove_file(tmp);
        }
    }
}

impl Runtime {
    pub(crate) fn heights(
        &self,
        layer: Layer,
        key: [u8; 32],
        count: usize,
        build: impl FnOnce() -> Vec<f32>,
    ) -> Vec<f32> {
        let Some(store) = &self.cache else {
            return build();
        };
        if let Some(bytes) = store.read(layer, &key, 4 * count) {
            return bytes
                .chunks_exact(4)
                .map(|b| f32::from_le_bytes(b.try_into().unwrap()))
                .collect();
        }
        let data = build();
        let bytes: Vec<_> = data.iter().flat_map(|z| z.to_le_bytes()).collect();
        store.put(layer, &key, &bytes);
        data
    }
}
