use argon2::{Algorithm, Argon2, Params, Version};
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use rand_core::{OsRng, RngCore};
use serde::{Deserialize, Serialize};
use subtle::ConstantTimeEq;
use x25519_dalek::{PublicKey as X25519Public, StaticSecret as X25519Secret};
use zeroize::{Zeroize, ZeroizeOnDrop};

#[derive(ZeroizeOnDrop)]
pub struct SimurgIdentity {
    signing_key: SigningKey,
    dh_secret: X25519Secret,
    #[zeroize(skip)]
    pub membership_cert: Option<FounderCertificate>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FounderCertificate {
    pub member_ed25519_pub: [u8; 32],
    pub member_x25519_pub: [u8; 32],
    pub role: NodeRole,
    pub issued_at_unix: u64,
    pub expires_at_unix: u64,
    pub founder_signature: Vec<u8>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum NodeRole {
    FounderRoot,
    AuthorizedMember,
    RelayOnly,
}

impl FounderCertificate {
    fn canonical_payload(&self) -> Vec<u8> {
        let mut buf = Vec::with_capacity(84);
        buf.extend_from_slice(b"SIMURG-CERT-V1");
        buf.extend_from_slice(&self.member_ed25519_pub);
        buf.extend_from_slice(&self.member_x25519_pub);
        buf.push(match self.role {
            NodeRole::FounderRoot => 0x01,
            NodeRole::AuthorizedMember => 0x02,
            NodeRole::RelayOnly => 0x03,
        });
        buf.extend_from_slice(&self.issued_at_unix.to_be_bytes());
        buf.extend_from_slice(&self.expires_at_unix.to_be_bytes());
        buf
    }

    pub fn verify(&self, founder_root_pub: &VerifyingKey, now_unix: u64) -> bool {
        if now_unix > self.expires_at_unix || self.founder_signature.len() != 64 {
            return false;
        }
        let Ok(sig_bytes): Result<[u8; 64], _> = self.founder_signature.as_slice().try_into() else {
            return false;
        };
        let signature = Signature::from_bytes(&sig_bytes);
        founder_root_pub
            .verify(&self.canonical_payload(), &signature)
            .is_ok()
    }
}

impl SimurgIdentity {
    pub fn generate_new() -> Self {
        let signing_key = SigningKey::generate(&mut OsRng);
        let dh_secret = X25519Secret::random_from_rng(OsRng);
        Self {
            signing_key,
            dh_secret,
            membership_cert: None,
        }
    }

    pub fn verifying_key(&self) -> VerifyingKey {
        self.signing_key.verifying_key()
    }

    pub fn dh_public_key(&self) -> X25519Public {
        X25519Public::from(&self.dh_secret)
    }

    pub fn dh_secret(&self) -> &X25519Secret {
        &self.dh_secret
    }

    pub fn issue_member_certificate(
        &self,
        member_ed25519_pub: [u8; 32],
        member_x25519_pub: [u8; 32],
        role: NodeRole,
        issued_at_unix: u64,
        expires_at_unix: u64,
    ) -> FounderCertificate {
        let mut cert = FounderCertificate {
            member_ed25519_pub,
            member_x25519_pub,
            role,
            issued_at_unix,
            expires_at_unix,
            founder_signature: Vec::new(),
        };
        let sig = self.signing_key.sign(&cert.canonical_payload());
        cert.founder_signature = sig.to_bytes().to_vec();
        cert
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum VaultUnlockOutcome {
    Unlocked([u8; 32]),
    DuressTriggeredWipeAndDecoy,
    Denied,
}

pub struct VaultGateConfig {
    pub salt: [u8; 32],
    pub normal_verifier: [u8; 32],
    pub duress_verifier: [u8; 32],
}

impl VaultGateConfig {
    pub fn from_pins(normal_pin: &[u8], duress_pin: &[u8]) -> Result<Self, &'static str> {
        let mut salt = [0u8; 32];
        OsRng.fill_bytes(&mut salt);
        let normal_verifier = Self::derive_32(normal_pin, &salt)?;
        let duress_verifier = Self::derive_32(duress_pin, &salt)?;
        Ok(Self {
            salt,
            normal_verifier,
            duress_verifier,
        })
    }

    fn derive_32(pin: &[u8], salt: &[u8; 32]) -> Result<[u8; 32], &'static str> {
        let params = Params::new(65_536, 3, 1, Some(32)).map_err(|_| "Argon2 params error")?;
        let argon2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
        let mut out = [0u8; 32];
        argon2
            .hash_password_into(pin, salt, &mut out)
            .map_err(|_| "Key derivation failed")?;
        Ok(out)
    }

    pub fn evaluate_pin(&self, pin_input: &mut Vec<u8>) -> Result<VaultUnlockOutcome, &'static str> {
        let mut derived = Self::derive_32(pin_input, &self.salt)?;
        pin_input.zeroize();

        let is_normal = bool::from(derived.ct_eq(&self.normal_verifier));
        let is_duress = bool::from(derived.ct_eq(&self.duress_verifier));

        if is_duress {
            derived.zeroize();
            return Ok(VaultUnlockOutcome::DuressTriggeredWipeAndDecoy);
        }
        if is_normal {
            return Ok(VaultUnlockOutcome::Unlocked(derived));
        }

        derived.zeroize();
        Ok(VaultUnlockOutcome::Denied)
    }
}
