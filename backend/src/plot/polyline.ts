import type { LatLng } from "./area";

/**
 * Google encoded polyline ที่ความละเอียด 1e6 — ตรงกับ ST_AsGeoJSON(..., 6)
 * แอปถอดกลับได้พิกัดเดิมทุกบิต แต่สั้นกว่า {latitude, longitude} ราว 6 เท่า
 */
export function encodePolyline(ring: LatLng[]): string {
  let out = "";
  let prevLat = 0;
  let prevLng = 0;
  const put = (delta: number) => {
    let n = delta < 0 ? ~(delta << 1) : delta << 1;
    while (n >= 0x20) {
      out += String.fromCharCode((0x20 | (n & 0x1f)) + 63);
      n >>>= 5;
    }
    out += String.fromCharCode(n + 63);
  };
  for (const point of ring) {
    const lat = Math.round(point.latitude * 1e6);
    const lng = Math.round(point.longitude * 1e6);
    put(lat - prevLat);
    put(lng - prevLng);
    prevLat = lat;
    prevLng = lng;
  }
  return out;
}
