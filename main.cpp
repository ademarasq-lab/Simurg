#include <Arduino.h>
#include <SPI.h>
#include <RadioLib.h>
#include <NimBLEDevice.h>
#include <esp_task_wdt.h>

#if defined(BOARD_HELTEC_V3)
  static constexpr int PIN_LORA_SCK   = 9;
  static constexpr int PIN_LORA_MISO  = 11;
  static constexpr int PIN_LORA_MOSI  = 10;
  static constexpr int PIN_LORA_NSS   = 8;
  static constexpr int PIN_LORA_RST   = 12;
  static constexpr int PIN_LORA_BUSY  = 13;
  static constexpr int PIN_LORA_DIO1  = 14;
  static constexpr float TCXO_VOLT    = 1.8f;
#elif defined(BOARD_LILYGO_T3S3)
  static constexpr int PIN_LORA_SCK   = 5;
  static constexpr int PIN_LORA_MISO  = 3;
  static constexpr int PIN_LORA_MOSI  = 6;
  static constexpr int PIN_LORA_NSS   = 7;
  static constexpr int PIN_LORA_RST   = 8;
  static constexpr int PIN_LORA_BUSY  = 34;
  static constexpr int PIN_LORA_DIO1  = 33;
  static constexpr float TCXO_VOLT    = 1.8f;
#endif

static constexpr const char* UUID_SERVICE = "514D0001-7369-6D75-7267-4C6F52613031";
static constexpr const char* UUID_CHAR_TX = "514D0002-7369-6D75-7267-4C6F52613031";
static constexpr const char* UUID_CHAR_RX = "514D0003-7369-6D75-7267-4C6F52613031";
static constexpr const char* UUID_CHAR_CFG= "514D0004-7369-6D75-7267-4C6F52613031";

static constexpr uint8_t  LORA_MAGIC_V1      = 0x53;
static constexpr uint8_t  GATT_SYNC_BYTE     = 0xA5;
static constexpr size_t   LORA_HEADER_LEN    = 29;
static constexpr size_t   LORA_MAX_AIR_FRAME = 221;
static constexpr size_t   CFG_CMD_LEN        = 11;
static constexpr uint8_t  SIMURG_SYNC_WORD   = 0x34;
static constexpr uint16_t PREAMBLE_LEN       = 8;

struct AirFrameItem {
  uint16_t len;
  uint8_t  data[LORA_MAX_AIR_FRAME];
};

struct RadioConfigState {
  uint32_t freq_hz;
  uint8_t  sf;
  uint32_t bw_hz;
  int8_t   tx_power_dbm;
  int16_t  last_rssi_dbm;
  int8_t   last_snr_x4;
};

static SPIClass loraSpi(FSPI);
static SX1262   radio = new Module(PIN_LORA_NSS, PIN_LORA_DIO1, PIN_LORA_RST, PIN_LORA_BUSY, loraSpi);

static QueueHandle_t txQueue  = nullptr;
static QueueHandle_t cfgQueue = nullptr;
static NimBLEServer*         bleServer = nullptr;
static NimBLECharacteristic* rxChar    = nullptr;
static NimBLECharacteristic* cfgChar   = nullptr;

static volatile bool     bleConnected   = false;
static volatile uint16_t activeAttMtu   = 23;
static volatile bool     rxIrqTriggered = false;
static volatile bool     radioInTx      = false;

static RadioConfigState g_cfg = {
  .freq_hz       = 868100000UL,
  .sf            = 9,
  .bw_hz         = 125000UL,
  .tx_power_dbm  = 14,
  .last_rssi_dbm = 0,
  .last_snr_x4   = 0,
};

static void secureZero(void* ptr, size_t len) {
  volatile uint8_t* p = static_cast<volatile uint8_t*>(ptr);
  while (len--) {
    *p++ = 0;
  }
}

static uint32_t readU32BE(const uint8_t* p) {
  return (static_cast<uint32_t>(p[0]) << 24) |
         (static_cast<uint32_t>(p[1]) << 16) |
         (static_cast<uint32_t>(p[2]) << 8)  |
         static_cast<uint32_t>(p[3]);
}

