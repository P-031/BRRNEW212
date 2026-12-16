import Redis from "ioredis";

const redis = new Redis(process.env.REDIS_URL ?? "redis://127.0.0.1:6379", {
  maxRetriesPerRequest: 1,
  enableOfflineQueue: false,
});
redis.on("error", (err) => console.warn("redis:", err.message));

export async function getOrSet<T>(key: string, load: () => Promise<T>, ttlSeconds = 60): Promise<T> {
    try {
        const hit = await redis.get(key);
        if (hit) return JSON.parse(hit) as T;
    } catch {
        // Redis ล่ม ให้ไปอ่านจากฐานข้อมูล
    }
    const value = await load();
    await redis.set(key, JSON.stringify(value), "EX", ttlSeconds).catch(() => {});
    return value;
}

 export function closeRedis() {
    redis.disconnect();
 }

 export async function clearCache(key: string) {
    await redis.del(key);
 }

/** เลขรุ่นของคำตอบชุดหนึ่ง — เขียนข้อมูลแล้วบวกเลขนี้ คีย์เก่าจะไม่ถูกอ่านอีก */
export async function cacheStamp(name: string): Promise<string> {
    try {
        const value = await redis.get(`gen:${name}`);
        return value ?? "0";
    } catch {
        return "0";
    }
}

/** ทำให้คำตอบชุดนี้ทั้งหมดหมดอายุ พร้อมกันทุกคนที่เคยถาม */
export async function bumpCache(name: string): Promise<void> {
    await redis.incr(`gen:${name}`).catch(() => {});
}