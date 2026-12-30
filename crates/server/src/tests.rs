use super::*;
use crate::db::{Clock, Command};
use ew_terrain::Page;

#[test]
fn activity_and_wakes() {
    let mut c = Clock {
        tick: 0,
        version: 0,
        active: true,
        wake: 120,
    };
    c.advance(1_000);
    assert_eq!(c.tick, 4);
    c.active = false;
    c.advance(115);
    assert_eq!(c.wake, 120);
    c.advance(1);
    assert_eq!(c.wake, -1);
}

#[test]
fn reject_bad_shapes_before_admission() {
    for (x, t) in [(-786433, 5), (786432, 5), (0, 0), (0, 1), (0, 999)] {
        let m = json!({"type":"place_tile","position":[x,0],"tile":t});
        assert!(Command::parse(&m, false).is_err());
    }
    assert!(
        Command::parse(
            &json!({"type":"spawn_entity","id":"test","position":[0,0]}),
            false
        )
        .is_err()
    );
    for step in [i32::MIN, -6, 2, 3, 2048, i32::MAX] {
        assert!(Page::new(step, [0, 0]).is_none());
    }
    assert!(Page::new(-4, [0, 0]).is_some());
    assert!(Page::new(-4, [1, 0]).is_none());
    assert!(Page::new(-5, [191, -48]).is_some());
    assert!(Page::new(-5, [192, -48]).is_none());
    assert!(Page::new(1, [6144, 0]).is_none());
    assert!(Page::new(1, [-6144, -1536]).is_some());
    assert!(Page::new(1024, [0, i32::MAX]).is_none());
}

#[tokio::test]
async fn concurrent_map_reads_are_bounded_and_repeatable() {
    let g = Generation::open(99, Default::default(), 1, None)
        .await
        .unwrap();
    let key = Page::new(1, [4, 2]).unwrap();
    let (a, b, c) = tokio::join!(g.page(key), g.page(key), g.encode([16, 8], vec![]));
    let page = a.unwrap();
    assert_eq!(page, b.unwrap());
    assert!(serde_json::to_vec(&page).unwrap().len() < protocol::FRAME_BYTES);
    assert!(c.is_ok());
    assert_eq!(g.stats()["peak"], 1);
    assert_eq!(g.stats()["pending"], 0);
}

#[tokio::test]
async fn concurrent_commands_and_fencing() -> anyhow::Result<()> {
    let Ok(dsn) = std::env::var("EW_TEST_DSN") else {
        return Ok(());
    };
    let cfg: Config =
        serde_json::from_value(json!({"world":format!("test-{}",std::process::id()),
        "role":"control","id":"host1","port":27000,"secret":"development","dsn":dsn}))?;
    let db = Arc::new(Database::open(&cfg)?);
    db.initialize(&cfg).await?;
    db.register(cfg.endpoint()).await?;
    let domain = "island:0:0/1";
    db.place(domain, false, None).await?;
    let pool = Actors::new(db.clone());
    let request = |key: &str, tile: i32| {
        json!({"domain":domain,"action":"command","admin":true,"epoch":1,
        "player":"demo","command_id":key,"command":{"type":"place_tile","position":[-7,-33],"tile":tile}})
    };
    let mut joins = JoinSet::new();
    for _ in 0..24 {
        let q = request("floor", 5);
        let pool = pool.clone();
        joins.spawn(async move { pool.submit(q, 0).await });
    }
    let mut applied = 0;
    while let Some(item) = joins.join_next().await {
        let result = item??;
        if result["duplicate"] != true {
            applied += 1
        }
    }
    assert_eq!(applied, 1);
    assert!(pool.submit(request("wall", 9), 1).await.is_err());
    let (v, edits) = db.chunk_edits(domain, 1, [-1, -2]).await?;
    assert_eq!((v, edits), (1, vec![[-7, -33, 2, 5]]));
    assert_eq!(
        pool.submit(request("wall", 9), 0).await?["result"]["changes"]
            .as_array()
            .unwrap()
            .len(),
        6
    );
    assert_eq!(
        db.snapshot(domain, 1, &json!({})).await?["state"]["edits"]["-7:-33:2"],
        -1
    );
    db.place(domain, true, Some("host1")).await?;
    assert_eq!(
        pool.submit(request("stale", 5), 0).await.unwrap_err().code,
        "fenced"
    );
    let mut retry = request("wall", 9);
    retry["epoch"] = 2.into();
    assert_eq!(pool.submit(retry, 0).await?["duplicate"], true);
    assert_eq!(db.chunk_edits(domain, 2, [-1, -2]).await?.0, 2);
    pool.drain().await;
    Ok(())
}

#[tokio::test]
async fn terrain_reopens_without_edits_and_rebuilds_bad_slots() -> anyhow::Result<()> {
    use std::fs;
    let path = std::env::temp_dir().join(format!(
        "ew-terrain-{}-{}",
        std::process::id(),
        getrandom::u64().unwrap()
    ));
    fs::create_dir(&path)?;
    let open = || Generation::open(12345, Default::default(), 2, Some(path.clone()));
    let cold = open().await?;
    let homes = cold.homes(0).await?;
    let pos = serde_json::from_value::<[i32; 2]>(homes[0]["center"].clone())?;
    let key = pos.map(|v| v.div_euclid(32));
    let plain = cold.encode(key, vec![]).await?;
    let edited = cold.encode(key, vec![[pos[0], pos[1], 3, 9]]).await?;
    assert_ne!(plain, edited);
    assert_eq!(cold.stats()["peak"], 2);
    assert_eq!(cold.stats()["disk_hits"], 0);
    drop(cold);
    let warm = open().await?;
    assert_eq!(warm.homes(0).await?, homes);
    assert_eq!(warm.encode(key, vec![]).await?, plain);
    assert_eq!(warm.stats()["disk_hits"], 3);
    assert_eq!(warm.caches()["features"]["entries"], 0);
    drop(warm);
    for entry in fs::read_dir(&path)? {
        let file = entry?.path();
        let mut data = fs::read(&file)?;
        if file
            .file_name()
            .unwrap()
            .to_string_lossy()
            .starts_with("bed-")
        {
            data.truncate(7);
        } else {
            data[80] ^= 1;
        }
        fs::write(file, data)?;
    }
    let repaired = open().await?;
    assert_eq!(repaired.encode(key, vec![]).await?, plain);
    assert_eq!(repaired.stats()["disk_hits"], 0);
    drop(repaired);
    let serial = Generation::open(12345, Default::default(), 1, None).await?;
    assert_eq!(serial.homes(0).await?, homes);
    assert_eq!(serial.encode(key, vec![]).await?, plain);
    fs::remove_dir_all(path)?;
    Ok(())
}