static void writeU32BE(uint8_t* p, uint32_t v) {
  p[0] = static_cast<uint8_t>((v >> 24) & 0xFF);
  p[1] = static_cast<uint8_t>((v >> 16) & 0xFF);
  p[2] = static_cast<uint8_t>((v >> 8) & 0xFF);
  p[3] = static_cast<uint8_t>(v & 0xFF);
}

class GattRxAssembler {
public:
  void reset() {
    secureZero(buf_, sizeof(buf_));
    len_ = 0;
  }
  void feed(const uint8_t* incoming, size_t inLen) {
    for (size_t i = 0; i < inLen; ++i) {
      if (len_ >= sizeof(buf_)) reset();
      buf_[len_++] = incoming[i];
      drainCompleted();
    }
  }
private:
  uint8_t buf_[LORA_MAX_AIR_FRAME + 8];
  size_t  len_ = 0;

  void drainCompleted() {
    while (len_ > 0) {
      if (buf_[0] != GATT_SYNC_BYTE) {
        size_t pos = 1;
        while (pos < len_ && buf_[pos] != GATT_SYNC_BYTE) ++pos;
        memmove(buf_, buf_ + pos, len_ - pos);
        len_ -= pos;
        if (len_ == 0) return;
      }
      if (len_ < 3) return;
      uint16_t frameLen = (static_cast<uint16_t>(buf_[1]) << 8) | buf_[2];
      if (frameLen < LORA_HEADER_LEN || frameLen > LORA_MAX_AIR_FRAME) {
        memmove(buf_, buf_ + 1, len_ - 1);
        len_ -= 1;
        continue;
      }
      if (len_ < static_cast<size_t>(3 + frameLen)) return;
      if (buf_[3] == LORA_MAGIC_V1 && txQueue != nullptr) {
        AirFrameItem item;
        item.len = frameLen;
        memcpy(item.data, buf_ + 3, frameLen);
        if (xQueueSend(txQueue, &item, 0) != pdTRUE) {
          secureZero(&item, sizeof(item));
        }
      }
      size_t consumed = 3 + frameLen;
      memmove(buf_, buf_ + consumed, len_ - consumed);
      len_ -= consumed;
    }
  }
};

static GattRxAssembler g_gattAssembler;

static void pushAirFrameOverBleNotify(const uint8_t* airFrame, uint16_t frameLen) {
  if (!bleConnected || rxChar == nullptr || frameLen < LORA_HEADER_LEN || frameLen > LORA_MAX_AIR_FRAME) return;
  uint8_t packet[3 + LORA_MAX_AIR_FRAME];
  packet[0] = GATT_SYNC_BYTE;
  packet[1] = static_cast<uint8_t>((frameLen >> 8) & 0xFF);
  packet[2] = static_cast<uint8_t>(frameLen & 0xFF);
  memcpy(packet + 3, airFrame, frameLen);

  size_t totalLen  = 3 + frameLen;
  size_t writeStep = (activeAttMtu > 23) ? (activeAttMtu - 3) : 20;
  size_t offset = 0;
  while (offset < totalLen && bleConnected) {
    size_t chunk = (totalLen - offset > writeStep) ? writeStep : (totalLen - offset);
    rxChar->setValue(packet + offset, chunk);
    rxChar->notify();
    offset += chunk;
    if (offset < totalLen) vTaskDelay(pdMS_TO_TICKS(6));
  }
  secureZero(packet, sizeof(packet));
}

static void updateTelemetryCharacteristic(bool pushNotify) {
  if (cfgChar == nullptr) return;
  uint8_t tel[14];
  tel[0] = LORA_MAGIC_V1;
  writeU32BE(tel + 1, g_cfg.freq_hz);
  tel[5] = g_cfg.sf;
  writeU32BE(tel + 6, g_cfg.bw_hz);
  tel[10] = static_cast<uint8_t>(g_cfg.tx_power_dbm);
  tel[11] = static_cast<uint8_t>((g_cfg.last_rssi_dbm >> 8) & 0xFF);
  tel[12] = static_cast<uint8_t>(g_cfg.last_rssi_dbm & 0xFF);
  tel[13] = static_cast<uint8_t>(g_cfg.last_snr_x4);
  cfgChar->setValue(tel, sizeof(tel));
  if (pushNotify && bleConnected) cfgChar->notify();
}

