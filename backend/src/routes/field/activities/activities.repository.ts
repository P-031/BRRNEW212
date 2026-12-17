import { Prisma } from "@prisma/client";
import { prisma } from "../../../db/prisma";
import type { Tx } from "../shared/db";

export function listPage(
  farmerIds: string[],
  cursor: { createdAt: Date; id: string } | undefined,
  limit: number,
) {
  const where: Prisma.PlotActivityWhereInput = {
    plot: { farmerId: { in: farmerIds }, deletedAt: null },
    ...(cursor
      ? {
          OR: [
            { createdAt: { lt: cursor.createdAt } },
            { AND: [{ createdAt: cursor.createdAt }, { id: { lt: cursor.id } }] },
          ],
        }
      : {}),
  };
  return prisma.plotActivity.findMany({
    where,
    orderBy: [{ createdAt: "desc" }, { id: "desc" }],
    take: limit + 1,
  });
}

export function listByPlot(plotId: string) {
  return prisma.plotActivity.findMany({
    where: { plotId },
    orderBy: { createdAt: "desc" },
  });
}

export function findById(id: string) {
  return prisma.plotActivity.findUnique({ where: { id } });
}

export function findOrThrow(id: string, tx: Tx | typeof prisma = prisma) {
  return tx.plotActivity.findUniqueOrThrow({ where: { id } });
}

export function create(
  tx: Tx,
  data: {
    id: string;
    plotId: string;
    plantedAt: Date | null;
    detailPending: boolean;
    photoCount: number;
    detail: Record<string, unknown>;
  },
) {
  return tx.plotActivity.create({
    data: { ...data, detail: data.detail as Prisma.InputJsonValue },
  });
}

export function setPlantedAt(tx: Tx, plotId: string, version: number, plantedAt: Date) {
  return tx.plot.updateMany({
    where: { id: plotId, version, deletedAt: null },
    data: { plantedAt, version: { increment: 1 } },
  });
}

export function updateFields(
  tx: Tx,
  id: string,
  version: number,
  data: {
    plantedAt?: Date;
    detailPending?: boolean;
    photoCount?: number;
    detail?: Record<string, unknown>;
  },
) {
  return tx.plotActivity.updateMany({
    where: { id, version },
    data: {
      plantedAt: data.plantedAt,
      detailPending: data.detailPending,
      photoCount: data.photoCount,
      detail: data.detail as Prisma.InputJsonValue | undefined,
      version: { increment: 1 },
    },
  });
}

export function deleteMany(tx: Tx, id: string, version: number | undefined) {
  return tx.plotActivity.deleteMany({
    where: { id, ...(version ? { version } : {}) },
  });
}

export function tombstone(
  tx: Tx,
  data: { recordId: string; farmerId: string; plotId: string; season: string },
) {
  return tx.deletedRecord.create({
    data: {
      kind: "ACTIVITY",
      recordId: data.recordId,
      farmerId: data.farmerId,
      plotId: data.plotId,
      season: data.season,
    },
  });
}

export function listPhotos(activityId: string) {
  return prisma.activityPhoto.findMany({
    where: { activityId },
    orderBy: { createdAt: "asc" },
  });
}

export function countPhotos(activityId: string) {
  return prisma.activityPhoto.count({ where: { activityId } });
}

export function addPhoto(activityId: string, url: string) {
  return prisma.activityPhoto.create({ data: { activityId, url } });
}
