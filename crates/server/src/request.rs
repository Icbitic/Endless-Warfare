use super::{
    State,
    config::Role,
    db::Command,
    error::{Failure, Result, cell, field, pair},
    wire::Identity,
};
use serde_json::{Value, json};

pub fn chunk(v: &Value) -> Result<[i32; 2]> {
    let [x, y] = pair(v)?;
    let limit = (crate::protocol::COORDINATE / 32) as u32;
    if x.unsigned_abs() >= limit || y.unsigned_abs() >= limit {
        return Err(Failure::invalid("Chunk out of bounds"));
    }
    Ok([x, y])
}
impl State {
    pub async fn welcome(&self, player: &str) -> Result<Value> {
        let (page, mut home) = self.db.home(player).await?;
        if home.is_none() {
            for region in page * 16..self.generation.group_count() {
                let candidates = self.generation.homes(region).await?;
                home = self.db.claim(player, region, candidates).await?;
                if home.is_some() {
                    break;
                }
            }
        }
        let home = home.ok_or(Failure::new("not_found", "No available islands"))?;
        Ok(
            json!({"type":"welcome","player":player,"manifest":self.manifest,"home":home,"geography":self.generation.geography_id(),"survey_keys":self.generation.survey_keys()}),
        )
    }
    async fn route(&self, id: &str, mut q: Value) -> Result<Value> {
        for _ in 0..3 {
            let p = self.db.place(id, false, None).await?;
            q["domain"] = id.into();
            q["epoch"] = p["epoch"].clone();
            let mut answer = self.links.rpc(&self.config, &p, q.clone()).await?;
            if answer["ok"] == true {
                return Ok(answer["value"].take());
            }
            if answer["code"] == "fenced" {
                continue;
            }
            return Err(Failure::remote(&answer));
        }
        Err(Failure::FENCED)
    }
    async fn at(&self, v: &Value) -> Result<String> {
        self.generation
            .domain(cell(v)?.map(|n| n.div_euclid(32)))
            .await
    }
    async fn host(&self, q: &Value) -> Result<Value> {
        if self.config.role != Role::Host {
            return Err(Failure::FORBIDDEN);
        }
        if q["action"] == "metrics" {
            return Ok(
                json!({"simulation_workers":self.config.workers.unwrap_or(2),"actors":self.actors.len(),
              "database_queue_age":self.db.stats(),"generation":self.generation.stats(),"caches":self.generation.caches()}),
            );
        }
        let id = field(q, "domain")?;
        let epoch = q["epoch"].as_i64().ok_or(Failure::FENCED)?;
        if q["action"] == "chunk" {
            let c = chunk(&q["coords"])?;
            let (version, edits) = self.db.chunk_edits(id, epoch, c).await?;
            let payload = self.generation.encode(c, edits).await?;
            return Ok(json!({"chunk":payload,"version":version,"epoch":epoch}));
        }
        let ground = if q["action"] == "command" && q["command"]["type"] == "place_tile" {
            self.generation
                .ground(cell(&q["command"]["position"])?)
                .await?
        } else {
            0
        };
        self.actors.submit(q.clone(), ground).await
    }
    async fn admin(&self, m: &Value) -> Result<Value> {
        let id = field(m, "id")?;
        match field(m, "op")? {
            "status" => self.db.status(m).await,
            "metrics" => {
                let mut result = json!({});
                let status = self.db.status(m).await?;
                for p in status["hosts"].as_array().unwrap() {
                    if p["live"] != true {
                        continue;
                    }
                    result[field(p, "id")?] = match self
                        .links
                        .rpc(&self.config, p, json!({"action":"metrics"}))
                        .await
                    {
                        Ok(mut reply) => reply["value"].take(),
                        Err(e) => e.response(),
                    };
                }
                Ok(result)
            }
            "ensure" | "migrate" => {
                self.db
                    .place(
                        field(m, "domain")?,
                        m["op"] == "migrate",
                        m["destination_host"].as_str(),
                    )
                    .await
            }
            "snapshot" => {
                let mut r = m.clone();
                r["action"] = "snapshot".into();
                self.route(field(m, "domain")?, r).await
            }
            "spawn_entity" => {
                let domain = self.at(&m["position"]).await?;
                let command = json!({"type":"spawn_entity","id":m["entity"],"position":m["position"],
                    "inventory":m.get("inventory").cloned().unwrap_or_else(||json!({}))});
                Command::parse(&command, true)?;
                self.route(&domain,json!({"action":"command","admin":true,"player":"administrator","command_id":id,"command":command})).await
            }
            "transfer_entity" => {
                let dest = self.at(&m["position"]).await?;
                self.db.place(&dest, false, None).await?;
                self.route(field(m,"source")?,json!({"action":"transfer","admin":true,"destination":dest,
                    "transfer_id":id,"position":m["position"],"prepare_only":m["prepare_only"],"entity":m["entity"]})).await
            }
            _ => Err(Failure::invalid("Unknown admin operation")),
        }
    }
    async fn execute(&self, who: &Identity, m: &Value) -> Result<Value> {
        let id = field(m, "id")?;
        match (who, field(m, "type")?) {
            (Identity::Internal, "rpc") => self.host(&m["request"]).await,
            (Identity::Admin, "admin") => self.admin(m).await,
            (Identity::Player(player), "command") => {
                Command::parse(&m["command"], false)?;
                let d = self.at(&m["command"]["position"]).await?;
                let mut value=self.route(&d,json!({"action":"command","command_id":id,"player":player,"command":m["command"]})).await?;
                Ok(value["result"].take())
            }
            (Identity::Player(_), "map_page") => {
                let step = m["step"].as_i64().and_then(|s| i32::try_from(s).ok());
                let coords = pair(&m["coords"])?;
                let key = step
                    .and_then(|s| ew_terrain::Page::new(s, coords))
                    .ok_or(Failure::invalid("Invalid geographic page"))?;
                self.generation.page(key).await
            }
            (Identity::Player(_), "map_summary") => self.db.summary(m).await,
            (Identity::Player(_), "chunk") => {
                let d = self.generation.domain(chunk(&m["coords"])?).await?;
                let mut r = self
                    .route(&d, json!({"action":"chunk","coords":m["coords"]}))
                    .await?;
                r["type"] = "chunk".into();
                r["domain"] = d.into();
                r["coords"] = m["coords"].clone();
                r["id"] = id.into();
                Ok(r)
            }
            _ => Err(Failure::invalid("Unknown operation")),
        }
    }
    pub async fn request(&self, who: &Identity, m: &Value) -> Value {
        let mut reply = match self.execute(who, m).await {
            Ok(v) if m["type"] == "chunk" => return v,
            Ok(v) => json!({"ok":true,"value":v}),
            Err(e) => e.response(),
        };
        reply["type"] = if matches!(who, Identity::Internal) {
            "reply"
        } else {
            "result"
        }
        .into();
        reply["id"] = m["id"].clone();
        reply
    }
}