class SimurgServerCallbacks : public NimBLEServerCallbacks {
  void onConnect(NimBLEServer* pServer, ble_gap_conn_desc* desc) override {
    bleConnected = true;
    activeAttMtu = pServer->getPeerMTU(desc->conn_handle);
    if (activeAttMtu < 23) activeAttMtu = 23;
    g_gattAssembler.reset();
    pServer->updateConnParams(desc->conn_handle, 6, 12, 0, 200);
    updateTelemetryCharacteristic(false);
  }
  void onDisconnect(NimBLEServer* pServer) override {
    bleConnected = false;
    activeAttMtu = 23;
    g_gattAssembler.reset();
    NimBLEDevice::startAdvertising();
  }
  void onMTUChange(uint16_t MTU, ble_gap_conn_desc* desc) override {
    activeAttMtu = (MTU >= 23) ? MTU : 23;
  }
};

class SimurgTxCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* pChar) override {
    std::string val = pChar->getValue();
    if (!val.empty()) g_gattAssembler.feed(reinterpret_cast<const uint8_t*>(val.data()), val.size());
  }
};

class SimurgCfgCallbacks : public NimBLECharacteristicCallbacks {
  void onWrite(NimBLECharacteristic* pChar) override {
    std::string val = pChar->getValue();
    if (val.size() != CFG_CMD_LEN) return;
    const uint8_t* b = reinterpret_cast<const uint8_t*>(val.data());
    if (b[0] != LORA_MAGIC_V1) return;
    uint32_t freqHz = readU32BE(b + 1);
    uint8_t  sf     = b[5];
    uint32_t bwHz   = readU32BE(b + 6);
    int8_t   pwr    = static_cast<int8_t>(b[10]);
    if (freqHz < 863000000UL || freqHz > 870000000UL) return;
    if (sf < 7 || sf > 12) return;
    if (bwHz != 125000UL && bwHz != 250000UL && bwHz != 500000UL) return;
    if (pwr < -9 || pwr > 22) return;
    RadioConfigState nextCfg = g_cfg;
    nextCfg.freq_hz = freqHz;
    nextCfg.sf = sf;
    nextCfg.bw_hz = bwHz;
    nextCfg.tx_power_dbm = pwr;
    if (cfgQueue != nullptr) xQueueOverwrite(cfgQueue, &nextCfg);
  }
};

static void IRAM_ATTR onLoRaDio1Isr() {
  if (!radioInTx) rxIrqTriggered = true;
}

static bool applyRadioProfile(const RadioConfigState& cfg) {
  if (radio.standby() != RADIOLIB_ERR_NONE) return false;
  if (radio.setFrequency(static_cast<float>(cfg.freq_hz) / 1000000.0f) != RADIOLIB_ERR_NONE) return false;
  if (radio.setBandwidth(static_cast<float>(cfg.bw_hz) / 1000.0f) != RADIOLIB_ERR_NONE) return false;
  if (radio.setSpreadingFactor(cfg.sf) != RADIOLIB_ERR_NONE) return false;
  if (radio.setCodingRate(5) != RADIOLIB_ERR_NONE) return false;
  if (radio.setSyncWord(SIMURG_SYNC_WORD) != RADIOLIB_ERR_NONE) return false;
  if (radio.setOutputPower(cfg.tx_power_dbm) != RADIOLIB_ERR_NONE) return false;
  if (radio.setCRC(true) != RADIOLIB_ERR_NONE) return false;
  g_cfg.freq_hz = cfg.freq_hz;
  g_cfg.sf = cfg.sf;
  g_cfg.bw_hz = cfg.bw_hz;
  g_cfg.tx_power_dbm = cfg.tx_power_dbm;
  radio.startReceive();
  updateTelemetryCharacteristic(true);
  return true;
}

static bool initSx1262Hardware() {
  loraSpi.begin(PIN_LORA_SCK, PIN_LORA_MISO, PIN_LORA_MOSI, PIN_LORA_NSS);
  int state = radio.begin(
    static_cast<float>(g_cfg.freq_hz) / 1000000.0f,
    static_cast<float>(g_cfg.bw_hz) / 1000.0f,
    g_cfg.sf,
    5,
    SIMURG_SYNC_WORD,
    g_cfg.tx_power_dbm,
    PREAMBLE_LEN,
    TCXO_VOLT,
    false
  );
  if (state != RADIOLIB_ERR_NONE) return false;
  radio.setDio2AsRfSwitch(true);
  radio.setCRC(true);
  radio.setCurrentLimit(140.0f);
  radio.setPacketReceivedAction(onLoRaDio1Isr);
  radio.startReceive();
  return true;
}

