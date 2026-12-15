use crate::crypto::envelope::SimurgEnvelope;
use crate::mesh::transport::{LinkType, PeerHandle, TransportAdapter};
use std::collections::HashMap;
use std::sync::Mutex;
use subtle::ConstantTimeEq;

pub const LORA_GATT_SERVICE_UUID: &str = "514D0001-7369-6D75-7267-4C6F52613031";
pub const LORA_GATT_TX_CHAR_UUID: &str = "514D0002-7369-6D75-7267-4C6F52613031";
pub const LORA_GATT_RX_CHAR_UUID: &str = "514D0003-7369-6D75-7267-4C6F52613031";
pub const LORA_GATT_CFG_CHAR_UUID: &str = "514D0004-7369-6D75-7267-4C6F52613031";

pub const LORA_MAGIC_V1: u8 = 0x53;
pub const FRAME_TYPE_DATA: u8 = 0x01;
pub const FRAME_TYPE_ACK_BITMAP: u8 = 0x02;

pub const LORA_HEADER_LEN: usize = 29;
pub const LORA_MAX_CHUNK_PAYLOAD: usize = 192;
pub const LORA_MAX_AIR_FRAME: usize = LORA_HEADER_LEN + LORA_MAX_CHUNK_PAYLOAD;
const FULL_DIGEST_LEN: usize = 32;

const MAX_CONCURRENT_REASSEMBLIES: usize = 32;
const REASSEMBLY_TIMEOUT_SECS: u64 = 180;

#[derive(Debug, Clone, Copy)]
pub struct Sx1262RadioProfile {
    pub frequency_hz: u32,
    pub spreading_factor: u8,
    pub bandwidth_hz: u32,
    pub coding_rate_denom: u8,
    pub tx_power_dbm: i8,
}

impl Default for Sx1262RadioProfile {
    fn default() -> Self {
        Self {
            frequency_hz: 868_100_000,
            spreading_factor: 9,
            bandwidth_hz: 125_000,
            coding_rate_denom: 5,
            tx_power_dbm: 14,
        }
    }
}

impl Sx1262RadioProfile {
    pub fn estimate_time_on_air_ms(&self, frame_bytes: usize) -> u64 {
        let sf = self.spreading_factor.clamp(7, 12) as f64;
        let bw = self.bandwidth_hz as f64;
        let t_sym = (2.0_f64.powf(sf) / bw) * 1000.0;
        let t_preamble = (8.0 + 4.25) * t_sym;

        let de = if sf >= 11.0 && self.bandwidth_hz <= 125_000 { 1.0 } else { 0.0 };
        let cr = (self.coding_rate_denom.clamp(5, 8) - 4) as f64;
        let pl = frame_bytes as f64;

        let num = 8.0 * pl - 4.0 * sf + 28.0 + 16.0;
        let den = 4.0 * (sf - 2.0 * de);
        let payload_syms = 8.0 + (num / den).ceil().max(0.0) * (cr + 4.0);
        (t_preamble + payload_syms * t_sym).ceil() as u64
    }

    pub fn encode_config_command(&self) -> [u8; 11] {
        let mut out = [0u8; 11];
        out[0] = LORA_MAGIC_V1;
        out[1..5].copy_from_slice(&self.frequency_hz.to_be_bytes());
        out[5] = self.spreading_factor;
        out[6..10].copy_from_slice(&self.bandwidth_hz.to_be_bytes());
        out[10] = self.tx_power_dbm as u8;
        out
    }
}

#[derive(Debug)]
pub struct DutyCycleTracker {
    window_start_ms: u64,
    used_airtime_ms: u64,
    max_airtime_per_hour_ms: u64,
}

impl DutyCycleTracker {
    pub fn eu868_one_percent(now_ms: u64) -> Self {
        Self {
            window_start_ms: now_ms,
            used_airtime_ms: 0,
            max_airtime_per_hour_ms: 36_000,
        }
    }

