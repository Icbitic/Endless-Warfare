use super::*;
use crate::error::{cell, field};

impl Database {
    // Caller holds the destination row. Prepared transfers reserve a slot
    // until the atomic move, including across process death.
    pub(super) async fn check_room(&self, tx: &Transaction<'_>, dest: &str) -> Result<()> {
        let count:i64=tx.query_one("SELECT (SELECT count(*) FROM entities WHERE world=$1 AND domain=$2)
             + (SELECT count(*) FROM transfers WHERE world=$1 AND destination=$2 AND status='prepared')",
             &[&self.world,&dest]).await?.get(0);
        if count >= protocol::ENTITIES as i64 {
            return Err(Failure::BUSY);
        }
        Ok(())
    }

    // Hold the source actor until the frozen record and recovery intent are durable.
    pub async fn prepare(&self, source: &str, epoch: i64, q: &Value) -> Result<Value> {
        let (id, dest, entity) = (
            field(q, "transfer_id")?,
            field(q, "destination")?,
            field(q, "entity")?,
        );
        let pos = cell(&q["position"])?;
        if source == dest {
            return Err(Failure::invalid("Transfer requires two domains"));
        }
        let w = &self.world;
        let mut conn = self.get().await?;
        let tx = conn.transaction().await?;
        tx.query_one(
            "SELECT pg_advisory_xact_lock(hashtextextended($1,0))",
            &[&format!("{w}|transfer|{id}")],
        )
        .await?;
        tx.query(
            "SELECT id FROM domains WHERE world=$1 AND id IN ($2,$3) ORDER BY id FOR UPDATE",
            &[w, &source, &dest],
        )
        .await?;
        self.fence(&tx, source, epoch, false).await?;
        if let Some(row) = tx
            .query_opt(
                "SELECT to_jsonb(t) FROM transfers t WHERE world=$1 AND id=$2",
                &[w, &id],
            )
            .await?
        {
            let v: Value = row.get(0);
            if v["source"] != source
                || v["destination"] != dest
                || v["entity"] != entity
                || v["payload"]["position"] != json!(pos)
            {
                return Err(Failure::invalid(
                    "Transfer ID reused with different contents",
                ));
            }
            return Ok(v);
        }
        if tx
            .query_opt(
                "SELECT 1 FROM domains WHERE world=$1 AND id=$2",
                &[w, &dest],
            )
            .await?
            .is_none()
        {
            return Err(Failure::OFFLINE);
        }
        self.check_room(&tx, dest).await?;
        let row=tx.query_opt("UPDATE entities SET data=jsonb_set(data,'{frozen}','true') WHERE world=$1 AND domain=$2 AND id=$3
              AND NOT COALESCE((data->>'frozen')::boolean,false) RETURNING data",&[w,&source,&entity]).await?.ok_or(Failure::CONFLICT)?;
        let mut payload: Value = row.get(0);
        payload["position"] = json!(pos);
        payload["frozen"] = false.into();
        let v=tx.query_one("INSERT INTO transfers AS t VALUES($1,$2,$3,$4,$5,'prepared',$6) RETURNING to_jsonb(t)",
            &[w,&id,&source,&dest,&entity,&payload]).await?.get(0);
        tx.execute(
            "UPDATE domains SET version=version+1 WHERE world=$1 AND id=$2",
            &[w, &source],
        )
        .await?;
        tx.commit().await?;
        Ok(v)
    }
    // Called either immediately or after both domains have recovered. The
    // transfer row serializes competing retries. Domain locks are always ordered.
    pub async fn finish(&self, id: &str) -> Result<Value> {
        let w = &self.world;
        let mut conn = self.get().await?;
        let tx = conn.transaction().await?;
        let mut v: Value = tx
            .query_opt(
                "SELECT to_jsonb(t) FROM transfers t WHERE world=$1 AND id=$2 FOR UPDATE",
                &[w, &id],
            )
            .await?
            .ok_or(Failure::invalid("Unknown transfer"))?
            .get(0);
        if v["status"] == "committed" {
            return Ok(v);
        }
        let (source, dest, entity) = (
            field(&v, "source")?,
            field(&v, "destination")?,
            field(&v, "entity")?,
        );
        let locked=tx.query("SELECT d.id FROM domains d JOIN hosts h ON (h.world,h.id,h.boot)=(d.world,d.host,d.boot)
               WHERE d.world=$1 AND d.id IN ($2,$3) AND h.expires>clock_timestamp() ORDER BY d.id FOR UPDATE OF d",
               &[w,&source,&dest]).await?;
        if locked.len() != 2 {
            return Err(Failure::OFFLINE);
        }
        let n: i64 = tx
            .query_one(
                "SELECT count(*) FROM entities WHERE world=$1 AND domain=$2",
                &[w, &dest],
            )
            .await?
            .get(0);
        if n >= protocol::ENTITIES as i64 {
            return Err(Failure::BUSY);
        }
        let moved=tx.execute("UPDATE entities SET domain=$4,data=$5 WHERE world=$1 AND id=$2 AND domain=$3 AND (data->>'frozen')::boolean",
            &[w,&entity,&source,&dest,&v["payload"]]).await?;
        if moved != 1 {
            return Err(Failure::CONFLICT);
        }
        for (domain, kind) in [(source, "entity_left"), (dest, "entity_arrived")] {
            self.publish(&tx, domain, 0, &json!({"kind":kind,"entity":entity}))
                .await?;
        }
        tx.execute(
            "UPDATE transfers SET status='committed' WHERE world=$1 AND id=$2",
            &[w, &id],
        )
        .await?;
        tx.commit().await?;
        v["status"] = "committed".into();
        Ok(v)
    }
    pub async fn recover(&self) -> Result<()> {
        let rows=self.get().await?.query("SELECT id,source,destination FROM transfers WHERE world=$1 AND status='prepared' ORDER BY id LIMIT 64",&[&self.world]).await?;
        for r in rows {
            let recover = async {
                self.place(r.get(1), false, None).await?;
                self.place(r.get(2), false, None).await?;
                self.finish(r.get(0)).await
            };
            if let Err(e) = recover.await {
                eprintln!("Transfer recovery deferred: {e}");
            }
        }
        Ok(())
    }
}
