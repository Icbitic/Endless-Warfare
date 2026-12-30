mod actors;
mod config;
mod db;
mod error;
mod generation;
mod local;
mod peer;
mod protocol;
mod request;
mod wire;
use actors::Actors;
use anyhow::Context;
use config::{Config, Role};
use db::Database;
use generation::Generation;
use serde_json::{Value, json};
use std::{
    path::Path,
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::{
    net::TcpListener,
    sync::broadcast,
    task::JoinSet,
    time::{sleep, timeout},
};
use tokio_rustls::TlsAcceptor;
use wire::Links;

struct State {
    config: Config,
    manifest: Value,
    db: Arc<Database>,
    actors: Arc<Actors>,
    generation: Generation,
    links: Links,
    accept: Option<TlsAcceptor>,
    events: broadcast::Sender<Value>,
}
impl State {
    async fn scan(self: Arc<Self>) {
        let orphan = self.config.role == Role::Control;
        let mut cursor = String::new();
        loop {
            if let Ok(rows) = self.db.activity(&cursor, orphan).await {
                cursor = if rows.len() == 128 {
                    rows.last().unwrap().0.clone()
                } else {
                    String::new()
                };
                for (id, epoch) in rows {
                    if epoch == 0 {
                        continue;
                    }
                    if orphan {
                        let _ = self.db.place(&id, false, None).await;
                    } else {
                        let _ = self
                            .actors
                            .submit(json!({"action":"wake","epoch":epoch,"domain":id}), 0)
                            .await;
                    }
                }
            }
            sleep(Duration::from_millis(if cursor.is_empty() {
                1000
            } else {
                200
            }))
            .await;
        }
    }
    async fn gateway(self: Arc<Self>) {
        let mut last = Instant::now();
        loop {
            let _ = self
                .db
                .dispatch(|v| {
                    let _ = self.events.send(v);
                })
                .await;
            if last.elapsed() >= Duration::from_secs(2) {
                let _ = self.db.recover().await;
                let _ = self.db.prune().await;
                last = Instant::now();
            }
            sleep(Duration::from_millis(100)).await;
        }
    }
    async fn lease(self: Arc<Self>) {
        let mut last = Instant::now();
        loop {
            sleep(Duration::from_secs(2)).await;
            match timeout(Duration::from_millis(1500), self.db.heartbeat()).await {
                Ok(Ok(())) => last = Instant::now(),
                Ok(Err(e)) if e.code == "fenced" => break,
                _ if last.elapsed() >= Duration::from_secs(6) => break,
                _ => (),
            }
        }
    }
}

async fn run(config: Config) -> anyhow::Result<()> {
    let (accept, tls) = config.tls()?;
    let db = Arc::new(Database::open(&config)?);
    let (manifest, original) = match db.initialize(&config).await {
        Err(err) if err.code == "build_mismatch" => {
            println!("\nWORLD_BUILD_MISMATCH");
            return Err(err.into());
        }
        result => result?,
    };
    let listener = TcpListener::bind((config.bind.as_str(), config.port))
        .await
        .context("Could not bind server listener")?;
    let control = config.role == Role::Control;
    if !control {
        db.register(config.endpoint()).await?;
    }
    let generation = Generation::open(
        manifest["seed"].as_i64().unwrap(),
        original,
        config.generation_workers.unwrap_or(1),
        config.terrain_cache.clone(),
    )
    .await?;
    let state = Arc::new(State {
        config,
        manifest,
        db: db.clone(),
        actors: Actors::new(db),
        generation,
        links: Links::new(tls),
        accept,
        events: broadcast::channel(512).0,
    });
    let mut services = JoinSet::new();
    services.spawn(state.clone().scan());
    if control {
        services.spawn(state.clone().gateway());
    } else {
        services.spawn(state.clone().lease());
    }
    let mut peers = JoinSet::new();
    let mut terminate = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    println!(
        "CLUSTER_READY {} {}",
        if control { "gateway" } else { &state.config.id },
        state.config.port
    );
    let mut failed = false;
    loop {
        tokio::select! {
            _=terminate.recv()=>break,
            _=tokio::signal::ctrl_c()=>break,
            _=services.join_next()=>{failed=true;break},
            Some(_) = peers.join_next()=>{},
            conn=listener.accept(),if peers.len()<256=>{
                let (socket,_)=conn?;
                peers.spawn(state.clone().serve(socket));
            }
        }
    }
    drop(listener);
    services.shutdown().await;
    peers.shutdown().await;
    state.actors.drain().await;
    anyhow::ensure!(!failed, "Service stopped or host lease expired");
    Ok(())
}

fn main() -> anyhow::Result<()> {
    let mut args = std::env::args_os().skip(1);
    let mode = args.next();
    if mode.as_deref() == Some(std::ffi::OsStr::new("--prepare-chart")) {
        let output = args.next().context("Expected a new chart directory")?;
        return local::prepare_chart(Path::new(&output));
    }
    if mode.as_deref() == Some(std::ffi::OsStr::new("--local")) {
        let pid = args
            .next()
            .and_then(|v| v.to_str()?.parse().ok())
            .ok_or_else(|| anyhow::anyhow!("Expected parent PID"))?;
        let save = args
            .next()
            .ok_or_else(|| anyhow::anyhow!("Expected private save directory"))?;
        return tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()?
            .block_on(local::launch(pid, save.into()));
    }
    anyhow::ensure!(
        mode.as_deref() == Some(std::ffi::OsStr::new("--server-config")),
        "Usage: ew-server --server-config PATH"
    );
    let path = args
        .next()
        .ok_or_else(|| anyhow::anyhow!("Missing server config"))?;
    let config = Config::load(Path::new(&path))?;
    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(config.workers.unwrap_or(2))
        .max_blocking_threads(config.generation_workers.unwrap_or(1) + 1)
        .enable_all()
        .build()?
        .block_on(run(config))
}

#[cfg(test)]
mod tests;