    pub fn try_consume(&mut self, airtime_ms: u64, now_ms: u64) -> Result<(), u64> {
        if now_ms.saturating_sub(self.window_start_ms) >= 3_600_000 {
            self.window_start_ms = now_ms;
            self.used_airtime_ms = 0;
        }
        if self.used_airtime_ms + airtime_ms > self.max_airtime_per_hour_ms {
            let wait_ms = 3_600_000u64.saturating_sub(now_ms.saturating_sub(self.window_start_ms));
            return Err(wait_ms.max(1_000));
        }
        self.used_airtime_ms += airtime_ms;
        Ok(())
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LoRaAirFrame {
    pub frame_type: u8,
    pub packet_id: [u8; 16],
    pub chunk_index: u8,
    pub total_chunks: u8,
    pub payload: Vec<u8>,
}

impl LoRaAirFrame {
    fn compute_frame_tag(header_prefix: &[u8; 21], payload: &[u8]) -> [u8; 8] {
        let mut hasher = blake3::Hasher::new();
        hasher.update(b"SIMURG-LORA-FRAME-V1");
        hasher.update(header_prefix);
        hasher.update(payload);
        let full = hasher.finalize();
        let mut tag = [0u8; 8];
        tag.copy_from_slice(&full.as_bytes()[..8]);
        tag
    }

    pub fn encode(&self) -> Result<Vec<u8>, &'static str> {
        if self.payload.len() > LORA_MAX_CHUNK_PAYLOAD {
            return Err("Chunk payload exceeds 192-byte LoRa limit");
        }
        let mut prefix = [0u8; 21];
        prefix[0] = LORA_MAGIC_V1;
        prefix[1] = self.frame_type;
        prefix[2..18].copy_from_slice(&self.packet_id);
        prefix[18] = self.chunk_index;
        prefix[19] = self.total_chunks;
        prefix[20] = self.payload.len() as u8;

        let tag = Self::compute_frame_tag(&prefix, &self.payload);

        let mut out = Vec::with_capacity(LORA_HEADER_LEN + self.payload.len());
        out.extend_from_slice(&prefix);
        out.extend_from_slice(&tag);
        out.extend_from_slice(&self.payload);
        Ok(out)
    }

    pub fn decode_and_verify(raw: &[u8]) -> Result<Self, &'static str> {
        if raw.len() < LORA_HEADER_LEN || raw.len() > LORA_MAX_AIR_FRAME {
            return Err("Invalid LoRa air frame size");
        }
        if raw[0] != LORA_MAGIC_V1 {
            return Err("Unknown LoRa magic/version");
        }
        let frame_type = raw[1];
        if frame_type != FRAME_TYPE_DATA && frame_type != FRAME_TYPE_ACK_BITMAP {
            return Err("Unsupported LoRa frame type");
        }

        let payload_len = raw[20] as usize;
        if payload_len > LORA_MAX_CHUNK_PAYLOAD || raw.len() != LORA_HEADER_LEN + payload_len {
            return Err("Payload length mismatch");
        }

        let prefix: [u8; 21] = raw[0..21].try_into().unwrap();
        let received_tag = &raw[21..29];
        let payload = &raw[29..];
        let expected_tag = Self::compute_frame_tag(&prefix, payload);

        if !bool::from(received_tag.ct_eq(&expected_tag)) {
            return Err("LoRa frame BLAKE3 integrity check failed (RF corruption)");
        }

        let mut packet_id = [0u8; 16];
        packet_id.copy_from_slice(&raw[2..18]);

        Ok(Self {
            frame_type,
            packet_id,
            chunk_index: raw[18],
            total_chunks: raw[19],
            payload: payload.to_vec(),
        })
    }
}

pub struct BleGattStreamFramer {
    rx_buffer: Vec<u8>,
}

impl BleGattStreamFramer {
    const SYNC_BYTE: u8 = 0xA5;

    pub fn new() -> Self {
        Self {
            rx_buffer: Vec::with_capacity(LORA_MAX_AIR_FRAME + 4),
        }
    }

    pub fn split_for_gatt_writes(air_frame: &[u8], att_mtu: usize) -> Vec<Vec<u8>> {
        let write_chunk = att_mtu.saturating_sub(3).max(20);
        let mut packet = Vec::with_capacity(3 + air_frame.len());
        packet.push(Self::SYNC_BYTE);
        packet.extend_from_slice(&(air_frame.len() as u16).to_be_bytes());
        packet.extend_from_slice(air_frame);

        packet.chunks(write_chunk).map(|c| c.to_vec()).collect()
    }

