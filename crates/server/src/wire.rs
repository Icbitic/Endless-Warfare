use crate::{
    config::{Config, Role, local},
    error::{Failure, Result, field},
    protocol,
};
use serde_json::{Value, json};
use std::{collections::HashMap, sync::Arc, time::Duration};
use tokio::{
    io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt},
    net::TcpStream,
    sync::Mutex,
    time::timeout,
};
use tokio_rustls::{TlsAcceptor, TlsConnector, rustls::pki_types::ServerName};

pub trait Duplex: AsyncRead + AsyncWrite + Unpin + Send {}
impl<T: AsyncRead + AsyncWrite + Unpin + Send> Duplex for T {}
pub type Stream = Box<dyn Duplex>;

pub async fn read<R: AsyncRead + Unpin + ?Sized>(s: &mut R) -> Result<Value> {
    let n = s.read_u32().await? as usize;
    if n == 0 || n > protocol::FRAME_BYTES {
        return Err(Failure::invalid("Invalid frame length"));
    }
    let mut data = vec![0; n];
    s.read_exact(&mut data).await?;
    let v: Value = serde_json::from_slice(&data).map_err(|_| Failure::invalid("Invalid JSON"))?;
    if !v.is_object()
        || v.get("id")
            .is_some_and(|id| id.as_str().is_none_or(|s| s.len() > 128))
    {
        return Err(Failure::invalid("Invalid envelope"));
    }
    Ok(v)
}
pub async fn write<W: AsyncWrite + Unpin + ?Sized>(s: &mut W, value: &Value) -> Result<()> {
    let data = serde_json::to_vec(value).map_err(|_| Failure::invalid("Invalid message"))?;
    if data.len() > protocol::FRAME_BYTES {
        return Err(Failure::invalid("Oversize reply"));
    }
    s.write_u32(data.len() as u32).await?;
    s.write_all(&data).await?;
    s.flush().await?;
    Ok(())
}
pub async fn accept(socket: TcpStream, tls: Option<&TlsAcceptor>) -> Result<Stream> {
    socket.set_nodelay(true)?;
    Ok(match tls {
        Some(t) => Box::new(t.accept(socket).await?),
        None => Box::new(socket),
    })
}
async fn connect(endpoint: &Value, tls: Option<&TlsConnector>, secret: &str) -> Result<Stream> {
    let addr = field(endpoint, "address")?;
    let port = endpoint["port"]
        .as_u64()
        .and_then(|n| u16::try_from(n).ok())
        .ok_or(Failure::OFFLINE)?;
    let socket = TcpStream::connect((addr, port)).await?;
    socket.set_nodelay(true)?;
    let mut stream: Stream = if endpoint["tls"] == true {
        let name = ServerName::try_from(field(endpoint, "tls_name")?.to_owned())
            .map_err(|_| Failure::OFFLINE)?;
        Box::new(tls.ok_or(Failure::OFFLINE)?.connect(name, socket).await?)
    } else if local(addr) {
        Box::new(socket)
    } else {
        return Err(Failure::FORBIDDEN);
    };
    write(&mut stream, &json!({"type":"internal","secret":secret})).await?;
    if read(&mut stream).await?["type"] != "authenticated" {
        return Err(Failure::FORBIDDEN);
    }
    Ok(stream)
}
pub enum Identity {
    Internal,
    Admin,
    Player(String),
}
pub fn identify(c: &Config, m: &Value) -> Result<Identity> {
    use sha2::{Digest, Sha256};
    use subtle::ConstantTimeEq;
    let kind = field(m, "type")?;
    if kind == "hello" && c.role == Role::Control && m["protocol"] == protocol::VERSION {
        let key = field(m, "credential")?;
        if key.len() == 64 && key.bytes().all(|v| v.is_ascii_hexdigit()) {
            return Ok(Identity::Player(hex::encode(Sha256::digest(
                key.as_bytes(),
            ))));
        }
    }
    let secret = m["secret"].as_str().unwrap_or("");
    if c.secret.as_bytes().ct_eq(secret.as_bytes()).into() {
        if kind == "internal" && c.role == Role::Host {
            return Ok(Identity::Internal);
        }
        if kind == "admin" && c.role == Role::Control {
            return Ok(Identity::Admin);
        }
    }
    Err(Failure::FORBIDDEN)
}

// One outstanding request per checked-out link. On timeout or cancellation
// the link is dropped so a late reply cannot satisfy another request.
pub struct Links {
    tls: Option<TlsConnector>,
    idle: Mutex<HashMap<String, Vec<Stream>>>,
    slots: Arc<tokio::sync::Semaphore>,
}
impl Links {
    pub fn new(tls: Option<TlsConnector>) -> Self {
        Self {
            tls,
            idle: Mutex::default(),
            slots: Arc::new(tokio::sync::Semaphore::new(96)),
        }
    }
    pub async fn rpc(&self, c: &Config, p: &Value, q: Value) -> Result<Value> {
        let _slot = self.slots.try_acquire().map_err(|_| Failure::BUSY)?;
        let boot = field(p, "boot")?.to_owned();
        let idle = self.idle.lock().await.get_mut(&boot).and_then(Vec::pop);
        let mut s = if let Some(s) = idle {
            s
        } else {
            timeout(
                Duration::from_secs(5),
                connect(&p["endpoint"], self.tls.as_ref(), &c.secret),
            )
            .await
            .map_err(|_| Failure::OFFLINE)??
        };
        let answer = timeout(Duration::from_secs(40), async {
            write(&mut s, &json!({"type":"rpc","id":"rpc","request":q})).await?;
            read(&mut s).await
        })
        .await
        .map_err(|_| Failure::new("timeout", "Host request timed out"))??;
        if answer["type"] != "reply" || answer["id"] != "rpc" {
            return Err(Failure::OFFLINE);
        }
        let mut idle = self.idle.lock().await;
        if idle.len() >= 64 && !idle.contains_key(&boot) {
            idle.clear();
        }
        let list = idle.entry(boot).or_default();
        if list.len() < 16 {
            list.push(s)
        }
        Ok(answer)
    }
}
