import { Prisma } from "@prisma/client";
import { prisma } from "../../../db/prisma";
import type { Tx } from "../shared/db";

export function listRisks(farmerIds: string[]) {
  return prisma.riskPoint.findMany({
    where: { plot: { farmerId: { in: farmerIds }, deletedAt: null } },
  });
}

export function upsertRisk(
  plotId: string,
  data: { type: string; name: string | null; note: string | null; severity: number | null },
) {
  return prisma.riskPoint.upsert({
    where: { plotId },
    create: { plotId, ...data },
    update: data,
  });
}

export function upsertProject(
  plotId: string,
  data: { items: string[]; choices: Record<string, string>; passed: boolean },
) {
  const choices = data.choices as Prisma.InputJsonValue;
  return prisma.plotProject.upsert({
    where: { plotId },
    create: { plotId, items: data.items, choices, passed: data.passed },
    update: { items: data.items, choices, passed: data.passed },
  });
}

export function upsertConfirm(
  plotId: string,
  data: {
    targetYear: string;
    status: string;
    note: string | null;
    photoCount: number;
    recordedBy: string | null;
  },
) {
  return prisma.plotConfirm.upsert({
    where: { plotId },
    create: { plotId, ...data },
    update: data,
  });
}

export function upsertCut(
  tx: Tx,
  plotId: string,
  data: {
    status: string;
    statusCode: string | null;
    startDate: Date | null;
    endDate: Date | null;
    estimateTons: number | null;
    cutCaneTons: number | null;
  },
) {
  return tx.plotCut.upsert({
    where: { plotId },
    create: { plotId, ...data },
    update: data,
  });
}

export function setCutStatus(tx: Tx, plotId: string, version: number, status: string) {
  return tx.plot.updateMany({
    where: { id: plotId, version, deletedAt: null },
    data: { cutStatus: status, version: { increment: 1 } },
  });
}