    pub fn feed_notify_bytes(&mut self, incoming: &[u8]) -> Vec<Vec<u8>> {
        self.rx_buffer.extend_from_slice(incoming);
        let mut completed = Vec::new();

        loop {
            if let Some(pos) = self.rx_buffer.iter().position(|&b| b == Self::SYNC_BYTE) {
                if pos > 0 {
                    self.rx_buffer.drain(..pos);
                }
            } else {
                self.rx_buffer.clear();
                break;
            }

            if self.rx_buffer.len() < 3 {
                break;
            }
            let expected_len = u16::from_be_bytes([self.rx_buffer[1], self.rx_buffer[2]]) as usize;
            if expected_len < LORA_HEADER_LEN || expected_len > LORA_MAX_AIR_FRAME {
                self.rx_buffer.drain(..1);
                continue;
            }

            if self.rx_buffer.len() < 3 + expected_len {
                break;
            }

            let frame = self.rx_buffer[3..3 + expected_len].to_vec();
            self.rx_buffer.drain(..3 + expected_len);
            completed.push(frame);
        }
        completed
    }
}

pub struct LoRaEnvelopeCodec;

impl LoRaEnvelopeCodec {
    pub fn fragment_envelope(envelope: &SimurgEnvelope) -> Result<Vec<LoRaAirFrame>, &'static str> {
        let serialized = bincode::serialize(envelope).map_err(|_| "Envelope serialize error")?;
        let full_digest = Self::compute_full_digest(&envelope.packet_id, &serialized);

        let mut combined = Vec::with_capacity(FULL_DIGEST_LEN + serialized.len());
        combined.extend_from_slice(&full_digest);
        combined.extend_from_slice(&serialized);

        let chunks: Vec<&[u8]> = combined.chunks(LORA_MAX_CHUNK_PAYLOAD).collect();
        if chunks.is_empty() || chunks.len() > u8::MAX as usize {
            return Err("Envelope exceeds 255-chunk LoRa framing bound");
        }

        let total = chunks.len() as u8;
        Ok(chunks
            .into_iter()
            .enumerate()
            .map(|(i, c)| LoRaAirFrame {
                frame_type: FRAME_TYPE_DATA,
                packet_id: envelope.packet_id,
                chunk_index: i as u8,
                total_chunks: total,
                payload: c.to_vec(),
            })
            .collect())
    }

    pub fn missing_indices_from_bitmap(total_chunks: u8, bitmap: &[u8; 32]) -> Vec<u8> {
        let mut missing = Vec::new();
        for idx in 0..total_chunks {
            let byte = bitmap[(idx / 8) as usize];
            if (byte & (1 << (idx % 8))) == 0 {
                missing.push(idx);
            }
        }
        missing
    }

    pub(crate) fn compute_full_digest(packet_id: &[u8; 16], serialized: &[u8]) -> [u8; 32] {
        let mut hasher = blake3::Hasher::new();
        hasher.update(b"SIMURG-LORA-FULL-ENVELOPE-V1");
        hasher.update(packet_id);
        hasher.update(serialized);
        *hasher.finalize().as_bytes()
    }
}

struct PartialAssembly {
    total_chunks: u8,
    received_count: u8,
    chunks: Vec<Option<Vec<u8>>>,
    received_bitmap: [u8; 32],
    last_updated_unix: u64,
}

#[derive(Debug)]
pub enum ReassemblyEvent {
    InProgress {
        packet_id: [u8; 16],
        received: u8,
        total: u8,
        ack_bitmap: [u8; 32],
    },
    Completed(SimurgEnvelope),
    AckBitmapReceived {
        packet_id: [u8; 16],
        total_chunks: u8,
        bitmap: [u8; 32],
    },
}

pub struct LoRaReassembler {
    sessions: HashMap<[u8; 16], PartialAssembly>,
}

impl LoRaReassembler {
    pub fn new() -> Self {
        Self {
            sessions: HashMap::new(),
        }
    }

    pub fn ingest_raw_air_frame(
        &mut self,
        raw_frame: &[u8],
        now_unix: u64,
    ) -> Result<ReassemblyEvent, &'static str> {
        self.evict_stale(now_unix);

        let frame = LoRaAirFrame::decode_and_verify(raw_frame)?;

