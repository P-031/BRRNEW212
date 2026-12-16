import { clearCache, getOrSet } from "../../../db/redisCache";

const name = "plot:detail";

/** กล่องคำตอบของแปลงใบนี้ — แปลงละใบ */
export function plotDetailKey(plotId: string): string {
  return `${name}:${plotId}`;
}

/** ทิ้งคำตอบแปลงนี้ใบเดียว ครั้งถัดไปจะอ่านฐานข้อมูลใหม่ */
export async function forgetPlotDetail(plotId: string): Promise<void> {
  await clearCache(plotDetailKey(plotId)).catch(() => {});
}

/** จำรายละเอียดแปลงไว้ 5 นาที — สิทธิ์แก้และเบอร์ที่ตัดออกคำนวณทีหลัง ไม่ได้จำรวมไว้ */
export function cachedPlotDetail<T>(plotId: string, load: () => Promise<T>): Promise<T> {
  return getOrSet(plotDetailKey(plotId), load, 300);
}
