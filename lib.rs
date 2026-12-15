pub mod crypto {
    pub mod envelope;
}
pub mod geo {
    pub mod mirage;
}
pub mod mesh {
    pub mod lora_sx1262;
    pub mod router;
    pub mod transport;
}
pub mod net {
    pub mod tor_sync;
}
pub mod storage {
    pub mod cipher_db;
}
pub mod vault;

use crate::crypto::envelope::SimurgEnvelope;
use crate::geo::mirage::{GeoPoint, MirageGeoEngine, MirageTelemetry};
use crate::mesh::router::{MeshTransferItem, PeerSyncDigest, SprayAndWaitRouter};
use crate::net::tor_sync::{BlindDropboxConfig, TorBlindSyncClient};
use crate::storage::cipher_db::{MessageDirection, SimurgCipherDb, StoredMessage};
use crate::vault::{FounderCertificate, NodeRole, SimurgIdentity, VaultGateConfig, VaultUnlockOutcome};

use base64::{engine::general_purpose::STANDARD as B64, Engine};
use ed25519_dalek::VerifyingKey;
use rand_core::{OsRng, RngCore};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use x25519_dalek::PublicKey as X25519Public;
use zeroize::Zeroize;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum VaultAccessOutcomeDto {
    NormalMember,
    FounderSovereign,
    DuressWipedDecoy,
    Denied,
}

#[derive(Debug, Clone)]
pub struct IssuedInviteDto {
    pub member_fingerprint: String,
    pub qr_payload_base64: String,
    pub expires_at_unix: u64,
}

#[derive(Debug, Clone)]
pub struct MirageSnapshotDto {
    pub decoy_lat: f64,
    pub decoy_lon: f64,
    pub reported_accuracy_m: f32,
    pub heading_deg: f32,
    pub speed_mps: f32,
    pub observer_hash_short: String,
}

struct UnlockedSession {
    identity: SimurgIdentity,
    is_founder: bool,
    db: SimurgCipherDb,
    router: SprayAndWaitRouter,
}

pub struct SimurgEngine {
    db_path: PathBuf,
    gate_config: VaultGateConfig,
    founder_ed25519_pub: VerifyingKey,
    founder_x25519_pub: X25519Public,
    mirage: Mutex<MirageGeoEngine>,
    session: Mutex<Option<UnlockedSession>>,
    tor_client: tokio::sync::RwLock<Option<Arc<TorBlindSyncClient>>>,
}

impl SimurgEngine {
    pub fn new(
        db_path: PathBuf,
        gate_config: VaultGateConfig,
        founder_ed25519_pub: VerifyingKey,
        founder_x25519_pub: X25519Public,
    ) -> Self {
        let mut mirage_seed = [0u8; 32];
        OsRng.fill_bytes(&mut mirage_seed);

        Self {
            db_path,
            gate_config,
            founder_ed25519_pub,
            founder_x25519_pub,
            mirage: Mutex::new(MirageGeoEngine::new(mirage_seed, 1_400.0, 5_200.0)),
            session: Mutex::new(None),
            tor_client: tokio::sync::RwLock::new(None),
        }
    }

    pub fn unlock_vault(
        &self,
        pin_utf8: String,
        mut hardware_secret_32: [u8; 32],
        device_identity: SimurgIdentity,
        is_founder_device: bool,
        now_unix: u64,
    ) -> Result<VaultAccessOutcomeDto, String> {
        let mut pin_bytes = pin_utf8.into_bytes();
        let outcome = self
            .gate_config
            .evaluate_pin(&mut pin_bytes)
            .map_err(|e| e.to_string())?;

        match outcome {
            VaultUnlockOutcome::Denied => {
                hardware_secret_32.zeroize();
                Ok(VaultAccessOutcomeDto::Denied)
            }
            VaultUnlockOutcome::DuressTriggeredWipeAndDecoy => {
                hardware_secret_32.zeroize();
                self.execute_duress_wipe()?;
                Ok(VaultAccessOutcomeDto::DuressWipedDecoy)
            }
            VaultUnlockOutcome::Unlocked(mut pin_key_32) => {
                let mut combined_key = combine_vault_keys(&pin_key_32, &hardware_secret_32);
                pin_key_32.zeroize();
                hardware_secret_32.zeroize();

                let db = SimurgCipherDb::open(&self.db_path, &mut combined_key)?;
                let mut router = SprayAndWaitRouter::new();

                for row in db.load_active_mesh_queue(now_unix)? {
                    router.enqueue_originated(row.envelope, row.received_at_unix);
                    if row.synced_to_tor {
                        router.mark_tor_synced(&row.envelope.packet_id);
                    }
                }

                let mut guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
                *guard = Some(UnlockedSession {
                    identity: device_identity,
                    is_founder: is_founder_device,
                    db,
                    router,
                });

                Ok(if is_founder_device {
                    VaultAccessOutcomeDto::FounderSovereign
                } else {
                    VaultAccessOutcomeDto::NormalMember
                })
            }
        }
    }