        if frame.frame_type == FRAME_TYPE_ACK_BITMAP {
            if frame.payload.len() != 32 {
                return Err("Invalid ACK bitmap length");
            }
            let mut bitmap = [0u8; 32];
            bitmap.copy_from_slice(&frame.payload);
            return Ok(ReassemblyEvent::AckBitmapReceived {
                packet_id: frame.packet_id,
                total_chunks: frame.total_chunks,
                bitmap,
            });
        }

        if frame.total_chunks == 0 || frame.chunk_index >= frame.total_chunks {
            return Err("Invalid chunk bounds");
        }

        if !self.sessions.contains_key(&frame.packet_id)
            && self.sessions.len() >= MAX_CONCURRENT_REASSEMBLIES
        {
            if let Some(oldest_id) = self
                .sessions
                .iter()
                .min_by_key(|(_, s)| s.last_updated_unix)
                .map(|(k, _)| *k)
            {
                self.sessions.remove(&oldest_id);
            }
        }

        let entry = self
            .sessions
            .entry(frame.packet_id)
            .or_insert_with(|| PartialAssembly {
                total_chunks: frame.total_chunks,
                received_count: 0,
                chunks: vec![None; frame.total_chunks as usize],
                received_bitmap: [0u8; 32],
                last_updated_unix: now_unix,
            });

        if entry.total_chunks != frame.total_chunks {
            return Err("Conflicting total_chunks for active packet_id");
        }

        entry.last_updated_unix = now_unix;
        let idx = frame.chunk_index as usize;
        if entry.chunks[idx].is_none() {
            entry.chunks[idx] = Some(frame.payload);
            entry.received_count += 1;
            entry.received_bitmap[idx / 8] |= 1 << (idx % 8);
        }

        if entry.received_count < entry.total_chunks {
            return Ok(ReassemblyEvent::InProgress {
                packet_id: frame.packet_id,
                received: entry.received_count,
                total: entry.total_chunks,
                ack_bitmap: entry.received_bitmap,
            });
        }

        let finished = self.sessions.remove(&frame.packet_id).unwrap();
        let mut combined = Vec::with_capacity(finished.total_chunks as usize * LORA_MAX_CHUNK_PAYLOAD);
        for part in finished.chunks {
            combined.extend_from_slice(&part.ok_or("Missing chunk during finalize")?);
        }

        if combined.len() <= FULL_DIGEST_LEN {
            return Err("Reassembled payload shorter than BLAKE3 digest");
        }

        let received_digest = &combined[..FULL_DIGEST_LEN];
        let serialized_env = &combined[FULL_DIGEST_LEN..];
        let expected_digest =
            LoRaEnvelopeCodec::compute_full_digest(&frame.packet_id, serialized_env);

        if !bool::from(received_digest.ct_eq(&expected_digest)) {
            return Err("Full envelope BLAKE3 verification failed");
        }

        let envelope: SimurgEnvelope =
            bincode::deserialize(serialized_env).map_err(|_| "Corrupted SimurgEnvelope bytes")?;
        if envelope.packet_id != frame.packet_id {
            return Err("Header/body packet_id mismatch");
        }

        Ok(ReassemblyEvent::Completed(envelope))
    }

    pub fn build_ack_frame(&self, packet_id: &[u8; 16]) -> Option<LoRaAirFrame> {
        let sess = self.sessions.get(packet_id)?;
        Some(LoRaAirFrame {
            frame_type: FRAME_TYPE_ACK_BITMAP,
            packet_id: *packet_id,
            chunk_index: 0,
            total_chunks: sess.total_chunks,
            payload: sess.received_bitmap.to_vec(),
        })
    }

    fn evict_stale(&mut self, now_unix: u64) {
        self.sessions
            .retain(|_, s| now_unix.saturating_sub(s.last_updated_unix) <= REASSEMBLY_TIMEOUT_SECS);
    }
}

pub trait BleGattBridge: Send + Sync {
    fn negotiated_att_mtu(&self) -> usize;
    fn write_characteristic(&self, char_uuid: &str, payload: &[u8]) -> Result<(), String>;
    fn disconnect(&self);
}

pub struct LoRaSx1262BridgeAdapter<B: BleGattBridge> {
    ble: B,
    profile: Sx1262RadioProfile,
    duty_cycle: Mutex<DutyCycleTracker>,
    gatt_framer: Mutex<BleGattStreamFramer>,
    reassembler: Mutex<LoRaReassembler>,
}

