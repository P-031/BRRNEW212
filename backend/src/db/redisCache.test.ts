import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";

let cache: typeof import("./redisCache");

before(async () => {
    process.env.REDIS_URL = "redis://127.0.0.1:6390";
    cache = await import("./redisCache");
});

after(() => {
    cache.closeRedis();
});

describe("getOrSet เมื่อ Redis ล่ม", () => {
    it("ยังคืนค่าจากฐานข้อมูลได้", async () => {
        const value = await cache.getOrSet("test-key", async () => ["อ้อย"]);
        assert.deepEqual(value, ["อ้อย"]);
    });

    it("เรียกฐานข้อมูลทุกครั้ง เพราะไม่มีที่่เก็บ cache", async () => {
        let calls = 0;
        const load = async () => {
            calls++;
            return calls;
        };
        await cache.getOrSet("test-key-2", load);
        await cache.getOrSet("test-key-2", load);
        assert.equal(calls, 2);
    });
});