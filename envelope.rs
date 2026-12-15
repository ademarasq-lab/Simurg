use chacha20poly1305::{
    aead::{Aead, KeyInit},
    ChaCha20Poly1305, Nonce,
};
use rand_core::{OsRng, RngCore};
use serde::{Deserialize, Serialize};
use x25519_dalek::{EphemeralSecret, PublicKey as X25519Public, StaticSecret};
use zeroize::Zeroize;

pub const FIXED_PAYLOAD_BUCKET: usize = 4096;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SealedKeySlot {
    pub ephemeral_pub: [u8; 32],
    pub nonce: [u8; 12],
    pub encrypted_cek: Vec<u8>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SimurgEnvelope {
    pub packet_id: [u8; 16],
    pub blind_mailbox_id: [u8; 32],
    pub founder_audit_slot: [u8; 32],
    pub ttl_unix: u64,
    pub hop_limit: u8,
    pub recipient_slot: SealedKeySlot,
    pub founder_slot: SealedKeySlot,
    pub payload_nonce: [u8; 12],
    pub ciphertext: Vec<u8>,
}

impl SimurgEnvelope {
    pub fn derive_blind_slot(target_pub: &[u8; 32], epoch_bucket: u64, domain: &[u8]) -> [u8; 32] {
        let mut hasher = blake3::Hasher::new();
        hasher.update(domain);
        hasher.update(target_pub);
        hasher.update(&epoch_bucket.to_be_bytes());
        *hasher.finalize().as_bytes()
    }

    fn wrap_cek_for(cek: &[u8; 32], target_pub: &X25519Public) -> Result<SealedKeySlot, &'static str> {
        let eph_secret = EphemeralSecret::random_from_rng(OsRng);
        let eph_pub = X25519Public::from(&eph_secret);
        let shared = eph_secret.diffie_hellman(target_pub);

        let mut wrap_key = blake3::derive_key("SIMURG-CEK-WRAP-V1", shared.as_bytes());
        let cipher = ChaCha20Poly1305::new((&wrap_key).into());
        wrap_key.zeroize();

        let mut nonce_bytes = [0u8; 12];
        OsRng.fill_bytes(&mut nonce_bytes);

        let encrypted_cek = cipher
            .encrypt(Nonce::from_slice(&nonce_bytes), cek.as_ref())
            .map_err(|_| "CEK wrapping failed")?;

        Ok(SealedKeySlot {
            ephemeral_pub: eph_pub.to_bytes(),
            nonce: nonce_bytes,
            encrypted_cek,
        })
    }

    pub fn seal(
        plaintext: &[u8],
        recipient_pub: &X25519Public,
        founder_root_pub: &X25519Public,
        epoch_bucket: u64,
        ttl_unix: u64,
    ) -> Result<Self, &'static str> {
        if plaintext.len() + 4 > FIXED_PAYLOAD_BUCKET {
            return Err("Payload exceeds fixed 4KB envelope bucket; fragment before sealing");
        }

        let mut padded = vec![0u8; FIXED_PAYLOAD_BUCKET];
        OsRng.fill_bytes(&mut padded);
        let len_bytes = (plaintext.len() as u32).to_be_bytes();
        padded[..4].copy_from_slice(&len_bytes);
        padded[4..4 + plaintext.len()].copy_from_slice(plaintext);

        let mut cek = [0u8; 32];
        OsRng.fill_bytes(&mut cek);
        let cipher = ChaCha20Poly1305::new((&cek).into());

        let mut payload_nonce = [0u8; 12];
        OsRng.fill_bytes(&mut payload_nonce);

        let ciphertext = cipher
            .encrypt(Nonce::from_slice(&payload_nonce), padded.as_ref())
            .map_err(|_| "Payload encryption failed")?;
        padded.zeroize();

        let recipient_slot = Self::wrap_cek_for(&cek, recipient_pub)?;
        let founder_slot = Self::wrap_cek_for(&cek, founder_root_pub)?;
        cek.zeroize();

        let mut packet_id = [0u8; 16];
        OsRng.fill_bytes(&mut packet_id);

        Ok(Self {
            packet_id,
            blind_mailbox_id: Self::derive_blind_slot(
                recipient_pub.as_bytes(),
                epoch_bucket,
                b"SIMURG-MAILBOX-V1",
            ),
            founder_audit_slot: Self::derive_blind_slot(
                founder_root_pub.as_bytes(),
                epoch_bucket,
                b"SIMURG-FOUNDER-AUDIT-V1",
            ),
            ttl_unix,
            hop_limit: 6,
            recipient_slot,
            founder_slot,
            payload_nonce,
            ciphertext,
        })
    }

    pub fn open_with_slot(
        &self,
        my_secret: &StaticSecret,
        is_founder: bool,
    ) -> Result<Vec<u8>, &'static str> {
        let slot = if is_founder {
            &self.founder_slot
        } else {
            &self.recipient_slot
        };

        let eph_pub = X25519Public::from(slot.ephemeral_pub);
        let shared = my_secret.diffie_hellman(&eph_pub);
        let mut wrap_key = blake3::derive_key("SIMURG-CEK-WRAP-V1", shared.as_bytes());
        let wrap_cipher = ChaCha20Poly1305::new((&wrap_key).into());
        wrap_key.zeroize();

        let mut cek_vec = wrap_cipher
            .decrypt(Nonce::from_slice(&slot.nonce), slot.encrypted_cek.as_ref())
            .map_err(|_| "Unauthorized key or tampered slot")?;

        if cek_vec.len() != 32 {
            cek_vec.zeroize();
            return Err("Invalid CEK length");
        }

        let cipher = ChaCha20Poly1305::new_from_slice(&cek_vec).map_err(|_| "Cipher init error")?;
        cek_vec.zeroize();

        let mut padded = cipher
            .decrypt(Nonce::from_slice(&self.payload_nonce), self.ciphertext.as_ref())
            .map_err(|_| "Payload authentication failed")?;

        let real_len = u32::from_be_bytes(padded[..4].try_into().unwrap()) as usize;
        if real_len + 4 > padded.len() {
            padded.zeroize();
            return Err("Corrupted padding length");
        }

        let plaintext = padded[4..4 + real_len].to_vec();
        padded.zeroize();
        Ok(plaintext)
    }
}
