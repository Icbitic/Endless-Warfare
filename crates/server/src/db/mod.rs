//! All authoritative writes use an explicit transaction. Ownership is tested
//! against database time while holding the affected domain row(s).
pub use change::Command;
mod change;
mod placement;
mod reads;
mod transfer;
use crate::{
    config::{self, Config, Role},
    error::{Failure, Result},
    protocol,
};
pub use change::Clock;
use deadpool_postgres::{Manager, Object, Pool};
use ew_terrain::content;
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    sync::atomic::{AtomicU64, Ordering},
    time::{Duration, Instant},
};
use tokio_postgres::{
    IsolationLevel, Transaction,
    config::{Host, SslMode},
};

pub struct Database {
    world: String,
    host: String,
    boot: String,
    pool: Pool,
    lease: Pool,
    waits: AtomicU64,
    requests: AtomicU64,
}
impl Database {
    pub fn open(c: &Config) -> anyhow::Result<Self> {
        let mut cfg: tokio_postgres::Config = c.dsn.parse()?;
        cfg.connect_timeout(Duration::from_secs(3)).options("-c statement_timeout=10000 -c lock_timeout=3000 -c idle_in_transaction_session_timeout=15000 -c synchronous_commit=on");
        let local = cfg.get_hosts().iter().all(|h| match h {
            Host::Tcp(s) => config::local(s),
            _ => true,
        });
        let make = |n| -> anyhow::Result<Pool> {
            let mut cfg = cfg.clone();
            let manager = if let Some(path) = &c.database_ca {
                cfg.ssl_mode(SslMode::Require);
                Manager::new(
                    cfg,
                    tokio_postgres_rustls::MakeRustlsConnect::new(config::trust(path)?),
                )
            } else {
                anyhow::ensure!(
                    local && cfg.get_ssl_mode() != SslMode::Require,
                    "A trusted database_ca is required for remote PostgreSQL"
                );
                cfg.ssl_mode(SslMode::Disable);
                Manager::new(cfg, tokio_postgres::NoTls)
            };
            Ok(Pool::builder(manager).max_size(n).build()?)
        };
        let mut bytes = [0u8; 16];
        getrandom::fill(&mut bytes).map_err(|_| anyhow::anyhow!("Could not create boot ID"))?;
        let boot = hex::encode(bytes);
        Ok(Self {
            world: c.world.clone(),
            host: c.id.clone(),
            boot,
            pool: make(c.database_workers.unwrap_or(2))?,
            lease: make(1)?,
            waits: AtomicU64::new(0),
            requests: AtomicU64::new(0),
        })
    }

    async fn get(&self) -> Result<Object> {
        let start = Instant::now();
        let result = tokio::time::timeout(Duration::from_secs(5), self.pool.get())
            .await
            .map_err(|_| Failure::BUSY)?;
        self.waits
            .fetch_add(start.elapsed().as_micros() as u64, Ordering::Relaxed);
        self.requests.fetch_add(1, Ordering::Relaxed);
        result.map_err(|_| Failure::OFFLINE)
    }
    pub fn stats(&self) -> Value {
        json!({"sum_us":self.waits.load(Ordering::Relaxed),"count":self.requests.load(Ordering::Relaxed),"waiting":self.pool.status().waiting})
    }
    pub async fn initialize(&self, c: &Config) -> Result<(Value, BTreeMap<String, i32>)> {
        let result = self.initialize_once(c).await;
        if !matches!(&result, Err(e) if e.code == "draining") {
            return result;
        }
        // An offline save can still have one unexpired 8s lease. Release the
        // schema lock and transaction during the wait. Never evict a live host.
        let delay: f64 = self
            .get()
            .await?
            .query_one(
                "SELECT GREATEST(0,EXTRACT(EPOCH FROM MAX(expires)-clock_timestamp()))::float8
             FROM hosts WHERE world=$1",
                &[&self.world],
            )
            .await?
            .get(0);
        tokio::time::sleep(Duration::from_secs_f64(delay.min(8.) + 0.05)).await;
        self.initialize_once(c).await
    }

