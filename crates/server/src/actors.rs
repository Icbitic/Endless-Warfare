//! Each mailbox has one consumer. Waiting for a transaction yields the executor
//! thread; there's never a blocking database call or OS thread per island.
use crate::{
    db::{Clock, Database},
    error::{Failure, Result, field},
};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    sync::{Arc, Mutex, Weak},
    time::{Duration, Instant},
};
use tokio::sync::{Semaphore, mpsc, oneshot};

const MAX_ACTORS: usize = 4096;
const MAILBOX: usize = 128;
const TICK: Duration = Duration::from_millis(50);
struct Message {
    request: Value,
    ground: usize,
    epoch: i64,
    reply: oneshot::Sender<Result<Value>>,
    _permit: tokio::sync::OwnedSemaphorePermit,
}
pub struct Actors {
    db: Arc<Database>,
    queues: Mutex<HashMap<String, mpsc::Sender<Message>>>,
    slots: Arc<Semaphore>,
    tasks: tokio_util::task::TaskTracker,
}
impl Actors {
    pub fn new(db: Arc<Database>) -> Arc<Self> {
        Arc::new(Self {
            db,
            queues: Mutex::default(),
            slots: Arc::new(Semaphore::new(2048)),
            tasks: tokio_util::task::TaskTracker::new(),
        })
    }
    pub fn len(&self) -> usize {
        self.queues.lock().unwrap().len()
    }
    pub async fn submit(self: &Arc<Self>, request: Value, ground: usize) -> Result<Value> {
        let epoch = request["epoch"]
            .as_i64()
            .filter(|n| *n > 0)
            .ok_or(Failure::FENCED)?;
        let id = field(&request, "domain")?.to_owned();
        let permit = self
            .slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| Failure::BUSY)?;
        let (reply, rx) = oneshot::channel();
        {
            let mut queues = self.queues.lock().unwrap();
            if self.tasks.is_closed() {
                return Err(Failure::OFFLINE);
            }
            if queues.len() >= MAX_ACTORS && !queues.contains_key(&id) {
                return Err(Failure::BUSY);
            }
            let tx = queues.entry(id.clone()).or_insert_with(|| {
                let (tx, rx) = mpsc::channel(MAILBOX);
                let a = Actor {
                    db: self.db.clone(),
                    id,
                    epoch,
                    clock: None,
                    last: Instant::now(),
                };
                self.tasks.spawn(a.run(rx, Arc::downgrade(self)));
                tx
            });
            tx.try_send(Message {
                request,
                ground,
                epoch,
                reply,
                _permit: permit,
            })
            .map_err(|_| Failure::BUSY)?;
        }
        rx.await.map_err(|_| Failure::OFFLINE)?
    }
    pub async fn drain(&self) {
        self.tasks.close();
        self.queues.lock().unwrap().clear();
        self.tasks.wait().await;
    }
}
struct Actor {
    db: Arc<Database>,
    id: String,
    epoch: i64,
    clock: Option<Clock>,
    last: Instant,
}
impl Actor {
    fn advance(&mut self) {
        let steps = (self.last.elapsed().as_millis() / TICK.as_millis()) as i64;
        if steps > 0 {
            if let Some(c) = &mut self.clock {
                c.advance(steps)
            }
            self.last += Duration::from_millis(steps as u64 * 50);
        }
    }
    async fn handle(&mut self, m: &Message) -> Result<Value> {
        if m.epoch < self.epoch {
            return Err(Failure::FENCED);
        }
        let id = &self.id;
        let q = &m.request;
        if q["action"] == "snapshot" {
            return self.db.snapshot(id, m.epoch, q).await;
        }
        for _ in 0..3 {
            if self.epoch != m.epoch || self.clock.is_none() {
                let clock = self.db.activate(id, m.epoch).await?;
                self.clock = Some(clock);
                self.epoch = m.epoch;
                self.last = Instant::now();
            }
            let clock = self.clock.as_ref().unwrap();
            match q["action"].as_str() {
                Some("wake") => return Ok(json!({"tick":clock.tick})),
                Some("command") => {
                    let result = self.db.commit(id, m.epoch, clock, q, m.ground).await;
                    match result {
                        Err(e) if e.code == "conflict" => {
                            self.clock = None;
                            continue;
                        }
                        Ok(v) => {
                            if let (Some(active), Some(version), Some(tick)) = (
                                v["active"].as_bool(),
                                v["version"].as_i64(),
                                v["tick"].as_i64(),
                            ) {
                                self.clock = Some(Clock {
                                    active,
                                    version,
                                    tick,
                                    wake: clock.wake,
                                });
                            } else if v["version"] != clock.version {
                                self.clock = None;
                            }
                            return Ok(v);
                        }
                        Err(e) => return Err(e),
                    }
                }
                Some("transfer") if q["admin"] == true => {
                    let v = self.db.prepare(id, m.epoch, q).await?;
                    self.clock = None;
                    if q["prepare_only"] == true {
                        return Ok(v);
                    }
                    return self.db.finish(field(q, "transfer_id")?).await;
                }
                _ => return Err(Failure::invalid("Unknown actor action")),
            }
        }
        Err(Failure::CONFLICT)
    }
    async fn checkpoint(&mut self) {
        if let Some(c) = &self.clock {
            match self.db.checkpoint(&self.id, self.epoch, c).await {
                Ok(()) => (),
                Err(e) if e.code == "conflict" || e.code == "fenced" => self.clock = None,
                Err(e) => eprintln!("Checkpoint deferred: {e}"),
            }
        }
    }
    async fn run(mut self, mut rx: mpsc::Receiver<Message>, pool: Weak<Actors>) {
        let mut last_used = Instant::now();
        let mut checkpoint = Instant::now();
        loop {
            let active = self.clock.as_ref().is_some_and(|c| c.active || c.wake >= 0);
            let interval = if active { TICK } else { Duration::from_secs(1) };
            match tokio::time::timeout(interval, rx.recv()).await {
                Ok(Some(m)) => {
                    if m.request["action"] != "wake" {
                        last_used = Instant::now()
                    }
                    self.advance();
                    let result = self.handle(&m).await;
                    let _ = m.reply.send(result);
                }
                Ok(None) => break,
                Err(_) => self.advance(),
            }
            if checkpoint.elapsed() >= Duration::from_secs(1) {
                self.checkpoint().await;
                checkpoint = Instant::now();
            }
            if !self.clock.as_ref().is_some_and(|c| c.active || c.wake >= 0)
                && last_used.elapsed() >= Duration::from_secs(60)
            {
                let Some(pool) = pool.upgrade() else { break };
                let mut queues = pool.queues.lock().unwrap();
                if rx.is_empty() {
                    queues.remove(&self.id);
                    break;
                }
            }
        }
        self.advance();
        self.checkpoint().await;
    }
}
