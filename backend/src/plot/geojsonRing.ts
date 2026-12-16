import type { LatLng } from "./area";

/**
 * GeoJSON เก็บจุดเป็น [longitude, latitude]
 * และเส้นขอบ Polygon ต้องลงท้ายด้วยจุดแรก ฟังก์ชั้นนี้ถอดจุดปิดท้ายออก
 */
export function ringFromGeoJson(text: string | null): LatLng[] {
    if (!text) return [];
    const geometry = JSON.parse(text) as { coordinates?: number[][][] }; 
    const outer = geometry.coordinates?.[0] ?? [];
    const points = outer.map(([longitude, latitude]) => ({ latitude, longitude }));
    return points.slice(0, -1);
    }
