use anyhow::{Context, Result, ensure};
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    net::IpAddr,
    path::{Path, PathBuf},
    sync::Arc,
};
use tokio_rustls::{
    TlsAcceptor, TlsConnector,
    rustls::{
        self,
        pki_types::{CertificateDer, PrivateKeyDer, pem::PemObject},
    },
};

#[derive(Deserialize, Clone, Copy, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Role {
    Control,
    Host,
}

#[derive(Deserialize)]
pub struct Config {
    pub role: Role,
    pub world: String,
    pub port: u16,
    pub secret: String,
    pub dsn: String,
    #[serde(default)]
    pub id: String,
    #[serde(default = "localhost")]
    pub bind: String,
    #[serde(default = "localhost")]
    pub advertise: String,
    pub tls_name: Option<String>,
    pub tls_certificate: Option<PathBuf>,
    pub tls_ca: Option<PathBuf>,
    pub tls_key: Option<PathBuf>,
    pub database_ca: Option<PathBuf>,
    pub seed: Option<i64>,
    pub workers: Option<usize>,
    pub database_workers: Option<usize>,
    pub generation_workers: Option<usize>,
    pub terrain_cache: Option<PathBuf>,
}
fn localhost() -> String {
    "127.0.0.1".into()
}
pub fn local(host: &str) -> bool {
    host == "localhost" || host.parse::<IpAddr>().is_ok_and(|ip| ip.is_loopback())
}
// Pin the provider used by the existing TCP/TLS and PostgreSQL clients.
// ring has no post-quantum groups. Avoid the C++ build dependency of aws-lc.
#[expect(deprecated, reason = "explicit ring provider")]
fn provider() -> Arc<rustls::crypto::CryptoProvider> {
    Arc::new(rustls::crypto::ring::default_provider())
}
pub fn trust(path: &Path) -> Result<rustls::ClientConfig> {
    let mut roots = rustls::RootCertStore::empty();
    for cert in CertificateDer::pem_file_iter(path)? {
        roots.add(cert?)?;
    }
    ensure!(!roots.is_empty(), "Empty CA file");
    Ok(rustls::ClientConfig::builder_with_provider(provider())
        .with_safe_default_protocol_versions()?
        .with_root_certificates(roots)
        .with_no_client_auth())
}
impl Config {
    pub fn load(path: &Path) -> Result<Self> {
        let mut c: Self = serde_json::from_slice(&std::fs::read(path)?)?;
        c.terrain_cache
            .get_or_insert_with(|| path.with_file_name("terrain-cache"));
        ensure!(
            c.port >= 1024 && c.secret.len() >= 32 && !c.world.is_empty() && c.world.len() <= 128,
            "Invalid server settings"
        );
        ensure!(
            c.role == Role::Control || (!c.id.is_empty() && c.id.len() <= 128),
            "Missing host ID"
        );
        ensure!(
            local(&c.bind) || c.tls_certificate.is_some(),
            "TLS required for a remote listener"
        );
        ensure!(
            c.tls_certificate.is_some() == c.tls_key.is_some(),
            "Missing certificate or key"
        );
        for limit in [c.workers, c.database_workers, c.generation_workers]
            .into_iter()
            .flatten()
        {
            ensure!((1..=64).contains(&limit), "Invalid worker count");
        }
        Ok(c)
    }
    pub fn tls(&self) -> Result<(Option<TlsAcceptor>, Option<TlsConnector>)> {
        let accept = if let Some(file) = &self.tls_certificate {
            let certs = CertificateDer::pem_file_iter(file)?.collect::<Result<Vec<_>, _>>()?;
            let key = PrivateKeyDer::from_pem_file(self.tls_key.as_ref().context("TLS key")?)?;
            let server = rustls::ServerConfig::builder_with_provider(provider())
                .with_safe_default_protocol_versions()?
                .with_no_client_auth()
                .with_single_cert(certs, key)?;
            Some(TlsAcceptor::from(Arc::new(server)))
        } else {
            None
        };
        let connect = self
            .tls_ca
            .as_deref()
            .map(trust)
            .transpose()?
            .map(|t| TlsConnector::from(Arc::new(t)));
        Ok((accept, connect))
    }
    pub fn endpoint(&self) -> Value {
        json!({"address":self.advertise,"port":self.port,"tls":self.tls_certificate.is_some(),
               "tls_name":self.tls_name.as_ref().unwrap_or(&self.advertise)})
    }
}
pub fn manifest(seed: i64) -> Value {
    json!({"seed":seed,"protocol":crate::protocol::VERSION,"architecture":crate::protocol::ARCHITECTURE,
        "generator":ew_terrain::VERSION,"profile":ew_terrain::profile(),"content":ew_terrain::content::FINGERPRINT})
}