    fn execute_duress_wipe(&self) -> Result<(), String> {
        let mut guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        if let Some(active) = guard.take() {
            active.db.duress_cryptographic_shred()?;
        } else if self.db_path.exists() {
            shred_locked_file(&self.db_path)?;
        }
        Ok(())
    }

    pub fn lock_vault(&self) -> Result<(), String> {
        let mut guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        *guard = None;
        Ok(())
    }

    pub fn issue_founder_certificate(
        &self,
        member_ed25519_pub: [u8; 32],
        member_x25519_pub: [u8; 32],
        role: NodeRole,
        now_unix: u64,
        validity_secs: u64,
    ) -> Result<IssuedInviteDto, String> {
        let guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        let sess = guard.as_ref().ok_or("Vault is locked")?;
        if !sess.is_founder {
            return Err("Unauthorized: Founder Root CA required".into());
        }

        let expires = now_unix.saturating_add(validity_secs);
        let cert = sess.identity.issue_member_certificate(
            member_ed25519_pub,
            member_x25519_pub,
            role,
            now_unix,
            expires,
        );

        let raw = bincode::serialize(&cert).map_err(|e| e.to_string())?;
        Ok(IssuedInviteDto {
            member_fingerprint: short_fingerprint(&member_ed25519_pub),
            qr_payload_base64: B64.encode(raw),
            expires_at_unix: expires,
        })
    }

    pub fn revoke_node(&self, fingerprint: &str, now_unix: u64) -> Result<(), String> {
        let guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        let sess = guard.as_ref().ok_or("Vault is locked")?;
        if !sess.is_founder {
            return Err("Unauthorized: Founder Root CA required".into());
        }
        sess.db.record_revoked_node(fingerprint, now_unix)
    }

    pub fn verify_peer_certificate(
        &self,
        cert: &FounderCertificate,
        now_unix: u64,
    ) -> Result<bool, String> {
        if !cert.verify(&self.founder_ed25519_pub, now_unix) {
            return Ok(false);
        }
        let guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        if let Some(sess) = guard.as_ref() {
            let fp = short_fingerprint(&cert.member_ed25519_pub);
            if sess.db.is_node_revoked(&fp)? {
                return Ok(false);
            }
        }
        Ok(true)
    }

    pub fn send_message(
        &self,
        recipient_x25519_pub: [u8; 32],
        recipient_fingerprint: &str,
        plaintext: &str,
        now_unix: u64,
        self_destruct_secs: Option<u64>,
    ) -> Result<SimurgEnvelope, String> {
        let mut guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        let sess = guard.as_mut().ok_or("Vault is locked")?;

        let epoch_bucket = now_unix / 86_400;
        let ttl_unix = now_unix + 48 * 3600;

        let envelope = SimurgEnvelope::seal(
            plaintext.as_bytes(),
            &X25519Public::from(recipient_x25519_pub),
            &self.founder_x25519_pub,
            epoch_bucket,
            ttl_unix,
        )
        .map_err(|e| e.to_string())?;

        sess.db.insert_message(&StoredMessage {
            id: hex_16(&envelope.packet_id),
            peer_fingerprint: recipient_fingerprint.to_string(),
            direction: MessageDirection::Outgoing,
            body: plaintext.to_string(),
            created_at_unix: now_unix,
            expires_at_unix: self_destruct_secs.map(|s| now_unix.saturating_add(s)),
        })?;

        sess.db.upsert_mesh_queue(&envelope, 8, false, now_unix)?;
        sess.router.enqueue_originated(envelope.clone(), now_unix);

        Ok(envelope)
    }

    pub fn plan_mesh_sync(
        &self,
        peer_digest: &PeerSyncDigest,
        now_unix: u64,
        max_batch: usize,
    ) -> Result<Vec<MeshTransferItem>, String> {
        let mut guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        let sess = guard.as_mut().ok_or("Vault is locked")?;
        Ok(sess.router.plan_transfers_for_peer(peer_digest, now_unix, max_batch))
    }

