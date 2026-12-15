use axum::{
    body::Bytes,
    extract::{Path, State},
    http::{header, StatusCode},
    response::IntoResponse,
    routing::get,
    Router,
};
use std::{
    collections::{HashMap, VecDeque},
    net::SocketAddr,
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::sync::RwLock;
use zeroize::Zeroize;

const MIN_ENVELOPE_BYTES: usize = 4096;
const MAX_ENVELOPE_BYTES: usize = 5120;
const MAX_ITEMS_PER_SLOT: usize = 64;
const MAX_GLOBAL_ITEMS: usize = 20_000;
const DEFAULT_RETENTION: Duration = Duration::from_secs(48 * 3600);

struct StoredBlob {
    raw_bytes: Vec<u8>,
    expires_at: Instant,
}

impl Drop for StoredBlob {
    fn drop(&mut self) {
        self.raw_bytes.zeroize();
    }
}

struct MemoryVault {
    slots: HashMap<[u8; 32], VecDeque<StoredBlob>>,
    total_items: usize,
}

impl MemoryVault {
    fn new() -> Self {
        Self {
            slots: HashMap::new(),
            total_items: 0,
        }
    }

    fn insert(&mut self, slot: [u8; 32], raw_bytes: Vec<u8>, now: Instant) {
        if self.total_items >= MAX_GLOBAL_ITEMS {
            self.purge_expired(now);
            if self.total_items >= MAX_GLOBAL_ITEMS {
                self.evict_one_oldest();
            }
        }
        let entry = self.slots.entry(slot).or_default();
        if entry.len() >= MAX_ITEMS_PER_SLOT && entry.pop_front().is_some() {
            self.total_items = self.total_items.saturating_sub(1);
        }
        entry.push_back(StoredBlob {
            raw_bytes,
            expires_at: now + DEFAULT_RETENTION,
        });
        self.total_items += 1;
    }

    fn purge_expired(&mut self, now: Instant) {
        let mut removed = 0usize;
        self.slots.retain(|_, queue| {
            let before = queue.len();
            queue.retain(|item| item.expires_at > now);
            removed += before - queue.len();
            !queue.is_empty()
        });
        self.total_items = self.total_items.saturating_sub(removed);
    }

    fn evict_one_oldest(&mut self) {
        let oldest_key = self
            .slots
            .iter()
            .filter_map(|(k, q)| q.front().map(|f| (*k, f.expires_at)))
            .min_by_key(|(_, exp)| *exp)
            .map(|(k, _)| k);

        if let Some(key) = oldest_key {
            if let Some(q) = self.slots.get_mut(&key) {
                if q.pop_front().is_some() {
                    self.total_items = self.total_items.saturating_sub(1);
                }
                if q.is_empty() {
                    self.slots.remove(&key);
                }
            }
        }
    }
}

type SharedVault = Arc<RwLock<MemoryVault>>;

fn parse_slot_hex(hex: &str) -> Option<[u8; 32]> {
    if hex.len() != 64 {
        return None;
    }
    let bytes = hex.as_bytes();
    let mut out = [0u8; 32];
    for i in 0..32 {
        let hi = match bytes[2 * i] {
            b'0'..=b'9' => bytes[2 * i] - b'0',
            b'a'..=b'f' => bytes[2 * i] - b'a' + 10,
            _ => return None,
        };
        let lo = match bytes[2 * i + 1] {
            b'0'..=b'9' => bytes[2 * i + 1] - b'0',
            b'a'..=b'f' => bytes[2 * i + 1] - b'a' + 10,
            _ => return None,
        };
        out[i] = (hi << 4) | lo;
    }
    Some(out)
}

async fn handle_push(
    State(vault): State<SharedVault>,
    Path(slot_hex): Path<String>,
    body: Bytes,
) -> StatusCode {
    let Some(slot) = parse_slot_hex(&slot_hex) else {
        return StatusCode::BAD_REQUEST;
    };
    if body.len() < MIN_ENVELOPE_BYTES || body.len() > MAX_ENVELOPE_BYTES {
        return StatusCode::PAYLOAD_TOO_LARGE;
    }
    let mut guard = vault.write().await;
    guard.insert(slot, body.to_vec(), Instant::now());
    StatusCode::NO_CONTENT
}

async fn handle_pull(
    State(vault): State<SharedVault>,
    Path(slot_hex): Path<String>,
) -> impl IntoResponse {
    let Some(slot) = parse_slot_hex(&slot_hex) else {
        return (StatusCode::BAD_REQUEST, Vec::new()).into_response();
    };
    let now = Instant::now();
    let guard = vault.read().await;
    let Some(queue) = guard.slots.get(&slot) else {
        return StatusCode::NO_CONTENT.into_response();
    };
    let active: Vec<&[u8]> = queue
        .iter()
        .filter(|b| b.expires_at > now)
        .map(|b| b.raw_bytes.as_slice())
        .collect();
    if active.is_empty() {
        return StatusCode::NO_CONTENT.into_response();
    }
    let total_payload: usize = active.iter().map(|s| s.len()).sum();
    let mut framed = Vec::with_capacity(8 + total_payload);
    framed.extend_from_slice(&(active.len() as u64).to_le_bytes());
    for chunk in active {
        framed.extend_from_slice(chunk);
    }
    (
        StatusCode::OK,
        [(header::CONTENT_TYPE, "application/octet-stream")],
        framed,
    )
        .into_response()
}

#[tokio::main]
async fn main() {
    let vault: SharedVault = Arc::new(RwLock::new(MemoryVault::new()));
    let reaper_vault = Arc::clone(&vault);
    tokio::spawn(async move {
        let mut ticker = tokio::time::interval(Duration::from_secs(60));
        loop {
            ticker.tick().await;
            reaper_vault.write().await.purge_expired(Instant::now());
        }
    });

    let app = Router::new()
        .route("/v1/slot/:slot_hex", get(handle_pull).post(handle_push))
        .with_state(vault);

    let addr = SocketAddr::from(([127, 0, 0, 1], 8080));
    let listener = tokio::net::TcpListener::bind(addr).await.expect("bind loopback");
    let _ = axum::serve(listener, app)
        .with_graceful_shutdown(async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await;
}
