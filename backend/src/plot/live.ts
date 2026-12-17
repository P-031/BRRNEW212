import { Prisma } from "@prisma/client";

/**
 * Soft delete ของแปลง — เขียนเงื่อนไข "ยังไม่ถูกลบ" แบบ explicit ทุกจุด (ไม่ใช้ $extends)
 * เพราะ raw SQL ของ PostGIS และ nested filter (plot: { ... }) extension ครอบไม่ถึง
 *
 * กฎ: ทุก query ที่อ่าน "Plot" ต้องมีเงื่อนไขนี้ ยกเว้น readBoundary / readBoundaries / writeBoundary
 * ที่ถูกเรียกหลังเช็กสิทธิ์แล้ว (มีเทสใน live.test.ts คอยกันลืม)
 */

/** แปลงที่ยังไม่ถูกลบ ใช้กับ Prisma Client */
export const livePlot = { deletedAt: null } satisfies Prisma.PlotWhereInput;

/** ใช้ใน raw SQL ที่ตั้ง alias ตาราง Plot เป็น p — เขียนตรงตัวเพื่อให้ planner เลือก partial index ได้ */
export const livePlotSql = Prisma.sql`p."deletedAt" IS NULL`;

/** ข้อความตอบกลับเมื่อกู้คืนไม่ได้เพราะมีแปลงอื่นวาดทับพื้นที่เดิมแล้ว */
export const restoreOverlapMessage = "กู้คืนไม่ได้ เนื่องจากมีแปลงอื่นซ้อนทับในพื้นที่เดิม";

/**
 * ตัด tombstone ของแปลงที่ยังมีชีวิตอยู่และผู้เรียกยังมองเห็นออก
 * (เช่น เปลี่ยนเจ้าของแล้วนักส่งเสริมดู scope=all หรือแปลงถูกกู้คืนแล้ว) กันแอปลบแปลงที่ยังอยู่ทิ้ง
 */
export function dropAliveTombstones<T extends { recordId: string }>(rows: T[], aliveIds: Iterable<string>): T[] {
  const alive = new Set(aliveIds);
  if (alive.size === 0) return rows;
  return rows.filter((row) => !alive.has(row.recordId));
}

/** เงื่อนไขลูกของแปลงใน /sync: แม่ยังไม่ถูกลบ และ (ลูกเปลี่ยนหลัง since หรือแม่เพิ่งถูกกู้คืนหลัง since) */
export function liveChildrenSince(farmerIds: string[], season: string, since: Date | undefined) {
  return {
    plot: { farmerId: { in: farmerIds }, season, deletedAt: null },
    ...(since
      ? { OR: [{ updatedAt: { gt: since } }, { plot: { restoredAt: { gt: since } } }] }
      : {}),
  };
}
