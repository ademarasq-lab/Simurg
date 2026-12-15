# Simurg — Off-Grid, Quiet Luxury & Zero-Location Sovereign Messenger (Tam Sürüm v2)

Bu paket, **Simurg** projesinin tüm bileşenlerini eksiksiz ve çalışır dizin yapısıyla bir araya getirir:

1. **`simurg_core/`**: Rust çekirdek motoru
   - `vault.rs`: Argon2id sabit-zamanlı PIN doğrulaması, Duress PIN kriptografik imha tetikleyicisi, Kurucu Root CA (`Ed25519`) sertifika üretimi/doğrulaması ve `ZeroizeOnDrop` bellek hijyeni.
   - `crypto/envelope.rs`: 4096 bayt sabit blok dolgulu, Alıcı + Kurucu çift-sarımlı (`X25519` + `BLAKE3` + `ChaCha20-Poly1305`) zarf ve dönen kör posta kutusu/denetim slotları.
   - `geo/mirage.rs`: Gerçek GPS'ten tamamen bağımsız, sorgu merkezine yakın halka üzerinde hareket eden ve ortalama alma saldırısına dirençli **Serap (Mirage)** konum manipülasyon motoru.
   - `mesh/router.rs`: Binary Spray-and-Wait (`L = 8`), 1024-bayt Bloom Filter tekilleştirme, kuyruk yönetimi ve LoRa parçalama.
   - `mesh/lora_sx1262.rs`: Harici **LoRa SX1262 (868 MHz)** BLE GATT sürücüsü, 8B + 32B BLAKE3 bütünlük doğrulama, 32-bayt bit haritalı seçici tekrar (Selective ARQ), 20B düşük MTU BLE alt-çerçeveleme ve %1 EU868 görev döngüsü sayacı.
   - `net/tor_sync.rs`: Gömülü `arti` Tor istemcisi üzerinden izole devrelerle `.onion` v3 Kör Posta Kutusu senkronizasyonu ve örtü paketleri (`chaff`).
   - `storage/cipher_db.rs`: SQLCipher (`AES-256-CBC` + `HMAC-SHA512`), `secure_delete = ON`, `journal_mode = MEMORY` ve `duress_cryptographic_shred`.
   - `lib.rs` ve `tests/`: Birleşik motor ve uçtan uca güvenlik/RF testleri.

2. **`simurg_app/`**: Flutter (Quiet Luxury UI) + iOS Swift & Android Kotlin Native Köprüleri
   - Ekranlar: `vault_gate_screen.dart`, `horizon_screen.dart`, `decoy_horizon_screen.dart`, `sanctum_chat_screen.dart`, `seal_ritual_screen.dart`, `founder_console_screen.dart`, `mirage_control_screen.dart`.
   - Bileşenler: `dissolving_message_block.dart` (otomatik silinen mesaj çözülme animasyonu).
   - Köprüler: `simurg_core_bridge.dart`, `native_hardware_channel.dart`, `simurg_rust_production_adapter.dart`, `simurg_in_memory_adapter.dart`.
   - Native iOS (`ios/Runner/Simurg/`) & Android (`android/app/src/main/kotlin/com/simurg/app/`).

3. **`simurg_dropbox/` & `deploy/`**: RAM-only, sıfır-log Rust `.onion` v3 Kör Posta Kutusu sunucusu ve Docker/Tor yapılandırması.

4. **`simurg_ceremony/` & `scripts/`**: Tails OS air-gapped Kurucu Anahtar Töreni (Shamir 2-of-3 Bech32m) ve ikili YubiKey 5 NFC provizyon betiği (`provision_yubikeys.sh`).

5. **`simurg_lora_bridge/`**: ESP32-S3 + SX1262 (Heltec V3 / LilyGO T3-S3) harici BLE GATT (`514D0001..04`) köprü firmware'i.

## Emülatörde Hızlı Çalıştırma
```bash
cd simurg_app
flutter pub get
flutter run --dart-define=SIMURG_DEMO_MODE=true
```
- **Kurucu PIN:** `248910` (Ufuk ekranında `S I M U R G` başlığına uzun basarak Egemen Konsol açılır)
- **Normal Üye PIN:** `112233`
- **Panik (Duress) PIN:** `991100`