static void transmitWithCad(const AirFrameItem& item) {
  for (int attempt = 0; attempt < 4; ++attempt) {
    if (radio.scanChannel() == RADIOLIB_CHANNEL_FREE) break;
    vTaskDelay(pdMS_TO_TICKS(35 + (esp_random() % 105)));
  }
  radioInTx = true;
  rxIrqTriggered = false;
  radio.transmit(const_cast<uint8_t*>(item.data), item.len);
  radioInTx = false;
  radio.startReceive();
}

static void loraRadioTask(void* /*pv*/) {
  esp_task_wdt_add(nullptr);
  AirFrameItem txItem;
  RadioConfigState newCfg;
  uint8_t rxBuf[LORA_MAX_AIR_FRAME];

  for (;;) {
    esp_task_wdt_reset();
    if (xQueueReceive(cfgQueue, &newCfg, 0) == pdTRUE) {
      applyRadioProfile(newCfg);
    }
    if (rxIrqTriggered) {
      rxIrqTriggered = false;
      size_t pktLen = radio.getPacketLength();
      if (pktLen >= LORA_HEADER_LEN && pktLen <= LORA_MAX_AIR_FRAME) {
        if (radio.readData(rxBuf, pktLen) == RADIOLIB_ERR_NONE && rxBuf[0] == LORA_MAGIC_V1) {
          g_cfg.last_rssi_dbm = static_cast<int16_t>(radio.getRSSI());
          g_cfg.last_snr_x4 = static_cast<int8_t>(radio.getSNR() * 4.0f);
          pushAirFrameOverBleNotify(rxBuf, static_cast<uint16_t>(pktLen));
          updateTelemetryCharacteristic(false);
        }
        secureZero(rxBuf, sizeof(rxBuf));
      }
      radio.startReceive();
    }
    if (xQueueReceive(txQueue, &txItem, pdMS_TO_TICKS(10)) == pdTRUE) {
      transmitWithCad(txItem);
      secureZero(&txItem, sizeof(txItem));
    }
  }
}

static void initBleGattBridge() {
  NimBLEDevice::init("");
  NimBLEDevice::setMTU(247);
  NimBLEDevice::setPower(ESP_PWR_LVL_N0);
  NimBLEDevice::setSecurityAuth(true, false, true);

  bleServer = NimBLEDevice::createServer();
  bleServer->setCallbacks(new SimurgServerCallbacks());

  NimBLEService* service = bleServer->createService(UUID_SERVICE);
  NimBLECharacteristic* txChar = service->createCharacteristic(
    UUID_CHAR_TX,
    NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::WRITE_NR
  );
  txChar->setCallbacks(new SimurgTxCallbacks());

  rxChar = service->createCharacteristic(UUID_CHAR_RX, NIMBLE_PROPERTY::NOTIFY);
  cfgChar = service->createCharacteristic(
    UUID_CHAR_CFG,
    NIMBLE_PROPERTY::READ | NIMBLE_PROPERTY::WRITE | NIMBLE_PROPERTY::NOTIFY
  );
  cfgChar->setCallbacks(new SimurgCfgCallbacks());
  updateTelemetryCharacteristic(false);

  service->start();
  NimBLEAdvertising* adv = NimBLEDevice::getAdvertising();
  adv->addServiceUUID(UUID_SERVICE);
  adv->setScanResponse(false);
  adv->start();
}

void setup() {
  esp_task_wdt_init(15, true);
  txQueue = xQueueCreate(32, sizeof(AirFrameItem));
  cfgQueue = xQueueCreate(1, sizeof(RadioConfigState));
  if (!initSx1262Hardware()) {
    delay(3000);
    ESP.restart();
  }
  initBleGattBridge();
  xTaskCreatePinnedToCore(loraRadioTask, "simurg_sx1262", 6144, nullptr, 3, nullptr, 1);
}

void loop() {
  vTaskDelay(pdMS_TO_TICKS(1000));
}
