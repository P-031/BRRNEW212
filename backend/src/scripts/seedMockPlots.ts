import "dotenv/config";
import { prisma } from "../db/prisma";

const seasons = ["2565/66", "2566/67", "2567/68", "2568/69", "2569/70"];
const PER_SEASON = 100_000;
const BATCH = 5_000;
const caneTypes = ["อ้อยปลูกใหม่", "อ้อยตอ 1", "อ้อยตอ 2"];

async function main() {
  // ล้างเฉพาะตารางทดลอง MockPlot ก่อน จะได้รันซ้ำได้โดยไม่เบิ้ล (ไม่แตะตารางอื่น)
  const removed = await prisma.mockPlot.deleteMany();
  console.log(`ล้างข้อมูลทดลองเก่า ${removed.count} แถว`);

  for (const season of seasons) {
    for (let start = 1; start <= PER_SEASON; start += BATCH) {
      const rows = [];
      for (let n = start; n < start + BATCH; n++) {
        rows.push({
          season,
          code: `MOCK-${season.slice(0, 4)}-${String(n).padStart(5, "0")}`,
          name: `แปลงทดลอง ${n}`,
          zone: `เขต ${(n % 5) + 1}`,
          caneType: caneTypes[n % caneTypes.length],
          areaRai: 5 + (n % 20) * 0.5,
        });
      }
      await prisma.mockPlot.createMany({ data: rows });
      const done = Math.min(start + BATCH - 1, PER_SEASON);
      console.log(`  ปี ${season}: ใส่แล้ว ${done.toLocaleString()} / ${PER_SEASON.toLocaleString()} แปลง`);
    }
    console.log(`ใส่ปี ${season} ครบ ${PER_SEASON} แปลง`);
  }

  const grouped = await prisma.mockPlot.groupBy({
    by: ["season"],
    _count: { _all: true },
    orderBy: { season: "asc" },
  });
  console.table(grouped.map((g) => ({ season: g.season, count: g._count._all })));
  console.log("รวมทั้งหมด", await prisma.mockPlot.count(), "แปลง");
}

main()
  .catch((error) => {
    console.error(error);
    process.exitCode = 1;
  })
  .finally(() => prisma.$disconnect());
