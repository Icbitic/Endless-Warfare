use super::*;

impl Database {
    pub async fn home(&self, player: &str) -> Result<(i64, Option<Value>)> {
        let conn = self.get().await?;
        let r=conn.query_one("SELECT w.claim_page,p.home FROM worlds w LEFT JOIN players p ON p.world=w.id AND p.id=$2 WHERE w.id=$1",&[&self.world,&player]).await?;
        Ok((r.get(0), r.get(1)))
    }
    // Region discovery is outside this transaction. Recheck the page and
    // permanent identity after acquiring the per-world allocation lock.
    pub async fn claim(
        &self,
        player: &str,
        region: i64,
        candidates: Value,
    ) -> Result<Option<Value>> {
        let mut conn = self.get().await?;
        let tx = conn.transaction().await?;
        let w = &self.world;
        let page: i64 = tx
            .query_one("SELECT claim_page FROM worlds WHERE id=$1 FOR UPDATE", &[w])
            .await?
            .get(0);
        if let Some(row) = tx
            .query_opt(
                "SELECT home FROM players WHERE world=$1 AND id=$2",
                &[w, &player],
            )
            .await?
        {
            return Ok(Some(row.get(0)));
        }
        if page != region / 16 {
            return Ok(None);
        }
        let next=tx.query_opt("SELECT c.value FROM jsonb_array_elements($2::jsonb) WITH ORDINALITY AS c(value,ordinal)
          WHERE NOT EXISTS(SELECT 1 FROM players p WHERE p.world=$1 AND p.island=c.value->>'island') ORDER BY c.ordinal LIMIT 1",&[w,&candidates]).await?;
        if let Some(row) = next {
            let home: Value = row.get(0);
            tx.execute(
                "INSERT INTO players VALUES($1,$2,$3::jsonb->>'island',$3)",
                &[w, &player, &home],
            )
            .await?;
            tx.commit().await?;
            return Ok(Some(home));
        }
        if region % 16 == 15 {
            tx.execute(
                "UPDATE worlds SET claim_page=claim_page+1 WHERE id=$1",
                &[w],
            )
            .await?;
        }
        tx.commit().await?;
        Ok(None)
    }
    pub async fn place(&self, id: &str, migrate: bool, target: Option<&str>) -> Result<Value> {
        let mut conn = self.get().await?;
        let w = &self.world;
        if !migrate
            && let Some(r) = conn
                .query_opt(
                    "SELECT to_jsonb(d)||jsonb_build_object('endpoint',h.endpoint,'live',true)
            FROM domains d JOIN hosts h ON (h.world,h.id,h.boot)=(d.world,d.host,d.boot)
            WHERE d.world=$1 AND d.id=$2 AND h.expires>clock_timestamp()",
                    &[w, &id],
                )
                .await?
        {
            // The receiving host still fences every operation.
            return Ok(r.get(0));
        }
        let tx = conn.transaction().await?;
        tx.query_one(
            "SELECT pg_advisory_xact_lock(hashtextextended($1,0))",
            &[&format!("{w}|{id}")],
        )
        .await?;
        let row=tx.query_opt("SELECT EXISTS(SELECT 1 FROM hosts h WHERE (h.world,h.id,h.boot)=(d.world,d.host,d.boot)
             AND h.expires>clock_timestamp()) FROM domains d WHERE d.world=$1 AND d.id=$2 FOR UPDATE",&[w,&id]).await?;
        if migrate || !row.is_some_and(|r| r.get(0)) {
            let h=tx.query_opt("SELECT h.id,h.boot FROM hosts h LEFT JOIN domains d ON (d.world,d.host,d.boot)=(h.world,h.id,h.boot)
                    WHERE h.world=$1 AND h.expires>clock_timestamp() AND ($2::text IS NULL OR h.id=$2)
                    GROUP BY h.id,h.boot ORDER BY count(d.id),h.id LIMIT 1",&[w,&target]).await?.ok_or(Failure::OFFLINE)?;
            tx.execute("INSERT INTO domains(world,id,host,boot) VALUES($1,$2,$3,$4)
                ON CONFLICT(world,id) DO UPDATE SET host=EXCLUDED.host,boot=EXCLUDED.boot,epoch=domains.epoch+1",
                &[w,&id,&h.get::<_,String>(0),&h.get::<_,String>(1)]).await?;
        }
        let result = tx
            .query_opt(
                "SELECT to_jsonb(d)||jsonb_build_object('endpoint',h.endpoint,'live',true)
           FROM domains d JOIN hosts h ON (h.world,h.id,h.boot)=(d.world,d.host,d.boot)
           WHERE d.world=$1 AND d.id=$2 AND h.expires>clock_timestamp()",
                &[w, &id],
            )
            .await?
            .ok_or(Failure::OFFLINE)?;
        tx.commit().await?;
        Ok(result.get(0))
    }
    pub async fn status(&self, q: &Value) -> Result<Value> {
        let conn = self.get().await?;
        let mut data = json!({});
        for (key, cursor, limit, query) in [
            (
                "hosts",
                "host_cursor",
                64,
                "SELECT id,boot,endpoint,expires>clock_timestamp() AS live FROM hosts WHERE world=$1 AND id>$2",
            ),
            (
                "domains",
                "domain_cursor",
                128,
                "SELECT d.id,d.host,d.boot,d.epoch,d.version,EXISTS(SELECT 1 FROM hosts h WHERE (h.world,h.id,h.boot)=(d.world,d.host,d.boot) AND h.expires>clock_timestamp()) AS live FROM domains d WHERE d.world=$1 AND d.id>$2",
            ),
            (
                "transfers",
                "transfer_cursor",
                64,
                "SELECT id,source,destination,entity,status FROM transfers WHERE world=$1 AND id>$2",
            ),
        ] {
            let after = q[cursor].as_str().unwrap_or_default();
            let mut rows: Vec<Value> = conn
                .query(
                    &format!(
                        "SELECT to_jsonb(t) FROM ({query} ORDER BY id LIMIT {}) t",
                        limit + 1
                    ),
                    &[&self.world, &after],
                )
                .await?
                .iter()
                .map(|r| r.get(0))
                .collect();
            if rows.len() > limit {
                rows.pop();
                data[format!("next_{cursor}")] = rows[limit - 1]["id"].clone();
            }
            data[key] = rows.into();
        }
        Ok(data)
    }
}
