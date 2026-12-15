use simurg_core::crypto::envelope::{SimurgEnvelope, FIXED_PAYLOAD_BUCKET};
use simurg_core::geo::mirage::{GeoPoint, MirageGeoEngine};
use simurg_core::mesh::router::{LoRaFragmenter, SprayAndWaitRouter};
use simurg_core::vault::{NodeRole, SimurgIdentity, VaultGateConfig};
use simurg_core::{SimurgEngine, VaultAccessOutcomeDto};
use tempfile::tempdir;

const NOW_UNIX: u64 = 1_797_300_000;

fn haversine_meters(a: GeoPoint, b: GeoPoint) -> f64 {
    let r = 6_371_000.0;
    let dlat = (b.lat - a.lat).to_radians();
    let dlon = (b.lon - a.lon).to_radians();
    let lat1 = a.lat.to_radians();
    let lat2 = b.lat.to_radians();

    let h = (dlat / 2.0).sin().powi(2) + lat1.cos() * lat2.cos() * (dlon / 2.0).sin().powi(2);
    2.0 * r * h.sqrt().asin()
}

#[test]
fn test_duress_pin_triggers_cryptographic_shred() {
    let dir = tempdir().expect("tempdir");
    let db_path = dir.path().join("simurg_vault.db");

    let founder = SimurgIdentity::generate_new();
    let gate = VaultGateConfig::from_pins(b"248910", b"991100").expect("gate config");
    let hw_secret = [0xA5u8; 32];

    let engine = SimurgEngine::new(
        db_path.clone(),
        gate,
        founder.verifying_key(),
        founder.dh_public_key(),
    );

    let unlock = engine
        .unlock_vault("248910".into(), hw_secret, founder, true, NOW_UNIX)
        .expect("normal unlock");
    assert_eq!(unlock, VaultAccessOutcomeDto::FounderSovereign);

    let bob = SimurgIdentity::generate_new();
    engine
        .send_message(
            bob.dh_public_key().to_bytes(),
            "BOB-001",
            "Çok gizli operasyon verisi",
            NOW_UNIX,
            Some(300),
        )
        .expect("send message");
    assert!(db_path.exists());

    let wrong = engine
        .unlock_vault("000000".into(), hw_secret, SimurgIdentity::generate_new(), false, NOW_UNIX)
        .expect("denied check");
    assert_eq!(wrong, VaultAccessOutcomeDto::Denied);
    assert!(db_path.exists());

    let duress = engine
        .unlock_vault("991100".into(), hw_secret, SimurgIdentity::generate_new(), false, NOW_UNIX)
        .expect("duress execution");
    assert_eq!(duress, VaultAccessOutcomeDto::DuressWipedDecoy);
    assert!(!db_path.exists());
}

#[test]
fn test_founder_sovereign_access_and_unauthorized_rejection() {
    let dir = tempdir().expect("tempdir");
    let founder = SimurgIdentity::generate_new();
    let alice = SimurgIdentity::generate_new();
    let bob = SimurgIdentity::generate_new();
    let eve = SimurgIdentity::generate_new();

    let alice_cert = founder.issue_member_certificate(
        alice.verifying_key().to_bytes(),
        alice.dh_public_key().to_bytes(),
        NodeRole::AuthorizedMember,
        NOW_UNIX,
        NOW_UNIX + 30 * 86_400,
    );
    assert!(alice_cert.verify(&founder.verifying_key(), NOW_UNIX + 10));
    assert!(!alice_cert.verify(&founder.verifying_key(), NOW_UNIX + 31 * 86_400));
    assert!(!alice_cert.verify(&eve.verifying_key(), NOW_UNIX + 10));

    let secret_text = "Saat 21:00'de köprü bağlantısı aktif.";
    let envelope = SimurgEnvelope::seal(
        secret_text.as_bytes(),
        &bob.dh_public_key(),
        &founder.dh_public_key(),
        NOW_UNIX / 86_400,
        NOW_UNIX + 3600,
    )
    .expect("seal envelope");
    assert_eq!(envelope.ciphertext.len(), FIXED_PAYLOAD_BUCKET + 16);

    assert_eq!(
        String::from_utf8(envelope.open_with_slot(bob.dh_secret(), false).unwrap()).unwrap(),
        secret_text
    );
    assert_eq!(
        String::from_utf8(envelope.open_with_slot(founder.dh_secret(), true).unwrap()).unwrap(),
        secret_text
    );
    assert!(envelope.open_with_slot(eve.dh_secret(), false).is_err());
    assert!(envelope.open_with_slot(eve.dh_secret(), true).is_err());

    let gate = VaultGateConfig::from_pins(b"112233", b"445566").unwrap();
    let engine = SimurgEngine::new(
        dir.path().join("crl.db"),
        gate,
        founder.verifying_key(),
        founder.dh_public_key(),
    );
    engine
        .unlock_vault("112233".into(), [0x11u8; 32], founder, true, NOW_UNIX)
        .unwrap();
    assert!(engine.verify_peer_certificate(&alice_cert, NOW_UNIX + 10).unwrap());

    let alice_fp = format!(
        "{:02X}{:02X}-{:02X}{:02X}",
        alice.verifying_key().to_bytes()[0],
        alice.verifying_key().to_bytes()[1],
        alice.verifying_key().to_bytes()[2],
        alice.verifying_key().to_bytes()[3]
    );
    engine.revoke_node(&alice_fp, NOW_UNIX + 20).unwrap();
    assert!(!engine.verify_peer_certificate(&alice_cert, NOW_UNIX + 30).unwrap());
}

