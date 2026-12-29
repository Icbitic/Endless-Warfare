use super::{
    State,
    error::{Failure, Result, field},
    request::chunk,
    wire::{self, Identity},
};
use serde_json::{Value, json};
use std::{
    collections::HashMap,
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::{
    net::TcpStream,
    sync::{broadcast, mpsc},
    task::JoinSet,
    time::timeout,
};
const SUBSCRIPTIONS: usize = 192;
#[derive(Default)]
struct Interest {
    wanted: HashMap<[i32; 2], String>,
    versions: HashMap<[i32; 2], (String, i64, i64)>,
}
impl Interest {
    fn request(&mut self, m: &Value) -> Result<()> {
        let coords = chunk(&m["coords"])?;
        if self.wanted.len() >= SUBSCRIPTIONS && !self.wanted.contains_key(&coords) {
            return Err(Failure::BUSY);
        }
        self.wanted.insert(coords, field(m, "id")?.to_owned());
        Ok(())
    }
    fn unsubscribe(&mut self, m: &Value) {
        if let Some(a) = m["chunks"].as_array() {
            for c in a.iter().take(SUBSCRIPTIONS).filter_map(|c| chunk(c).ok()) {
                self.wanted.remove(&c);
                self.versions.remove(&c);
            }
        }
    }
    fn complete(&mut self, request: &Value, r: &Value) -> bool {
        if request["type"] != "chunk" {
            return true;
        }
        let Ok(c) = chunk(&request["coords"]) else {
            return true;
        };
        if self.wanted.get(&c).is_none_or(|id| request["id"] != *id) {
            return false;
        }
        if r["type"] == "chunk" {
            self.versions.insert(
                c,
                (
                    r["domain"].as_str().unwrap().into(),
                    r["epoch"].as_i64().unwrap(),
                    r["version"].as_i64().unwrap(),
                ),
            );
        } else {
            self.wanted.remove(&c);
            self.versions.remove(&c);
        }
        true
    }
    fn changed(&mut self, event: &Value) -> bool {
        let mut send = false;
        for (domain, ep, v) in self.versions.values_mut() {
            if event["domain"] != *domain {
                continue;
            }
            let epoch = event["epoch"].as_i64().unwrap_or(0);
            let version = event["version"].as_i64().unwrap_or(0);
            if epoch >= *ep && version >= *v && (epoch > *ep || version > *v) {
                *ep = epoch;
                *v = version;
                send = true;
            }
        }
        send
    }
}
impl State {
    pub async fn serve(self: Arc<Self>, socket: TcpStream) -> Result<()> {
        let (mut stream, who) = timeout(Duration::from_secs(10), async {
            let mut stream = wire::accept(socket, self.accept.as_ref()).await?;
            let who = wire::identify(&self.config, &wire::read(&mut stream).await?)?;
            Ok::<_, Failure>((stream, who))
        })
        .await
        .map_err(|_| Failure::OFFLINE)??;
        let player = matches!(who, Identity::Player(_));
        let initial = match &who {
            Identity::Player(player) => self
                .welcome(player)
                .await
                .unwrap_or_else(|e| json!({"type":"rejected","error":e.message})),
            _ => json!({"type":"authenticated"}),
        };
        wire::write(&mut stream, &initial).await?;
        if initial["type"] == "rejected" {
            return Ok(());
        }
        let who = Arc::new(who);
        let limit = if matches!(*who, Identity::Internal) {
            1000
        } else {
            160
        };
        let mut events = self.events.subscribe();
        let mut interest = Interest::default();
        let mut pending = JoinSet::new();
        let mut sync = tokio::time::interval(Duration::from_millis(500));
        sync.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        let mut queries = JoinSet::new();
        let (mut reader, mut writer) = tokio::io::split(stream);
        let (tx, mut incoming) = mpsc::channel(8);
        // A read_exact must survive selection of other branches mid-frame.
        let read_loop = async move {
            while let Ok(v) = wire::read(&mut reader).await {
                if tx.send(v).await.is_err() {
                    break;
                }
            }
        };
        tokio::pin!(read_loop);
        let mut window = Instant::now();
        let mut count = 0;
        let mut map_after = window;
        let mut mapping = false;
        loop {
            let out = tokio::select! {
                _=&mut read_loop=>break,
                Some(m)=incoming.recv()=>{
                    if window.elapsed()>=Duration::from_secs(1){window=Instant::now();count=0}
                    count+=1;
                    if count>limit{return Err(Failure::BUSY)}
                    if m["type"]=="ping"{json!({"type":"pong"})}
                    else if player&&m["type"]=="unsubscribe"{interest.unsubscribe(&m);continue}
                    else{
                        let map=player&&m["type"]=="map_summary";
                        let check=if pending.len()>=24||map&&(mapping||Instant::now()<map_after){Err(Failure::BUSY)}
                            else if player&&m["type"]=="chunk"{interest.request(&m)}else{Ok(())};
                        if let Err(e)=check{
                            let mut r=e.response();r["id"]=m["id"].clone();r["type"]="result".into();r
                        }else{
                            if map{map_after=Instant::now()+Duration::from_millis(50);mapping=true;}
                            let state=self.clone();let who=who.clone();
                            pending.spawn(async move{let reply=state.request(&who,&m).await;(m,reply)});
                            continue
                        }
                    }
                }
                Some(done)=pending.join_next()=>{
                    let (m,r):(Value,Value)=done.map_err(|_|Failure::OFFLINE)?;
                    if m["type"]=="map_summary"{mapping=false;}
                    if !interest.complete(&m,&r){continue}
                    r
                }
                event=events.recv(),if player=>{
                    match event{
                        Ok(v) if interest.changed(&v)=>v,
                        Err(broadcast::error::RecvError::Lagged(_))=>{sync.reset_immediately();continue}
                        _=>continue
                    }
                }
                _=sync.tick(),if player&&!interest.versions.is_empty()&&queries.is_empty()=>{
                    let mut ids:Vec<_>=interest.versions.values().map(|(s,_,_)|s.clone()).collect();
                    ids.sort();ids.dedup();
                    let db=self.db.clone();
                    queries.spawn(async move{db.versions(&ids).await});
                    continue
                }
                Some(result)=queries.join_next()=>{
                    if let Ok(Ok(batch))=result{
                        for event in batch{
                            if interest.changed(&event){
                                timeout(Duration::from_secs(5),wire::write(&mut writer,&event)).await.map_err(|_|Failure::OFFLINE)??;
                            }
                        }
                    }
                    continue
                }
            };
            timeout(Duration::from_secs(5), wire::write(&mut writer, &out))
                .await
                .map_err(|_| Failure::OFFLINE)??;
        }
        Ok(())
    }
}

#[test]
fn replace_and_unsubscribe_discard_late_pages() {
    let mut interest = Interest::default();
    let request = json!({"type":"chunk","coords":[-1,9],"id":"first"});
    let response = json!({"type":"chunk","domain":"test","version":4,"epoch":2});
    interest.request(&request).unwrap();
    let mut newer = request.clone();
    newer["id"] = "newer".into();
    interest.request(&newer).unwrap();
    assert!(!interest.complete(&request, &response));
    assert!(interest.complete(&newer, &response));
    assert!(!interest.changed(&json!({"domain":"test","epoch":1,"version":7})));
    assert!(interest.changed(&json!({"domain":"test","epoch":2,"version":5})));
    interest.unsubscribe(&json!({"chunks":[[-1,9]]}));
    assert!(!interest.complete(&newer, &response));
    assert!(interest.versions.is_empty());
}
