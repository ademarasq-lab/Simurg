use simurg_core::crypto::envelope::SimurgEnvelope;
use simurg_core::mesh::lora_sx1262::{
    BleGattBridge, LoRaEnvelopeCodec, LoRaReassembler, LoRaSx1262BridgeAdapter, ReassemblyEvent,
    Sx1262RadioProfile, LORA_GATT_TX_CHAR_UUID,
};
use simurg_core::vault::SimurgIdentity;
use std::sync::{Arc, Mutex};

struct MockLowMtuBleBridge {
    written_packets: Arc<Mutex<Vec<Vec<u8>>>>,
}

impl BleGattBridge for MockLowMtuBleBridge {
    fn negotiated_att_mtu(&self) -> usize {
        23
    }

    fn write_characteristic(&self, char_uuid: &str, payload: &[u8]) -> Result<(), String> {
        if char_uuid == LORA_GATT_TX_CHAR_UUID {
            assert!(payload.len() <= 20);
            self.written_packets.lock().unwrap().push(payload.to_vec());
        }
        Ok(())
    }

    fn disconnect(&self) {}
}

#[test]
fn test_lora_fragment_corrupt_drop_selective_arq_and_blake3_verify() {
    let founder = SimurgIdentity::generate_new();
    let bob = SimurgIdentity::generate_new();
    let now_unix = 1_797_300_000u64;

    let original_msg = "LoRa SX1262 868 MHz 12 km of-grid test paketi";
    let envelope = SimurgEnvelope::seal(
        original_msg.as_bytes(),
        &bob.dh_public_key(),
        &founder.dh_public_key(),
        now_unix / 86_400,
        now_unix + 3600,
    )
    .unwrap();

    let frames = LoRaEnvelopeCodec::fragment_envelope(&envelope).unwrap();
    assert!(frames.len() >= 22);

    let mut rx = LoRaReassembler::new();
    for (idx, frame) in frames.iter().enumerate() {
        if idx == 3 || idx == 11 {
            continue;
        }
        let mut wire = frame.encode().unwrap();
        if idx == 5 {
            wire[35] ^= 0x01;
            assert!(rx.ingest_raw_air_frame(&wire, now_unix + 1).is_err());
            continue;
        }
        let ev = rx.ingest_raw_air_frame(&wire, now_unix + 1).unwrap();
        assert!(matches!(ev, ReassemblyEvent::InProgress { .. }));
    }

    let ack_frame = rx.build_ack_frame(&envelope.packet_id).unwrap();
    let mut bitmap = [0u8; 32];
    bitmap.copy_from_slice(&ack_frame.payload);
    let missing = LoRaEnvelopeCodec::missing_indices_from_bitmap(frames.len() as u8, &bitmap);
    assert_eq!(missing, vec![3, 5, 11]);

    let mut final_env = None;
    for idx in missing {
        let wire = frames[idx as usize].encode().unwrap();
        if let ReassemblyEvent::Completed(env) = rx.ingest_raw_air_frame(&wire, now_unix + 5).unwrap() {
            final_env = Some(env);
        }
    }

    let recovered = final_env.expect("Tam 32B BLAKE3 dogrulamasiyla zarf birlestirilmeli");
    assert_eq!(recovered.packet_id, envelope.packet_id);
    assert_eq!(
        String::from_utf8(recovered.open_with_slot(bob.dh_secret(), false).unwrap()).unwrap(),
        original_msg
    );
    assert_eq!(
        String::from_utf8(recovered.open_with_slot(founder.dh_secret(), true).unwrap()).unwrap(),
        original_msg
    );
}

#[test]
fn test_ble_gatt_20_byte_mtu_end_to_end_pipeline() {
    let founder = SimurgIdentity::generate_new();
    let bob = SimurgIdentity::generate_new();
    let now_unix = 1_797_300_000u64;

    let env = SimurgEnvelope::seal(
        b"BLE 4.2 20B MTU uzerinden LoRa SX1262 tam gecis",
        &bob.dh_public_key(),
        &founder.dh_public_key(),
        now_unix / 86_400,
        now_unix + 3600,
    )
    .unwrap();

    let tx_log = Arc::new(Mutex::new(Vec::new()));
    let bridge = MockLowMtuBleBridge {
        written_packets: Arc::clone(&tx_log),
    };
    let profile = Sx1262RadioProfile {
        spreading_factor: 7,
        ..Default::default()
    };

    let adapter = LoRaSx1262BridgeAdapter::new(bridge, profile, 1_000);
    let sent_chunks = adapter.transmit_envelope(&env, 1_000).unwrap();
    assert!(sent_chunks >= 22);

    let mut completed = None;
    for ble_packet in tx_log.lock().unwrap().iter() {
        for ev in adapter.on_ble_notify(ble_packet, now_unix + 2) {
            if let Ok(ReassemblyEvent::Completed(rec)) = ev {
                completed = Some(rec);
            }
        }
    }

    let recovered = completed.expect("20B BLE GATT akisindan tam zarf cikmali");
    assert_eq!(recovered.packet_id, env.packet_id);
}
