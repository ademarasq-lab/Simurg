use serde::{Deserialize, Serialize};
use zeroize::ZeroizeOnDrop;

const EARTH_RADIUS_M: f64 = 6_371_000.0;

#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub struct GeoPoint {
    pub lat: f64,
    pub lon: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct MirageTelemetry {
    pub decoy_point: GeoPoint,
    pub reported_accuracy_m: f32,
    pub heading_deg: f32,
    pub speed_mps: f32,
    pub timestamp_unix: u64,
}

#[derive(ZeroizeOnDrop)]
pub struct MirageGeoEngine {
    epoch_secret: [u8; 32],
    #[zeroize(skip)]
    min_offset_m: f64,
    #[zeroize(skip)]
    max_offset_m: f64,
}

impl MirageGeoEngine {
    pub fn new(epoch_secret: [u8; 32], min_offset_m: f64, max_offset_m: f64) -> Self {
        Self {
            epoch_secret,
            min_offset_m: min_offset_m.max(800.0),
            max_offset_m: max_offset_m.max(min_offset_m + 500.0),
        }
    }

    pub fn synthesize_decoy_near_query(
        &self,
        queried_area_center: GeoPoint,
        observer_fingerprint: &[u8],
        now_unix: u64,
    ) -> MirageTelemetry {
        let grid_lat = (queried_area_center.lat * 10.0).round() as i32;
        let grid_lon = (queried_area_center.lon * 10.0).round() as i32;
        let anchor_epoch = now_unix / 21_600;

        let mut h = blake3::Hasher::new_keyed(&self.epoch_secret);
        h.update(b"SIMURG-MIRAGE-ANCHOR-V1");
        h.update(observer_fingerprint);
        h.update(&grid_lat.to_be_bytes());
        h.update(&grid_lon.to_be_bytes());
        h.update(&anchor_epoch.to_be_bytes());
        let seed = h.finalize();
        let b = seed.as_bytes();

        let u_dist = u64::from_be_bytes(b[0..8].try_into().unwrap()) as f64 / u64::MAX as f64;
        let u_bear = u64::from_be_bytes(b[8..16].try_into().unwrap()) as f64 / u64::MAX as f64;
        let u_drift_angle =
            u64::from_be_bytes(b[16..24].try_into().unwrap()) as f64 / u64::MAX as f64;

        let distance_m = self.min_offset_m + u_dist * (self.max_offset_m - self.min_offset_m);
        let bearing_rad = u_bear * std::f64::consts::TAU;
        let phantom_anchor = Self::offset_point(queried_area_center, distance_m, bearing_rad);

        let phase = (now_unix % 3600) as f64 / 3600.0 * std::f64::consts::TAU;
        let drift_dist_m = 95.0 + 85.0 * phase.sin();
        let drift_bearing = (u_drift_angle * std::f64::consts::TAU + phase * 0.5)
            % std::f64::consts::TAU;
        let decoy_point = Self::offset_point(phantom_anchor, drift_dist_m, drift_bearing);

        let acc_norm = (b[24] as f32) / 255.0;
        let reported_accuracy_m = 14.0 + acc_norm * 24.0;
        let heading_deg = (drift_bearing.to_degrees() as f32).rem_euclid(360.0);
        let speed_mps = 1.1 + ((b[25] as f32) / 255.0) * 0.9;

        MirageTelemetry {
            decoy_point,
            reported_accuracy_m,
            heading_deg,
            speed_mps,
            timestamp_unix: now_unix,
        }
    }

    fn offset_point(origin: GeoPoint, distance_m: f64, bearing_rad: f64) -> GeoPoint {
        let lat1 = origin.lat.to_radians();
        let lon1 = origin.lon.to_radians();
        let angular_dist = distance_m / EARTH_RADIUS_M;

        let lat2 = (lat1.sin() * angular_dist.cos()
            + lat1.cos() * angular_dist.sin() * bearing_rad.cos())
        .asin();

        let lon2 = lon1
            + (bearing_rad.sin() * angular_dist.sin() * lat1.cos())
                .atan2(angular_dist.cos() - lat1.sin() * lat2.sin());

        GeoPoint {
            lat: lat2.to_degrees(),
            lon: ((lon2.to_degrees() + 540.0) % 360.0) - 180.0,
        }
    }
}