    async fn initialize_once(&self, c: &Config) -> Result<(Value, BTreeMap<String, i32>)> {
        let mut conn = self.get().await?;
        let tx = conn.transaction().await?;
        if c.role == Role::Control {
            tx.query_one(
                "SELECT pg_advisory_xact_lock(hashtextextended('endless-world-schema',0))",
                &[],
            )
            .await?;
            let r=tx.query_one("SELECT to_regclass('storage_version') IS NOT NULL,to_regclass('worlds') IS NOT NULL",&[]).await?;
            if r.get::<_, bool>(0) {
                let versions = tx.query("SELECT version FROM storage_version", &[]).await?;
                if versions.len() != 1 || versions[0].get::<_, i32>(0) != protocol::ARCHITECTURE {
                    return Err(Failure::MISMATCH);
                }
            } else if r.get::<_, bool>(1) {
                return Err(Failure::MISMATCH);
            }
            tx.batch_execute(include_str!("../schema.sql")).await?;
            tx.execute(
                "INSERT INTO storage_version VALUES($1) ON CONFLICT DO NOTHING",
                &[&protocol::ARCHITECTURE],
            )
            .await?;
            tx.batch_execute(&format!("CREATE INDEX IF NOT EXISTS edits_active ON tile_edits(world,domain) WHERE tile IN ({})",active_tiles())).await?;
            let manifest = config::manifest(c.seed.unwrap_or(12345));
            tx.execute(
                "INSERT INTO worlds(id,manifest) VALUES($1,$2) ON CONFLICT DO NOTHING",
                &[&self.world, &manifest],
            )
            .await?;
        }
        let row=tx.query_opt("SELECT manifest FROM worlds WHERE id=$1 AND (SELECT version FROM storage_version)=$2",&[&self.world,&protocol::ARCHITECTURE]).await?.ok_or(Failure::MISMATCH)?;
        let m: Value = row.get(0);
        let seed = m["seed"].as_i64().ok_or(Failure::MISMATCH)?;
        let expected = config::manifest(if c.role == Role::Host {
            seed
        } else {
            c.seed.unwrap_or(12345)
        });
        // A host never upgrades storage. The gateway accepts only published
        // protocol/generator pairs with an otherwise identical manifest.
        let prior = (m["protocol"].as_i64(), m["generator"].as_i64());
        let upgrade = c.role == Role::Control
            && protocol::VERSION == 11
            && ew_terrain::VERSION == 60
            && matches!(
                prior,
                (Some(8), Some(56 | 57))
                    | (Some(9), Some(57))
                    | (Some(10), Some(58))
                    | (Some(11), Some(59))
            );
        let mut compatible = expected.clone();
        if upgrade {
            compatible["protocol"] = m["protocol"].clone();
            compatible["generator"] = m["generator"].clone();
        }
        // jsonb numeric equality also accepts integers written by Godot as 1.0.
        if !tx
            .query_one("SELECT $1::jsonb=$2::jsonb", &[&m, &compatible])
            .await?
            .get::<_, bool>(0)
        {
            return Err(Failure::MISMATCH);
        }
        if upgrade {
            // Close the gap between checking leases and pinning existing islands.
            tx.batch_execute("LOCK TABLE hosts IN SHARE MODE").await?;
            if tx
                .query_opt(
                    "SELECT 1 FROM hosts WHERE world=$1 AND expires>clock_timestamp() LIMIT 1",
                    &[&self.world],
                )
                .await?
                .is_some()
            {
                return Err(Failure::new(
                    "draining",
                    "Stop simulation hosts before upgrading geography",
                ));
            }
            let version = m["generator"].as_i64().ok_or(Failure::MISMATCH)? as i32;
            // A second upgrade leaves older reservations at their original
            // version. Only v56 ocean sectors require a different coastline.
            tx.execute(
                "INSERT INTO original_islands(world,island,generator)
                 SELECT world,island,$2::integer FROM players WHERE world=$1
                 UNION SELECT world,substr(id,8),$2 FROM domains WHERE world=$1 AND id LIKE 'island:%'
                 UNION SELECT world,id,$2 FROM domains WHERE world=$1 AND id LIKE 'ocean:%' AND $2=56
                 ON CONFLICT DO NOTHING",
                &[&self.world, &version],
            ).await?;
            tx.execute(
                "UPDATE worlds SET manifest=$2, claim_page=CASE WHEN $3=56 THEN 0 ELSE claim_page END WHERE id=$1",
                &[&self.world, &expected,&version],
            )
            .await?;
        }
        let original = tx
            .query(
                "SELECT island,generator FROM original_islands WHERE world=$1",
                &[&self.world],
            )
            .await?
            .into_iter()
            .map(|row| (row.get(0), row.get(1)))
            .collect();
        tx.commit().await?;
        Ok((expected, original))
    }
    pub async fn register(&self, endpoint: Value) -> Result<()> {
        let conn = self.lease.get().await.map_err(|_| Failure::OFFLINE)?;
        let updated=conn.execute("INSERT INTO hosts VALUES($1,$2,$3,$4,clock_timestamp()+interval '8 seconds')
          ON CONFLICT(world,id) DO UPDATE SET boot=EXCLUDED.boot,endpoint=EXCLUDED.endpoint,expires=EXCLUDED.expires
          WHERE hosts.expires<=clock_timestamp() OR hosts.boot=EXCLUDED.boot",
            &[&self.world,&self.host,&self.boot,&endpoint]).await?;
        if updated == 0 {
            return Err(Failure::FENCED);
        }
        Ok(())
    }
    pub async fn heartbeat(&self) -> Result<()> {
        let conn = self.lease.get().await.map_err(|_| Failure::OFFLINE)?;
        let count = conn
            .execute(
                "UPDATE hosts SET expires=clock_timestamp()+interval '8 seconds'
            WHERE world=$1 AND id=$2 AND boot=$3 AND expires>clock_timestamp()",
                &[&self.world, &self.host, &self.boot],
            )
            .await?;
        if count != 1 {
            return Err(Failure::FENCED);
        }
        Ok(())
    }
    async fn fence(
        &self,
        tx: &Transaction<'_>,
        id: &str,
        epoch: i64,
        lock: bool,
    ) -> Result<(i64, i64)> {
        let lock = if lock { " FOR UPDATE OF d" } else { "" };
        let row=tx.query_opt(&format!("SELECT d.version,d.tick FROM domains d JOIN hosts h ON
            (h.world,h.id,h.boot)=(d.world,d.host,d.boot) WHERE d.world=$1 AND d.id=$2 AND d.host=$3 AND d.boot=$4
            AND d.epoch=$5 AND h.expires>clock_timestamp(){lock}"),&[&self.world,&id,&self.host,&self.boot,&epoch]).await?.ok_or(Failure::FENCED)?;
        Ok((row.get(0), row.get(1)))
    }
}
fn active_tiles() -> String {
    let mut ids = vec!["-2".to_string()];
    for (i, (_, flags)) in content::RULES.iter().enumerate() {
        if flags & content::REQUIRES_SIMULATION != 0 {
            ids.push(i.to_string());
        }
    }
    ids.join(",")
}
