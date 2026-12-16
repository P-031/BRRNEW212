import { createHash } from "node:crypto";
import { bumpCache, cacheStamp, getOrSet } from "../../../db/redisCache";

const name = "plots:years";

/** จำนวนแปลงรายปีเปลี่ยนเมื่อมีแปลงเผยแพร่ใหม่ ปีเปลี่ยน หรือแปลงถูกลบ */
export function forgetYearCounts(): Promise<void> {
  return bumpCache(name);
}

function audience(farmerIds: string[] | null): string {
  if (farmerIds === null) return "all";
  return createHash("sha1").update([...farmerIds].sort().join(",")).digest("hex").slice(0, 16);
}

/** จำผลนับจำนวนแปลงรายปีไว้ 5 นาที — คนที่เห็นชุดชาวไร่เดียวกันใช้คำตอบเดียวกัน */
export async function cachedYearCounts<T>(farmerIds: string[] | null, load: () => Promise<T>): Promise<T> {
  const stamp = await cacheStamp(name);
  return getOrSet(`${name}:${stamp}:${audience(farmerIds)}`, load, 300);
}
