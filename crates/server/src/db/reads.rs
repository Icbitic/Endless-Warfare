use super::*;
use crate::error::{cell, field};
use tokio_postgres::types::ToSql;

impl Database {
    pub async fn chunk_edits(
        &self,
        id: &str,
        epoch: i64,
        [x, y]: [i32; 2],
    ) -> Result<(i64, Vec<[i32; 4]>)> {
        // One MVCC snapshot checks the lease and reads the version plus
        // local edits. No actor activation or per-chunk write lock.
        let rows=self.get().await?.query("SELECT d.version,e.x,e.y,e.layer::integer,e.tile
            FROM domains d JOIN hosts h ON (h.world,h.id,h.boot)=(d.world,d.host,d.boot)
            LEFT JOIN tile_edits e ON e.world=d.world AND e.domain=d.id AND e.chunk_x=$6 AND e.chunk_y=$7
            WHERE d.world=$1 AND d.id=$2 AND d.host=$3 AND d.boot=$4 AND d.epoch=$5 AND h.expires>clock_timestamp()",
            &[&self.world,&id,&self.host,&self.boot,&epoch,&x,&y]).await?;
        let version = rows.first().ok_or(Failure::FENCED)?.get(0);
        let edits = rows
            .iter()
            .filter_map(|r| {
                r.get::<_, Option<i32>>(1)
                    .map(|x| [x, r.get(2), r.get(3), r.get(4)])
            })
            .collect();
        Ok((version, edits))
    }
    pub async fn snapshot(&self, id: &str, epoch: i64, q: &Value) -> Result<Value> {
        let mut conn = self.get().await?;
        let tx = conn
            .build_transaction()
            .isolation_level(IsolationLevel::RepeatableRead)
            .read_only(true)
            .start()
            .await?;
        let (version, tick) = self.fence(&tx, id, epoch, false).await?;
        let mut v = json!({"id":id,"world":self.world,"host":self.host,"boot":self.boot,"live":true,"epoch":epoch,"version":version,"tick":tick,
            "state":{"tick":tick,"edits":{},"entities":{}}});
        let cursor = q["edit_cursor"].as_str().unwrap_or_default();
        let rows=tx.query("SELECT key,tile FROM tile_edits WHERE world=$1 AND domain=$2 AND key>$3 ORDER BY key LIMIT $4",
            &[&self.world,&id,&cursor,&(protocol::EDIT_PAGE as i64+1)]).await?;
        for row in rows.iter().take(protocol::EDIT_PAGE) {
            v["state"]["edits"][row.get::<_, &str>(0)] = row.get::<_, i32>(1).into();
        }
        if rows.len() > protocol::EDIT_PAGE {
            v["next_edit_cursor"] = rows[protocol::EDIT_PAGE - 1].get::<_, String>(0).into();
        }
        let cursor = q["entity_cursor"].as_str().unwrap_or_default();
        let rows=tx.query("SELECT id,data FROM entities WHERE world=$1 AND domain=$2 AND id>$3 ORDER BY id LIMIT $4",
            &[&self.world,&id,&cursor,&(protocol::ENTITY_PAGE as i64+1)]).await?;
        let mut bytes = v.to_string().len() + 4096;
        for (i, row) in rows.iter().enumerate() {
            let k: &str = row.get(0);
            let data: Value = row.get(1);
            bytes += data.to_string().len() + 6 * k.len() + 16;
            if i >= protocol::ENTITY_PAGE || bytes > protocol::REQUEST_BYTES {
                if i == 0 {
                    return Err(Failure::invalid("Entity exceeds page budget"));
                }
                v["next_entity_cursor"] = rows[i - 1].get::<_, String>(0).into();
                break;
            }
            v["state"]["entities"][k] = data;
        }
        tx.commit().await?;
        Ok(v)
    }
    pub async fn summary(&self, q: &Value) -> Result<Value> {
        let invalid = || Failure::invalid("Invalid map window");
        let [x, y, w, h]: [i32; 4] =
            serde_json::from_value(q["bounds"].clone()).map_err(|_| invalid())?;
        cell(&json!([x, y]))?;
        if !(1..=protocol::MAP_SPAN as i32).contains(&w)
            || !(1..=protocol::MAP_SPAN as i32).contains(&h)
        {
            return Err(invalid());
        }
        let [x2, y2] = cell(&json!([x + w - 1, y + h - 1]))?;
        let (cy, cy2, cx, cx2) = (
            y.div_euclid(32),
            y2.div_euclid(32),
            x.div_euclid(32),
            x2.div_euclid(32),
        );
        let mut conn = self.get().await?;
        let tx = conn
            .build_transaction()
            .isolation_level(IsolationLevel::RepeatableRead)
            .read_only(true)
            .start()
            .await?;
        let mut args: Vec<&(dyn ToSql + Sync)> =
            vec![&self.world, &cy, &cy2, &cx, &cx2, &x, &x2, &y, &y2];
        let window = "e.world=$1 AND e.chunk_y BETWEEN $2 AND $3 AND e.chunk_x BETWEEN $4 AND $5 AND e.x BETWEEN $6 AND $7 AND e.y BETWEEN $8 AND $9";
        let rev:String=tx.query_one(&format!("SELECT md5(COALESCE(string_agg(d.id||':'||d.version::text,',' ORDER BY d.id),''))
          FROM domains d WHERE d.world=$1 AND EXISTS(SELECT 1 FROM tile_edits e WHERE {window} AND e.domain=d.id)"),&args).await?.get(0);
        if q.get("revision").is_some_and(|r| r != &rev) {
            return Err(Failure::CONFLICT);
        }
        let mut v = json!({"revision":rev,"bounds":q["bounds"],"records":[],"complete":true});
        if q["known_revision"] == rev {
            v["not_modified"] = true.into();
        } else {
            let cursor: (i32, i32, String, String);
            let after = if q.get("cursor").is_some() {
                cursor = serde_json::from_value(q["cursor"].clone()).map_err(|_| invalid())?;
                if cursor.2.len() > 128 || cursor.3.len() > 128 || field(q, "revision").is_err() {
                    return Err(invalid());
                }
                args.extend_from_slice(&[&cursor.0, &cursor.1, &cursor.2, &cursor.3]);
                " AND (e.chunk_y,e.chunk_x,e.key,e.domain)>($10,$11,$12,$13)"
            } else {
                ""
            };
            let rows=tx.query(&format!("SELECT jsonb_build_array(x,y,layer,tile), jsonb_build_array(chunk_y,chunk_x,key,domain)
              FROM tile_edits e WHERE {window}{after} ORDER BY chunk_y,chunk_x,key,domain LIMIT {}",protocol::MAP_PAGE+1),&args).await?;
            if rows.len() > protocol::MAP_PAGE {
                v["next_cursor"] = rows[protocol::MAP_PAGE - 1].get(1);
                v["complete"] = false.into();
            }
            v["records"] = Value::Array(
                rows.iter()
                    .take(protocol::MAP_PAGE)
                    .map(|r| r.get(0))
                    .collect(),
            );
        }
        tx.commit().await?;
        Ok(v)
    }
    pub async fn versions(&self, domains: &[String]) -> Result<Vec<Value>> {
        if domains.is_empty() {
            return Ok(vec![]);
        }
        // Only one gateway dispatches an outbox entry. Other subscribers
        // can still get the exact same delta during revision reconciliation.
        // Use the current epoch so migration forces clients to revalidate.
        let rows = self.get().await?.query(
            "SELECT jsonb_build_object('type','event','domain',d.id,'version',d.version,
                    'epoch',d.epoch,'payload',COALESCE(o.payload,jsonb_build_object('kind','resync')))
             FROM domains d LEFT JOIN outbox o
               ON (o.world,o.domain,o.version)=(d.world,d.id,d.version)
             WHERE d.world=$1 AND d.id=ANY($2)",
            &[&self.world, &domains],
        ).await?;
        Ok(rows.iter().map(|r| r.get(0)).collect())
    }
    // Publish before acknowledging. Other gateways catch up from revisions.
    pub async fn dispatch(&self, send: impl Fn(Value)) -> Result<()> {
        let mut conn = self.get().await?;
        let tx = conn.transaction().await?;
        let rows=tx.query("SELECT o.id,jsonb_build_object('type','event','domain',o.domain,'version',o.version,'epoch',d.epoch,'payload',o.payload)
           FROM outbox o JOIN domains d ON d.world=o.world AND d.id=o.domain WHERE o.world=$1 AND NOT o.delivered ORDER BY o.id LIMIT 64 FOR UPDATE OF o SKIP LOCKED",&[&self.world]).await?;
        if !rows.is_empty() {
            let mut ids = Vec::<i64>::new();
            for r in rows {
                ids.push(r.get(0));
                send(r.get(1));
            }
            tx.execute(
                "UPDATE outbox SET delivered=true WHERE world=$1 AND id=ANY($2)",
                &[&self.world, &ids],
            )
            .await?;
        }
        tx.commit().await?;
        Ok(())
    }
    pub async fn prune(&self) -> Result<()> {
        // A bounded tail lets a different gateway catch up on its next poll.
        self.get()
            .await?
            .execute(
                "DELETE FROM outbox WHERE world=$1 AND id IN (
                SELECT id FROM outbox WHERE world=$1 AND delivered
                ORDER BY id DESC OFFSET 1024 LIMIT 2048
            )",
                &[&self.world],
            )
            .await?;
        Ok(())
    }
}
