import { Prisma } from "@prisma/client";
import type { LatLng } from "../../../plot/area";
import { overlappingPlots } from "../../../plot/boundary";
import { summarySelect } from "../../../plot/plotAccess";
import { prisma } from "../../../db/prisma";
import type { Tx } from "../shared/db";

export function officerCaresFor(officerId: string, farmerId: string) {
  return prisma.farmerCare.findUnique({
    where: { officerId_farmerId: { officerId, farmerId } },
  });
}

/** หาเจ้าของรวมแปลงที่ถูกลบแล้ว — ใช้ตอน create ซ้ำจากคิวออฟไลน์ */
export function findOwner(id: string) {
  return prisma.plot.findUnique({ where: { id }, select: { farmerId: true, deletedAt: true } });
}

/** รวมแปลงที่ถูกลบแล้ว (soft) — ใช้ตอนลบ / กู้คืน / เช็ก 410 */
export function findForDelete(id: string) {
  return prisma.plot.findUnique({
    where: { id },
    select: { farmerId: true, season: true, published: true, areaSqm: true, deletedAt: true },
  });
}

export function overlaps(ring: LatLng[], season: string, plotId?: string) {
  return overlappingPlots(prisma, ring, season, plotId);
}

export function createPlot(tx: Tx, data: Prisma.PlotUncheckedCreateInput) {
  return tx.plot.create({ data });
}

export function createSurvey(tx: Tx, data: Prisma.PlotSurveyUncheckedCreateInput) {
  return tx.plotSurvey.create({ data });
}

/** ภายในทรานแซกชันที่ถือ boundary lock อยู่ (ใช้ตอนกู้คืน) */
export function overlapsIn(tx: Tx, ring: LatLng[], season: string, plotId: string) {
  return overlappingPlots(tx, ring, season, plotId);
}

export function updateFields(tx: Tx, id: string, version: number, data: Prisma.PlotUpdateManyMutationInput) {
  return tx.plot.updateMany({ where: { id, version, deletedAt: null }, data });
}

/** Soft delete: แถวยังอยู่ ลูกยังอยู่ แค่ซ่อน — version+1 และ updatedAt ขยับเอง */
export function softDelete(tx: Tx, id: string, version: number | undefined, deletedBy: string) {
  return tx.plot.updateMany({
    where: { id, deletedAt: null, ...(version ? { version } : {}) },
    data: { deletedAt: new Date(), deletedBy, version: { increment: 1 } },
  });
}

/** กู้คืน: ล้าง deletedAt ตั้ง restoredAt (ให้ /sync ส่งลูกกลับไปใหม่) และ version+1 */
export function restore(tx: Tx, id: string) {
  return tx.plot.updateMany({
    where: { id, deletedAt: { not: null } },
    data: { deletedAt: null, deletedBy: null, restoredAt: new Date(), version: { increment: 1 } },
  });
}

/** ลบ tombstone ของแปลงที่กู้คืน กันเครื่องที่ซิงก์ทีหลังลบแปลงนี้ทิ้งซ้ำ */
export function forgetDeleted(tx: Tx, plotId: string) {
  return tx.deletedRecord.deleteMany({ where: { kind: "PLOT", recordId: plotId } });
}

/** แปลงที่ถูกลบแล้วของชาวไร่ในความดูแล (หน้าถังขยะ) ใหม่สุดก่อน */
export function listDeleted(farmerIds: string[], season: string | undefined, take: number) {
  return prisma.plot.findMany({
    where: { farmerId: { in: farmerIds }, deletedAt: { not: null }, ...(season ? { season } : {}) },
    orderBy: [{ deletedAt: "desc" }, { id: "desc" }],
    take,
    select: { ...summarySelect, deletedAt: true, deletedBy: true },
  });
}

export function rememberDeleted(
  tx: Tx,
  data: { plotId: string; farmerId: string; season: string },
) {
  return tx.deletedRecord.upsert({
    where: { kind_recordId: { kind: "PLOT", recordId: data.plotId } },
    create: { kind: "PLOT", recordId: data.plotId, farmerId: data.farmerId, season: data.season },
    update: { farmerId: data.farmerId, season: data.season, deletedAt: new Date() },
  });
}

export function setPhoto(id: string, photoUrl: string) {
  return prisma.plot.update({ where: { id, deletedAt: null }, data: { photoUrl } });
}
