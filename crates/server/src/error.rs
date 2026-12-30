use serde_json::{Value, json};
use tokio_postgres::error::SqlState;

pub type Result<T> = std::result::Result<T, Failure>;
#[derive(Debug, thiserror::Error)]
#[error("{code}: {message}")]
pub struct Failure {
    pub code: &'static str,
    pub message: &'static str,
}
impl Failure {
    pub const fn new(code: &'static str, message: &'static str) -> Self {
        Self { code, message }
    }
    pub const fn invalid(message: &'static str) -> Self {
        Self::new("invalid_request", message)
    }
    pub const BUSY: Self = Self::new("busy", "Request budget exhausted");
    pub const OFFLINE: Self = Self::new("unavailable", "Service unavailable");
    pub const FENCED: Self = Self::new("fenced", "Domain ownership changed");
    pub const CONFLICT: Self = Self::new("conflict", "State changed, retry");
    pub const FORBIDDEN: Self = Self::new("forbidden", "Operation not permitted");
    pub const MISMATCH: Self = Self::new(
        "build_mismatch",
        "World configuration differs from this build",
    );
    pub fn remote(v: &Value) -> Self {
        match v["code"].as_str().unwrap_or("") {
            "invalid_request" => Self::invalid("Host rejected request"),
            "not_found" => Self::new("not_found", "Record not found"),
            "forbidden" => Self::FORBIDDEN,
            "conflict" => Self::CONFLICT,
            "busy" => Self::BUSY,
            "timeout" => Self::new("timeout", "Host timed out"),
            "internal" => Self::new("internal", "Host failed"),
            "build_mismatch" => Self::MISMATCH,
            _ => Self::OFFLINE,
        }
    }
    pub fn response(&self) -> Value {
        json!({"ok":false,"code":self.code,"error":self.message,
             "retryable":crate::protocol::RETRYABLE.contains(&self.code)})
    }
}
impl From<tokio_postgres::Error> for Failure {
    fn from(error: tokio_postgres::Error) -> Self {
        match error.code() {
            Some(&SqlState::UNIQUE_VIOLATION) => Self::invalid("Duplicate identity"),
            Some(&SqlState::T_R_DEADLOCK_DETECTED | &SqlState::T_R_SERIALIZATION_FAILURE) => {
                Self::CONFLICT
            }
            Some(&SqlState::LOCK_NOT_AVAILABLE | &SqlState::QUERY_CANCELED) => Self::BUSY,
            _ => {
                eprintln!("Database request failed: {error}");
                Self::OFFLINE
            }
        }
    }
}
impl From<std::io::Error> for Failure {
    fn from(_: std::io::Error) -> Self {
        Self::OFFLINE
    }
}
pub fn field<'a>(v: &'a Value, k: &str) -> Result<&'a str> {
    v[k].as_str()
        .filter(|s| !s.is_empty() && s.len() <= 128 && !s.contains('\0'))
        .ok_or(Failure::invalid("Missing or invalid identity"))
}
pub fn pair(v: &Value) -> Result<[i32; 2]> {
    serde_json::from_value(v.clone()).map_err(|_| Failure::invalid("Expected two coordinates"))
}
pub fn cell(v: &Value) -> Result<[i32; 2]> {
    let [x, y] = pair(v)?;
    use ew_terrain::region::{CIRCUMFERENCE, HALF_HEIGHT};
    if !(-CIRCUMFERENCE / 2..CIRCUMFERENCE / 2).contains(&x)
        || !(-HALF_HEIGHT..HALF_HEIGHT).contains(&y)
    {
        return Err(Failure::invalid("Invalid cell"));
    }
    Ok([x, y])
}
