import { Prisma } from "@prisma/client";
import type { LatLng } from "../../../plot/area";
import { overlappingPlots } from "../../../plot/boundary";
import { prisma } from "../../../db/prisma";
import type { Tx } from "../shared/db";

export function officerCaresFor(officerId: string, farmerId: string) {
  return prisma.farmerCare.findUnique({
    where: { officerId_farmerId: { officerId, farmerId } },
  });
}

export function findOwner(id: string) {
  return prisma.plot.findUnique({ where: { id }, select: { farmerId: true } });
}

export function findForDelete(id: string) {
  return prisma.plot.findUnique({
    where: { id },
    select: { farmerId: true, season: true, published: true },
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

export function updateFields(tx: Tx, id: string, version: number, data: Prisma.PlotUpdateManyMutationInput) {
  return tx.plot.updateMany({ where: { id, version }, data });
}

export function deleteMany(tx: Tx, id: string, version: number | undefined) {
  return tx.plot.deleteMany({ where: { id, ...(version ? { version } : {}) } });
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
  return prisma.plot.update({ where: { id }, data: { photoUrl } });
}
