use crate::crypto::envelope::SimurgEnvelope;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

pub const BLOOM_BYTES: usize = 1024;
const BLOOM_BITS: usize = BLOOM_BYTES * 8;
const BLOOM_HASH_COUNT: usize = 5;

pub const DEFAULT_SPRAY_COPIES: u8 = 8;
pub const MAX_QUEUE_CAPACITY: usize = 256;
pub const LORA_CHUNK_SIZE: usize = 192;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PacketBloomFilter {
    pub bits: Vec<u8>,
}

impl PacketBloomFilter {
    pub fn empty() -> Self {
        Self {
            bits: vec![0u8; BLOOM_BYTES],
        }
    }

    fn indices(packet_id: &[u8; 16]) -> [usize; BLOOM_HASH_COUNT] {
        let digest = blake3::hash(packet_id);
        let b = digest.as_bytes();
        let h1 = u64::from_be_bytes(b[0..8].try_into().unwrap()) as usize;
        let h2 = u64::from_be_bytes(b[8..16].try_into().unwrap()) as usize | 1;

        let mut out = [0usize; BLOOM_HASH_COUNT];
        for (i, slot) in out.iter_mut().enumerate() {
            *slot = h1.wrapping_add(i.wrapping_mul(h2)) % BLOOM_BITS;
        }
        out
    }

    pub fn insert(&mut self, packet_id: &[u8; 16]) {
        if self.bits.len() != BLOOM_BYTES {
            return;
        }
        for idx in Self::indices(packet_id) {
            self.bits[idx / 8] |= 1 << (idx % 8);
        }
    }

    pub fn might_contain(&self, packet_id: &[u8; 16]) -> bool {
        if self.bits.len() != BLOOM_BYTES {
            return false;
        }
        Self::indices(packet_id)
            .iter()
            .all(|&idx| (self.bits[idx / 8] & (1 << (idx % 8))) != 0)
    }
}

