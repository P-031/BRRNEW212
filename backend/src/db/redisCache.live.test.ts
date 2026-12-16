import assert from "node:assert/strict";
import { after, before, describe, it } from "node:test";

let cache: typeof import("./redisCache");

before(async () => {
    process.env.REDIS_URL = "redis://127.0.0.1:6379";
    cache = await import("./redisCache");
});

after(() => {
    cache.closeRedis();
});

describe("getOrSet เมื่อ Redis เปิดอยู่", () => {
    it("ครั้งที่สองได้ข้อมูลจาก cache ไม่เรียกฐานข้อมูลซ้ำ", async () => {
        const key = `test-live-${Date.now()}`;
        let calls = 0;
        const load = async () => {
            calls++;
            return { name: "แปลงทดสอบ"};
        };

        await new Promise((resolve) => setTimeout(resolve, 300));
        const first = await cache.getOrSet(key, load, 5);
        const second = await cache.getOrSet(key, load, 5);

        assert.deepEqual(first, { name: "แปลงทดสอบ"});
        assert.deepEqual(second, {name: "แปลงทดสอบ"});
        assert.equal(calls,1);
    });
});