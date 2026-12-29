use super::*;
use crate::error::{cell, field};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Deserialize, Serialize, Debug)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    PlaceTile {
        position: [i32; 2],
        tile: usize,
    },
    SpawnEntity {
        id: String,
        position: [i32; 2],
        #[serde(default)]
        inventory: BTreeMap<String, i64>,
    },
}
impl Command {
    pub fn parse(c: &Value, admin: bool) -> Result<Self> {
        cell(&c["position"])?;
        let command: Self =
            serde_json::from_value(c.clone()).map_err(|_| Failure::invalid("Invalid command"))?;
        match &command {
            Self::PlaceTile { tile, .. } => {
                if content::RULES
                    .get(*tile)
                    .is_none_or(|&(layer, _)| layer == 0)
                {
                    return Err(Failure::invalid("Invalid tile or coastline edit"));
                }
            }
            Self::SpawnEntity { inventory, .. } => {
                if !admin {
                    return Err(Failure::FORBIDDEN);
                }
                field(c, "id")?;
                if inventory.len() > 256
                    || inventory.iter().any(|(key, n)| {
                        key.is_empty()
                            || key.len() > 128
                            || key.contains('\0')
                            || !(0..=1_000_000_000).contains(n)
                    })
                {
                    return Err(Failure::invalid("Invalid inventory"));
                }
            }
        }
        Ok(command)
    }
}
pub struct Clock {
    pub tick: i64,
    pub wake: i64,
    pub active: bool,
    pub version: i64,
}
impl Clock {
    pub fn advance(&mut self, steps: i64) {
        self.tick = self
            .tick
            .saturating_add(if self.active { steps.min(4) } else { steps });
        if self.wake <= self.tick {
            self.wake = -1;
        }
    }
}
impl Database {
    pub async fn activate(&self, id: &str, epoch: i64) -> Result<Clock> {
        let conn = self.get().await?;
        let r=conn.query_opt(&format!("SELECT tick,wake_tick,version,GREATEST(0,floor(extract(epoch FROM clock_timestamp()-clock_at)*20))::bigint, {}
            FROM domains d JOIN hosts h ON (h.world,h.id,h.boot)=(d.world,d.host,d.boot)
            WHERE d.world=$1 AND d.id=$2 AND d.host=$3 AND d.boot=$4 AND d.epoch=$5 AND h.expires>clock_timestamp()",has_activity()),
            &[&self.world,&id,&self.host,&self.boot,&epoch]).await?.ok_or(Failure::FENCED)?;
        let mut c = Clock {
            tick: r.get(0),
            wake: r.get(1),
            version: r.get(2),
            active: r.get(4),
        };
        if c.wake >= 0 {
            c.advance(r.get(3));
        }
        Ok(c)
    }
    pub async fn activity(&self, cursor: &str, orphan: bool) -> Result<Vec<(String, i64)>> {
        let sql=format!("WITH page AS MATERIALIZED (
            SELECT d.* FROM domains d LEFT JOIN hosts h ON (h.world,h.id,h.boot)=(d.world,d.host,d.boot) AND h.expires>clock_timestamp()
             WHERE d.world=$1 AND d.id>$2 AND
              (CASE WHEN $3::boolean THEN h.id IS NULL ELSE d.host=$4 AND d.boot=$5 AND h.id IS NOT NULL END)
              ORDER BY d.id LIMIT 128)
            SELECT id, CASE WHEN d.wake_tick>=0 OR {} THEN epoch ELSE 0 END FROM page d ORDER BY id",has_activity());
        let rows = self
            .get()
            .await?
            .query(
                &sql,
                &[&self.world, &cursor, &orphan, &self.host, &self.boot],
            )
            .await?;
        Ok(rows.iter().map(|r| (r.get(0), r.get(1))).collect())
    }
    pub async fn checkpoint(&self, id: &str, epoch: i64, c: &Clock) -> Result<()> {
        let mut conn = self.get().await?;
        let tx = conn.transaction().await?;
        let (version, _) = self.fence(&tx, id, epoch, true).await?;
        if version != c.version {
            return Err(Failure::CONFLICT);
        }
        tx.execute("UPDATE domains SET tick=greatest(tick,$3),wake_tick=$4,clock_at=clock_timestamp() WHERE world=$1 AND id=$2",&[&self.world,&id,&c.tick,&c.wake]).await?;
        tx.commit().await?;
        Ok(())
    }
    pub(super) async fn publish(
        &self,
        tx: &Transaction<'_>,
        id: &str,
        tick: i64,
        payload: &Value,
    ) -> Result<i64> {
        let v:i64=tx.query_one("UPDATE domains SET version=version+1,tick=greatest(tick,$3) WHERE world=$1 AND id=$2 RETURNING version",
           &[&self.world,&id,&tick]).await?.get(0);
        tx.execute(
            "INSERT INTO outbox(world,domain,version,payload) VALUES($1,$2,$3,$4)",
            &[&self.world, &id, &v, &payload],
        )
        .await?;
        Ok(v)
    }
    pub async fn commit(
        &self,
        id: &str,
        epoch: i64,
        clock: &Clock,
        q: &Value,
        ground: usize,
    ) -> Result<Value> {
        let (player, cmd_id) = (field(q, "player")?, field(q, "command_id")?);
        let admin = q["admin"] == true;
        let command = Command::parse(&q["command"], admin)?;
        let w = &self.world;
        let mut conn = self.get().await?;
        let tx = conn.transaction().await?;
        let (version, tick) = self.fence(&tx, id, epoch, true).await?;
        if let Some(r) = tx
            .query_opt(
                "SELECT domain,result FROM commands WHERE world=$1 AND player=$2 AND id=$3",
                &[w, &player, &cmd_id],
            )
            .await?
        {
            if r.get::<_, &str>(0) != id {
                return Err(Failure::invalid("Command ID belongs to another domain"));
            }
            return Ok(json!({"version":version,"duplicate":true,"result":r.get::<_,Value>(1)}));
        }
        if version != clock.version {
            return Err(Failure::CONFLICT);
        }
        if !admin
            && tx
                .query_opt(
                    "SELECT 1 FROM players WHERE world=$1 AND id=$2 AND 'island:'||island=$3",
                    &[w, &player, &id],
                )
                .await?
                .is_none()
        {
            return Err(Failure::FORBIDDEN);
        }
        let mut changes = vec![];
        match command {
            Command::PlaceTile {
                position: [x, y],
                tile,
            } => {
                let (layer, flags) = content::RULES[tile];
                let row=tx.query_one("SELECT COALESCE((SELECT tile FROM tile_edits WHERE world=$1 AND domain=$2 AND key=$3),$4::int)",
                       &[w,&id,&format!("{x}:{y}:0"),&(ground as i32)]).await?;
                let base = content::RULES
                    .get(row.get::<_, i32>(0) as usize)
                    .ok_or(Failure::invalid("Unknown ground"))?
                    .1;
                if base & content::SUPPORTS_OBJECTS == 0
                    && (base & content::SUPPORTS_BRIDGES == 0 || flags & content::SPANS_WATER == 0)
                {
                    return Err(Failure::invalid("Construction requires land or bridge"));
                }
                if flags & content::CLEARS_OVERLAYS != 0 {
                    for z in 1..=5 {
                        changes.push([x, y, z, -1]);
                    }
                }
                changes.push([x, y, layer as i32, tile as i32]);
                for [_, _, z, t] in &changes {
                    tx.execute(
                        "INSERT INTO tile_edits VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9)
                      ON CONFLICT(world,domain,key) DO UPDATE SET tile=EXCLUDED.tile",
                        &[
                            w,
                            &id,
                            &format!("{x}:{y}:{z}"),
                            &x,
                            &y,
                            &(*z as i16),
                            &x.div_euclid(32),
                            &y.div_euclid(32),
                            t,
                        ],
                    )
                    .await?;
                }
                if tx
                    .query_opt(
                        "SELECT 1 FROM tile_edits WHERE world=$1 AND domain=$2 OFFSET $3 LIMIT 1",
                        &[w, &id, &(protocol::EDIT_RECORDS as i64)],
                    )
                    .await?
                    .is_some()
                {
                    return Err(Failure::BUSY);
                }
            }
            Command::SpawnEntity {
                id: entity,
                position,
                inventory,
            } => {
                self.check_room(&tx, id).await?;
                tx.execute("INSERT INTO entities VALUES($1,$2,$3,$4)",&[w,&entity,&id,&json!({"id":entity,"position":position,"inventory":inventory,"frozen":false})]).await?;
            }
        }
        let tick = tick.max(clock.tick);
        let receipt = json!({"changes":changes,"tick":tick});
        tx.execute(
            "INSERT INTO commands VALUES($1,$2,$3,$4,$5)",
            &[w, &player, &cmd_id, &id, &receipt],
        )
        .await?;
        let new_version = self
            .publish(
                &tx,
                id,
                tick,
                &json!({"kind":"domain_changed","changes":changes}),
            )
            .await?;
        let active: bool = tx
            .query_one(
                &format!(
                    "SELECT {} FROM domains d WHERE d.world=$1 AND d.id=$2",
                    has_activity()
                ),
                &[w, &id],
            )
            .await?
            .get(0);
        tx.commit().await?;
        Ok(json!({"result":receipt,"version":new_version,"tick":tick,"active":active}))
    }
}
fn has_activity() -> String {
    format!("EXISTS(SELECT 1 FROM entities e WHERE e.world=d.world AND e.domain=d.id AND NOT COALESCE((data->>'frozen')::boolean,false))
      OR EXISTS(SELECT 1 FROM tile_edits e WHERE e.world=d.world AND e.domain=d.id AND tile IN ({}))",active_tiles())
}