    pub fn decrypt_envelope(&self, envelope: &SimurgEnvelope) -> Result<String, String> {
        let guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
        let sess = guard.as_ref().ok_or("Vault is locked")?;

        let bytes = envelope
            .open_with_slot(sess.identity.dh_secret(), sess.is_founder)
            .map_err(|e| e.to_string())?;

        String::from_utf8(bytes).map_err(|_| "Invalid UTF-8 payload".into())
    }

    pub async fn start_tor_uplink(&self, cfg: BlindDropboxConfig) -> Result<(), String> {
        let client = TorBlindSyncClient::bootstrap(cfg).await?;
        let mut guard = self.tor_client.write().await;
        *guard = Some(Arc::new(client));
        Ok(())
    }

    pub async fn run_tor_sync_cycle(&self, now_unix: u64) -> Result<usize, String> {
        let tor = {
            let guard = self.tor_client.read().await;
            guard.clone().ok_or("Tor uplink not bootstrapped")?
        };

        let pending = {
            let guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
            let sess = guard.as_ref().ok_or("Vault is locked")?;
            sess.router.pending_tor_uploads(now_unix, 16)
        };

        let mut uploaded = 0usize;
        for env in pending {
            tor.push_envelope(&env).await?;
            let mut guard = self.session.lock().map_err(|_| "Session lock poisoned")?;
            if let Some(sess) = guard.as_mut() {
                sess.router.mark_tor_synced(&env.packet_id);
                let _ = sess.db.upsert_mesh_queue(&env, 1, true, now_unix);
            }
            uploaded += 1;
        }
        Ok(uploaded)
    }

    pub fn synthesize_mirage_decoy(
        &self,
        queried_lat: f64,
        queried_lon: f64,
        observer_label: &str,
        now_unix: u64,
    ) -> Result<MirageSnapshotDto, String> {
        let engine = self.mirage.lock().map_err(|_| "Mirage lock poisoned")?;
        let t: MirageTelemetry = engine.synthesize_decoy_near_query(
            GeoPoint {
                lat: queried_lat,
                lon: queried_lon,
            },
            observer_label.as_bytes(),
            now_unix,
        );

        let obs_hash = blake3::hash(observer_label.as_bytes());
        Ok(MirageSnapshotDto {
            decoy_lat: t.decoy_point.lat,
            decoy_lon: t.decoy_point.lon,
            reported_accuracy_m: t.reported_accuracy_m,
            heading_deg: t.heading_deg,
            speed_mps: t.speed_mps,
            observer_hash_short: short_fingerprint(obs_hash.as_bytes()),
        })
    }

    pub fn rotate_mirage_secret(&self, min_offset_m: f64, max_offset_m: f64) -> Result<(), String> {
        let mut new_seed = [0u8; 32];
        OsRng.fill_bytes(&mut new_seed);
        let mut guard = self.mirage.lock().map_err(|_| "Mirage lock poisoned")?;
        *guard = MirageGeoEngine::new(new_seed, min_offset_m, max_offset_m);
        Ok(())
    }
}

fn combine_vault_keys(pin_key: &[u8; 32], hw_secret: &[u8; 32]) -> [u8; 32] {
    let mut h = blake3::Hasher::new();
    h.update(b"SIMURG-VAULT-KEY-COMBINE-V1");
    h.update(pin_key);
    h.update(hw_secret);
    *h.finalize().as_bytes()
}

fn short_fingerprint(bytes: &[u8; 32]) -> String {
    format!("{:02X}{:02X}-{:02X}{:02X}", bytes[0], bytes[1], bytes[2], bytes[3])
}

fn hex_16(bytes: &[u8; 16]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn shred_locked_file(path: &std::path::Path) -> Result<(), String> {
    use std::fs::OpenOptions;
    use std::io::{Seek, SeekFrom, Write};

    let len = std::fs::metadata(path).map_err(|e| e.to_string())?.len();
    if len > 0 {
        let mut f = OpenOptions::new().write(true).open(path).map_err(|e| e.to_string())?;
        let mut buf = vec![0u8; 65_536];
        f.seek(SeekFrom::Start(0)).ok();
        let mut rem = len;
        while rem > 0 {
            let n = rem.min(buf.len() as u64) as usize;
            OsRng.fill_bytes(&mut buf[..n]);
            f.write_all(&buf[..n]).map_err(|e| e.to_string())?;
            rem -= n as u64;
        }
        f.sync_all().ok();
    }
    std::fs::remove_file(path).map_err(|e| e.to_string())
}
