import { createHash } from "node:crypto";
import { bumpCache, cacheStamp, getOrSet } from "../../../db/redisCache";

const name = "plots:list";

/** หน้าแรกของรายการเปลี่ยนเมื่อแปลงที่เผยแพร่ถูกสร้าง แก้ หรือลบ */
export function forgetPlotList(): Promise<void> {
  return bumpCache(name);
}

function audience(farmerIds: string[] | null): string {
  if (farmerIds === null) return "all";
  return createHash("sha1").update([...farmerIds].sort().join(",")).digest("hex").slice(0, 16);
}

/** จำหน้าแรกที่ยังไม่ค้นและไม่กรองไว้ 5 นาที — คนที่เห็นชุดชาวไร่เดียวกันใช้คำตอบเดียวกัน */
export async function cachedPlotList<T>(farmerIds: string[] | null, load: () => Promise<T>): Promise<T> {
  const stamp = await cacheStamp(name);
  return getOrSet(`${name}:${stamp}:${audience(farmerIds)}`, load, 300);
}
