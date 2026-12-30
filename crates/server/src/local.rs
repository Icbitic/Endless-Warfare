//! Standalone bundle supervisor. Only the client starts this mode.
//! The gateway and host run the normal distributed binaries and protocol.
use anyhow::{Context, Result, ensure};
use rustix::process::{Pid, Signal, getppid, kill_process};
use serde_json::{Value, json};
use std::{
    env,
    fs::{self, File, OpenOptions},
    io::Write,
    net::TcpListener,
    os::unix::fs::{OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    time::{Duration, Instant},
};
use tokio::{
    signal::unix::{SignalKind, signal},
    time::sleep,
};

const LOCAL_SEED: i64 = 12345;

/// Build the immutable globe once, off the player's startup path. Regional
/// pages, local terrain and all simulation state still come from the server.
pub fn prepare_chart(directory: &Path) -> Result<()> {
    use ew_terrain::{
        Page, World,
        region::{CIRCUMFERENCE, HALF_HEIGHT},
    };
    const STEP: i32 = 256;
    const SPAN: i32 = 128 * STEP;
    const DX: i32 = CIRCUMFERENCE / (2 * SPAN);
    const DY: i32 = HALF_HEIGHT / SPAN;

    fs::create_dir(directory)?;
    let world = World::new(LOCAL_SEED);
    let source = format!(
        "{}:{}:{LOCAL_SEED}:{}",
        crate::protocol::VERSION,
        ew_terrain::SURVEY_VERSION,
        world.geography_id
    );
    let atlas = (-DY..DY).flat_map(|y| (-DX..DX).map(move |x| (STEP, x, y)));
    for (step, x, y) in [(0, 0, 0), (-4, 0, 0)].into_iter().chain(atlas) {
        let key = Page::new(step, [x, y]).context("Invalid chart extent")?;
        let mut record = crate::generation::encode_page(&world, key)?;
        record["source"] = json!(format!("{source}:{step}:{x}:{y}"));
        fs::write(
            directory.join(format!("map_{step}_{x}_{y}.chart")),
            serde_json::to_vec(&record)?,
        )?;
    }
    Ok(())
}

fn port() -> Result<u16> {
    Ok(TcpListener::bind(("127.0.0.1", 0))?.local_addr()?.port())
}
fn token() -> Result<String> {
    let mut bytes = [0; 32];
    getrandom::fill(&mut bytes).map_err(|_| anyhow::anyhow!("local key creation failed"))?;
    Ok(hex::encode(bytes))
}
fn write(path: &Path, value: &Value) -> Result<()> {
    let tmp = path.with_extension("tmp");
    let mut f = OpenOptions::new()
        .mode(0o600)
        .write(true)
        .create(true)
        .truncate(true)
        .open(&tmp)?;
    serde_json::to_writer(&mut f, value)?;
    f.sync_all()?;
    fs::rename(tmp, path)?;
    Ok(())
}
struct Local {
    save: PathBuf,
    status: PathBuf,
    pg: PathBuf,
    children: Vec<Child>,
    postgres: bool,
    _lock: File,
}
impl Local {
    fn progress(&self, stage: &str) -> Result<()> {
        write(&self.status, &json!({"stage":stage}))
    }
    fn tool(&self, name: &str) -> Result<Command> {
        let mut c = Command::new(self.pg.join(name));
        for key in env::vars_os()
            .map(|(k, _)| k)
            .filter(|k| k.as_encoded_bytes().starts_with(b"PG"))
        {
            c.env_remove(key);
        }
        let log = OpenOptions::new()
            .create(true)
            .append(true)
            .mode(0o600)
            .open(self.save.join("launcher.log"))?;
        c.current_dir(&self.save)
            .env("LC_ALL", "C")
            .stdin(Stdio::null())
            .stdout(log.try_clone()?)
            .stderr(log);
        Ok(c)
    }
    fn database(&mut self) -> Result<(String, u16)> {
        self.progress("Preparing private PostgreSQL")?;
        let pass = self.save.join("postgres.password");
        let data = self.save.join("postgres");
        if !pass.exists() {
            ensure!(!data.exists(), "Missing local database key");
            let mut f = OpenOptions::new()
                .mode(0o600)
                .create_new(true)
                .write(true)
                .open(&pass)?;
            writeln!(f, "{}", token()?)?;
            f.sync_all()?;
        }
        if !data.exists() {
            let init = self.save.join("postgres.init");
            ensure!(
                self.tool("initdb")?
                    .arg("-D")
                    .arg(&init)
                    .args([
                        "-U",
                        "endless",
                        "--encoding=UTF8",
                        "--no-locale",
                        "--auth=scram-sha-256",
                        "--pwfile"
                    ])
                    .arg(&pass)
                    .status()?
                    .success(),
                "Database initialization failed"
            );
            fs::rename(&init, &data)?;
        }
        self.progress("Starting PostgreSQL")?;
        let db_port = port()?;
        let options = format!(
            "-h 127.0.0.1 -p {db_port} -c unix_socket_directories= -c fsync=on -c synchronous_commit=on -c full_page_writes=on"
        );
        ensure!(
            self.tool("pg_ctl")?
                .args([
                    "-D",
                    "postgres",
                    "-l",
                    "postgres.log",
                    "-o",
                    &options,
                    "-w",
                    "start"
                ])
                .status()?
                .success(),
            "Database did not start"
        );
        self.postgres = true;
        let key = fs::read_to_string(pass)?;
        Ok((
            format!(
                "host=127.0.0.1 port={db_port} user=endless dbname=postgres password={} connect_timeout=3",
                key.trim()
            ),
            db_port,
        ))
    }
    async fn start(&mut self, name: &str, config: Value) -> Result<()> {
        let file = self.save.join(format!("{name}.json"));
        write(&file, &config)?;
        let log = self.save.join(format!("{name}.log"));
        let output = File::create(&log)?;
        let child = Command::new(env::current_exe()?)
            .arg("--server-config")
            .arg(&file)
            .current_dir(&self.save)
            .stdin(Stdio::null())
            .stdout(output.try_clone()?)
            .stderr(output)
            .spawn()?;
        self.children.push(child);
        let until = Instant::now() + Duration::from_secs(20);
        loop {
            self.healthy()?;
            if fs::read_to_string(&log)?
                .lines()
                .any(|s| s.starts_with("CLUSTER_READY "))
            {
                return Ok(());
            }
            ensure!(Instant::now() < until, "{name} failed to become ready");
            sleep(Duration::from_millis(50)).await;
        }
    }
    fn healthy(&mut self) -> Result<()> {
        for c in &mut self.children {
            ensure!(c.try_wait()?.is_none(), "A local server exited early")
        }
        Ok(())
    }
    async fn serve(&mut self) -> Result<()> {
        let (dsn, db_port) = self.database()?;
        let secret = token()?;
        let gateway = port()?;
        self.progress("Starting gateway")?;
        self.start("gateway",json!({"role":"control","port":gateway,"seed":LOCAL_SEED,"world":"ocean","dsn":dsn,"secret":secret,"workers":1,"generation_workers":2})).await?;
        // A crashed host keeps its lease. Never bypass fencing on a quick restart.
        let (conn, io) = tokio_postgres::connect(&dsn, tokio_postgres::NoTls).await?;
        tokio::spawn(io);
        let wait:f64=conn.query_one("SELECT GREATEST(0,EXTRACT(EPOCH FROM max(expires)-clock_timestamp()))::float8 FROM hosts WHERE world='ocean' AND id='host-1'",&[]).await?.get(0);
        drop(conn);
        if wait > 0. {
            self.progress("Waiting for previous local host leases to expire")?;
            sleep(Duration::from_secs_f64(wait + 0.05)).await;
        }
        self.progress("Starting host-1")?;
        self.start("host-1",json!({"role":"host","id":"host-1","port":port()?,"world":"ocean","dsn":dsn,"secret":secret,"workers":1,"generation_workers":2})).await?;
        write(
            &self.save.join("map.json"),
            &crate::config::manifest(LOCAL_SEED),
        )?;
        write(
            &self.save.join("running.json"),
            &json!({"gateway":gateway,"database_port":db_port,"pids":self.children.iter().map(Child::id).collect::<Vec<_>>()}),
        )?;
        write(&self.status, &json!({"stage":"ready","port":gateway}))?;
        loop {
            self.healthy()?;
            sleep(Duration::from_millis(250)).await
        }
    }
}
impl Drop for Local {
    fn drop(&mut self) {
        for child in &mut self.children {
            if let Some(pid) =
                Pid::from_raw(child.id() as i32).filter(|_| matches!(child.try_wait(), Ok(None)))
            {
                let _ = kill_process(pid, Signal::TERM);
            }
        }
        let end = Instant::now() + Duration::from_secs(4);
        for c in &mut self.children {
            while matches!(c.try_wait(), Ok(None)) && Instant::now() < end {
                std::thread::sleep(Duration::from_millis(30))
            }
            if matches!(c.try_wait(), Ok(None)) {
                let _ = c.kill();
            }
            let _ = c.wait();
        }
        if self.postgres
            && let Ok(mut ctl) = self.tool("pg_ctl")
        {
            let _ = ctl
                .args(["-D", "postgres", "-m", "fast", "-w", "stop"])
                .status();
        }
        for name in ["gateway.json", "host-1.json", "running.json"] {
            let _ = fs::remove_file(self.save.join(name));
        }
    }
}

pub async fn launch(parent: i32, save: PathBuf) -> Result<()> {
    let parent = Pid::from_raw(parent).context("Invalid client PID")?;
    ensure!(
        getppid() == Some(parent) && save.is_absolute(),
        "Expected launcher parent and absolute save directory"
    );
    fs::create_dir_all(&save)?;
    fs::set_permissions(&save, fs::Permissions::from_mode(0o700))?;
    let status = save.join(format!("launch-{parent}.json"));
    let lock = File::create(save.join("world.lock"))?;
    if lock.try_lock().is_err() {
        write(
            &status,
            &json!({"stage":"error","message":"This island is already open in another game."}),
        )?;
        return Ok(());
    }
    let pg = env::current_exe()?
        .parent()
        .context("Missing bundle")?
        .join("Database/bin");
    let mut local = Local {
        save,
        status: status.clone(),
        pg,
        children: Vec::new(),
        postgres: false,
        _lock: lock,
    };
    let mut term = signal(SignalKind::terminate())?;
    tokio::select! {
        result=local.serve()=>{
            if let Err(e)=result{
                let _=writeln!(OpenOptions::new().create(true).append(true).open(local.save.join("launcher.log"))?,"{e:#}");
                write(&status,&json!({"stage":"error","message":"Local world failed to start. Check launcher.log in the save folder."}))?;
                return Err(e)
            }
        },
        _=term.recv()=>{},
        _=tokio::signal::ctrl_c()=>{},
        _=async{while getppid()==Some(parent){sleep(Duration::from_millis(200)).await}}=>{}
    }
    let _ = fs::remove_file(status);
    Ok(())
}