#[test]
fn test_mirage_resists_500_probe_averaging_attack_and_isolates_observers() {
    let seed = [0x42u8; 32];
    let min_offset = 1_500.0;
    let max_offset = 5_000.0;
    let mirage = MirageGeoEngine::new(seed, min_offset, max_offset);

    let true_device_location = GeoPoint { lat: 47.3769, lon: 8.5417 };
    let queried_region = GeoPoint { lat: 41.0082, lon: 28.9784 };

    let mut sum_lat = 0.0;
    let mut sum_lon = 0.0;
    let samples = 500usize;

    for i in 0..samples {
        let t = NOW_UNIX + (i as u64) * 7;
        let telemetry = mirage.synthesize_decoy_near_query(queried_region, b"ADVERSARY-A", t);
        let d_from_query = haversine_meters(queried_region, telemetry.decoy_point);
        assert!(d_from_query >= min_offset - 220.0 && d_from_query <= max_offset + 220.0);
        assert!(telemetry.reported_accuracy_m >= 14.0 && telemetry.reported_accuracy_m <= 38.0);
        assert!(telemetry.speed_mps >= 1.0 && telemetry.speed_mps <= 2.2);

        sum_lat += telemetry.decoy_point.lat;
        sum_lon += telemetry.decoy_point.lon;
    }

    let centroid_a = GeoPoint {
        lat: sum_lat / samples as f64,
        lon: sum_lon / samples as f64,
    };

    assert!(haversine_meters(queried_region, centroid_a) >= 1_200.0);
    assert!(haversine_meters(true_device_location, centroid_a) >= 1_500_000.0);

    let b_point = mirage
        .synthesize_decoy_near_query(queried_region, b"ADVERSARY-B", NOW_UNIX)
        .decoy_point;
    assert!(haversine_meters(centroid_a, b_point) >= 300.0);
}

#[test]
fn test_offline_mesh_spray_and_wait_and_lora_framing() {
    let founder = SimurgIdentity::generate_new();
    let bob = SimurgIdentity::generate_new();
    let epoch = NOW_UNIX / 86_400;

    let env = SimurgEnvelope::seal(
        b"Off-grid acil durum koordinasyon paketi",
        &bob.dh_public_key(),
        &founder.dh_public_key(),
        epoch,
        NOW_UNIX + 7200,
    )
    .unwrap();

    let mut alice_router = SprayAndWaitRouter::new();
    let mut relay_router = SprayAndWaitRouter::new();
    let founder_router = SprayAndWaitRouter::new();

    alice_router.enqueue_originated(env.clone(), NOW_UNIX);

    let relay_digest_1 = relay_router.build_digest(vec![], false);
    let batch_1 = alice_router.plan_transfers_for_peer(&relay_digest_1, NOW_UNIX + 5, 10);
    assert_eq!(batch_1.len(), 1);
    assert_eq!(batch_1[0].granted_copies, 4);
    assert!(relay_router.ingest_from_peer(batch_1[0].clone(), NOW_UNIX + 6).unwrap());

    let relay_digest_2 = relay_router.build_digest(vec![], false);
    assert!(alice_router.plan_transfers_for_peer(&relay_digest_2, NOW_UNIX + 10, 10).is_empty());

    let founder_slot = SimurgEnvelope::derive_blind_slot(
        founder.dh_public_key().as_bytes(),
        epoch,
        b"SIMURG-FOUNDER-AUDIT-V1",
    );
    let founder_digest = founder_router.build_digest(vec![founder_slot], false);
    let to_founder = relay_router.plan_transfers_for_peer(&founder_digest, NOW_UNIX + 20, 10);
    assert_eq!(to_founder.len(), 1);
    assert!(to_founder[0].is_direct_delivery);

    let lora_frames = LoRaFragmenter::fragment(&env).unwrap();
    assert!(lora_frames.len() >= 20);
    assert!(lora_frames.iter().all(|f| f.payload.len() <= 192));
}