impl<B: BleGattBridge> LoRaSx1262BridgeAdapter<B> {
    pub fn new(ble: B, profile: Sx1262RadioProfile, now_ms: u64) -> Self {
        Self {
            ble,
            profile,
            duty_cycle: Mutex::new(DutyCycleTracker::eu868_one_percent(now_ms)),
            gatt_framer: Mutex::new(BleGattStreamFramer::new()),
            reassembler: Mutex::new(LoRaReassembler::new()),
        }
    }

    pub fn configure_modem(&self) -> Result<(), String> {
        let cmd = self.profile.encode_config_command();
        self.ble.write_characteristic(LORA_GATT_CFG_CHAR_UUID, &cmd)
    }

    pub fn transmit_envelope(
        &self,
        envelope: &SimurgEnvelope,
        now_ms: u64,
    ) -> Result<usize, String> {
        let frames = LoRaEnvelopeCodec::fragment_envelope(envelope).map_err(|e| e.to_string())?;
        let mut sent = 0usize;

        for frame in &frames {
            self.transmit_single_air_frame(frame, now_ms)?;
            sent += 1;
        }
        Ok(sent)
    }

    pub fn retransmit_missing_chunks(
        &self,
        envelope: &SimurgEnvelope,
        ack_bitmap: &[u8; 32],
        now_ms: u64,
    ) -> Result<usize, String> {
        let frames = LoRaEnvelopeCodec::fragment_envelope(envelope).map_err(|e| e.to_string())?;
        let missing = LoRaEnvelopeCodec::missing_indices_from_bitmap(frames.len() as u8, ack_bitmap);

        for idx in &missing {
            if let Some(frame) = frames.get(*idx as usize) {
                self.transmit_single_air_frame(frame, now_ms)?;
            }
        }
        Ok(missing.len())
    }

    fn transmit_single_air_frame(&self, frame: &LoRaAirFrame, now_ms: u64) -> Result<(), String> {
        let encoded = frame.encode().map_err(|e| e.to_string())?;
        let toa_ms = self.profile.estimate_time_on_air_ms(encoded.len());

        {
            let mut dc = self.duty_cycle.lock().map_err(|_| "Duty cycle lock poisoned")?;
            if let Err(wait_ms) = dc.try_consume(toa_ms, now_ms) {
                return Err(format!("868 MHz duty-cycle ceiling reached; retry in {wait_ms} ms"));
            }
        }

        let mtu = self.ble.negotiated_att_mtu();
        for slice in BleGattStreamFramer::split_for_gatt_writes(&encoded, mtu) {
            self.ble.write_characteristic(LORA_GATT_TX_CHAR_UUID, &slice)?;
        }
        Ok(())
    }

    pub fn on_ble_notify(
        &self,
        notify_bytes: &[u8],
        now_unix: u64,
    ) -> Vec<Result<ReassemblyEvent, &'static str>> {
        let air_frames = {
            let mut framer = self.gatt_framer.lock().unwrap();
            framer.feed_notify_bytes(notify_bytes)
        };

        let mut reassembler = self.reassembler.lock().unwrap();
        air_frames
            .into_iter()
            .map(|raw| reassembler.ingest_raw_air_frame(&raw, now_unix))
            .collect()
    }
}

impl<B: BleGattBridge> TransportAdapter for LoRaSx1262BridgeAdapter<B> {
    fn link_type(&self) -> LinkType {
        LinkType::LoRaBridge
    }

    fn max_payload_bytes(&self) -> usize {
        LORA_MAX_CHUNK_PAYLOAD
    }

    fn start_discovery(&self, _ephemeral_token: [u8; 16]) -> Result<(), String> {
        self.configure_modem()
    }

    fn send_frame(&self, _peer: &PeerHandle, encrypted_frame: &[u8]) -> Result<(), String> {
        let mtu = self.ble.negotiated_att_mtu();
        for slice in BleGattStreamFramer::split_for_gatt_writes(encrypted_frame, mtu) {
            self.ble.write_characteristic(LORA_GATT_TX_CHAR_UUID, &slice)?;
        }
        Ok(())
    }

    fn stop(&self) {
        self.ble.disconnect();
    }
}