#[derive(Debug, Clone)]
pub struct QueuedEnvelope {
    pub envelope: SimurgEnvelope,
    pub remaining_copies: u8,
    pub received_at_unix: u64,
    pub synced_to_tor: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MeshTransferItem {
    pub envelope: SimurgEnvelope,
    pub granted_copies: u8,
    pub is_direct_delivery: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PeerSyncDigest {
    pub owned_packets_bloom: PacketBloomFilter,
    pub listening_blind_slots: Vec<[u8; 32]>,
    pub has_tor_uplink: bool,
}

pub struct SprayAndWaitRouter {
    queue: HashMap<[u8; 16], QueuedEnvelope>,
    seen_tombstones: HashSet<[u8; 16]>,
}

impl SprayAndWaitRouter {
    pub fn new() -> Self {
        Self {
            queue: HashMap::new(),
            seen_tombstones: HashSet::new(),
        }
    }

    pub fn enqueue_originated(&mut self, envelope: SimurgEnvelope, now_unix: u64) {
        self.evict_expired(now_unix);
        self.enforce_capacity();

        let id = envelope.packet_id;
        self.seen_tombstones.insert(id);
        self.queue.insert(
            id,
            QueuedEnvelope {
                envelope,
                remaining_copies: DEFAULT_SPRAY_COPIES,
                received_at_unix: now_unix,
                synced_to_tor: false,
            },
        );
    }

    pub fn ingest_from_peer(
        &mut self,
        mut item: MeshTransferItem,
        now_unix: u64,
    ) -> Result<bool, &'static str> {
        if item.envelope.ttl_unix <= now_unix {
            return Err("Expired TTL rejected");
        }
        if item.envelope.hop_limit == 0 {
            return Err("Hop limit exhausted");
        }

        let id = item.envelope.packet_id;
        if self.seen_tombstones.contains(&id) || self.queue.contains_key(&id) {
            return Ok(false);
        }

        self.evict_expired(now_unix);
        self.enforce_capacity();

        item.envelope.hop_limit = item.envelope.hop_limit.saturating_sub(1);
        self.seen_tombstones.insert(id);
        self.queue.insert(
            id,
            QueuedEnvelope {
                envelope: item.envelope,
                remaining_copies: item.granted_copies.max(1),
                received_at_unix: now_unix,
                synced_to_tor: false,
            },
        );
        Ok(true)
    }

    pub fn build_digest(
        &self,
        my_listening_slots: Vec<[u8; 32]>,
        has_tor_uplink: bool,
    ) -> PeerSyncDigest {
        let mut bloom = PacketBloomFilter::empty();
        for id in self.queue.keys() {
            bloom.insert(id);
        }
        for id in &self.seen_tombstones {
            bloom.insert(id);
        }
        PeerSyncDigest {
            owned_packets_bloom: bloom,
            listening_blind_slots: my_listening_slots,
            has_tor_uplink,
        }
    }

    pub fn plan_transfers_for_peer(
        &mut self,
        peer_digest: &PeerSyncDigest,
        now_unix: u64,
        max_batch: usize,
    ) -> Vec<MeshTransferItem> {
        self.evict_expired(now_unix);

        let peer_slots: HashSet<[u8; 32]> = peer_digest
            .listening_blind_slots
            .iter()
            .copied()
            .collect();

        let mut planned = Vec::new();
        let mut delivered_ids = Vec::new();

        for (id, entry) in self.queue.iter_mut() {
            if planned.len() >= max_batch {
                break;
            }
            if peer_digest.owned_packets_bloom.might_contain(id) {
                continue;
            }
            if entry.envelope.hop_limit == 0 {
                continue;
            }

            let matches_recipient = peer_slots.contains(&entry.envelope.blind_mailbox_id);
            let matches_founder = peer_slots.contains(&entry.envelope.founder_audit_slot);

            if matches_recipient || matches_founder {
                planned.push(MeshTransferItem {
                    envelope: entry.envelope.clone(),
                    granted_copies: 1,
                    is_direct_delivery: true,
                });
                if matches_recipient && entry.synced_to_tor {
                    delivered_ids.push(*id);
                }
                continue;
            }

            if peer_digest.has_tor_uplink && !entry.synced_to_tor {
                planned.push(MeshTransferItem {
                    envelope: entry.envelope.clone(),
                    granted_copies: 1,
                    is_direct_delivery: false,
                });
                continue;
            }

            if entry.remaining_copies > 1 {
                let to_grant = entry.remaining_copies / 2;
                entry.remaining_copies -= to_grant;
                planned.push(MeshTransferItem {
                    envelope: entry.envelope.clone(),
                    granted_copies: to_grant,
                    is_direct_delivery: false,
                });
            }
        }

        for id in delivered_ids {
            self.queue.remove(&id);
        }

        planned
    }

    pub fn pending_tor_uploads(&self, now_unix: u64, max_items: usize) -> Vec<SimurgEnvelope> {
        self.queue
            .values()
            .filter(|q| !q.synced_to_tor && q.envelope.ttl_unix > now_unix)
            .take(max_items)
            .map(|q| q.envelope.clone())
            .collect()
    }

    pub fn mark_tor_synced(&mut self, packet_id: &[u8; 16]) {
        if let Some(item) = self.queue.get_mut(packet_id) {
            item.synced_to_tor = true;
        }
    }

    fn evict_expired(&mut self, now_unix: u64) {
        self.queue.retain(|_, v| v.envelope.ttl_unix > now_unix);
        if self.seen_tombstones.len() > MAX_QUEUE_CAPACITY * 8 {
            self.seen_tombstones.clear();
            for id in self.queue.keys() {
                self.seen_tombstones.insert(*id);
            }
        }
    }

    fn enforce_capacity(&mut self) {
        while self.queue.len() >= MAX_QUEUE_CAPACITY {
            if let Some(oldest_id) = self
                .queue
                .iter()
                .min_by_key(|(_, v)| v.envelope.ttl_unix)
                .map(|(k, _)| *k)
            {
                self.queue.remove(&oldest_id);
            } else {
                break;
            }
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct LoRaFrame {
    pub packet_id: [u8; 16],
    pub chunk_index: u8,
    pub total_chunks: u8,
    pub payload: Vec<u8>,
}

pub struct LoRaFragmenter;

impl LoRaFragmenter {
    pub fn fragment(envelope: &SimurgEnvelope) -> Result<Vec<LoRaFrame>, &'static str> {
        let raw = bincode::serialize(envelope).map_err(|_| "Serialize error")?;
        let chunks: Vec<&[u8]> = raw.chunks(LORA_CHUNK_SIZE).collect();
        if chunks.len() > u8::MAX as usize {
            return Err("Envelope too large for LoRa framing");
        }
        let total = chunks.len() as u8;
        Ok(chunks
            .into_iter()
            .enumerate()
            .map(|(i, c)| LoRaFrame {
                packet_id: envelope.packet_id,
                chunk_index: i as u8,
                total_chunks: total,
                payload: c.to_vec(),
            })
            .collect())
    }
}
