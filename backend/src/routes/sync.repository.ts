import { prisma } from "../db/prisma";
import { liveChildrenSince, livePlot } from "../plot/live";
import { summarySelect } from "../plot/plotAccess";

/** tombstone ที่ส่งให้เครื่อง — ตัดแปลงที่ยังมีชีวิตและผู้เรียกยังเห็นออก (เปลี่ยนเจ้าของ / กู้คืนแล้ว) */
async function liveTombstones(farmerIds: string[], season: string, since: Date) {
  const rows = await prisma.deletedRecord.findMany({
    where: { farmerId: { in: farmerIds }, season, deletedAt: { gt: since } },
    orderBy: { deletedAt: "asc" },
  });
  const plotIds = rows.filter((row) => row.kind === "PLOT").map((row) => row.recordId);
  if (plotIds.length === 0) return rows;
  const alive = await prisma.plot.findMany({
    where: { id: { in: plotIds }, farmerId: { in: farmerIds }, season, ...livePlot },
    select: { id: true },
  });
  const aliveIds = new Set(alive.map((plot) => plot.id));
  return rows.filter((row) => row.kind !== "PLOT" || !aliveIds.has(row.recordId));
}

/**
 * แปลงที่ถูกลบ (soft) ไม่ส่งใน plots — เครื่องรู้จาก tombstone ใน deleted
 * ลูกของแปลงที่ถูกลบไม่ส่ง และถ้าแม่ถูกกู้คืนหลัง since ส่งลูกทั้งหมดกลับไปใหม่ (restoredAt)
 */
export function loadChanges(farmerIds: string[], season: string, since: Date | undefined) {
  const changed = since ? { gt: since } : undefined;
  const children = liveChildrenSince(farmerIds, season, since);
  return Promise.all([
    prisma.plot.findMany({
      where: { farmerId: { in: farmerIds }, season, ...livePlot, updatedAt: changed },
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
      select: summarySelect,
    }),
    prisma.yieldRecord.findMany({
      where: children,
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
      include: { plot: { select: { areaSqm: true } } },
    }),
    prisma.fieldTask.findMany({
      where: children,
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
    }),
    prisma.plotActivity.findMany({
      where: children,
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
    }),
    since ? liveTombstones(farmerIds, season, since) : Promise.resolve([]),
  ]);
}
