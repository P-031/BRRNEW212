import { clearCache, closeRedis } from "../db/redisCache";

async function main() {
    await new Promise((r) => setTimeout(r, 300));
    await clearCache("fromOption+place");
    console.log("ล้าง cache เรียบร้อย");
    closeRedis();
}

main().catch((err) => {
    console.error("ล้าง cache ไม่สำเร็จ:", err.message);
    closeRedis();
    process.exit(1);
});