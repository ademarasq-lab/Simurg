#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LinkType {
    BleMesh,
    WifiDirect,
    AppleMultipeer,
    AndroidNearby,
    LoRaBridge,
}

#[derive(Debug, Clone)]
pub struct PeerHandle {
    pub ephemeral_id: [u8; 16],
    pub link_type: LinkType,
    pub rssi_dbm: i8,
    pub mtu_bytes: usize,
}

pub trait TransportAdapter: Send + Sync {
    fn link_type(&self) -> LinkType;
    fn max_payload_bytes(&self) -> usize;
    fn start_discovery(&self, ephemeral_token: [u8; 16]) -> Result<(), String>;
    fn send_frame(&self, peer: &PeerHandle, encrypted_frame: &[u8]) -> Result<(), String>;
    fn stop(&self);
}
