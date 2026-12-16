import { prisma } from "../../../db/prisma";
import type { Tx } from "../shared/db";

export function listByPlot(plotId: string) {
  return prisma.yieldRecord.findMany({
    where: { plotId },
    orderBy: { createdAt: "desc" },
  });
}

export function findById(id: string) {
  return prisma.yieldRecord.findUnique({ where: { id } });
}

export function create(data: { id: string; plotId: string; season: string; weightTons: number }) {
  return prisma.yieldRecord.create({ data });
}

export function updateFields(id: string, version: number, data: { season?: string; weightTons?: number }) {
  return prisma.yieldRecord.updateMany({
    where: { id, version },
    data: { season: data.season, weightTons: data.weightTons, version: { increment: 1 } },
  });
}

export function findOrThrow(id: string) {
  return prisma.yieldRecord.findUniqueOrThrow({ where: { id } });
}

export function deleteMany(tx: Tx, id: string, version: number | undefined) {
  return tx.yieldRecord.deleteMany({ where: { id, ...(version ? { version } : {}) } });
}

export function tombstone(
  tx: Tx,
  data: { recordId: string; farmerId: string; plotId: string; season: string },
) {
  return tx.deletedRecord.create({
    data: { kind: "YIELD", recordId: data.recordId, farmerId: data.farmerId, plotId: data.plotId, season: data.season },
  });
}
