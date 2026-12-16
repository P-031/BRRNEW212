import type { TaskKind } from "@prisma/client";
import { prisma } from "../../../db/prisma";
import type { Tx } from "../shared/db";

export function listByPlot(plotId: string) {
  return prisma.fieldTask.findMany({
    where: { plotId },
    orderBy: [{ date: "asc" }, { id: "asc" }],
  });
}

export function findById(id: string) {
  return prisma.fieldTask.findUnique({ where: { id } });
}

export function create(data: { id: string; plotId: string; kind: TaskKind; date: Date; done: boolean }) {
  return prisma.fieldTask.create({ data });
}

export function updateFields(
  id: string,
  version: number,
  data: { kind?: TaskKind; date?: Date; done?: boolean },
) {
  return prisma.fieldTask.updateMany({
    where: { id, version },
    data: {
      kind: data.kind,
      date: data.date,
      done: data.done,
      version: { increment: 1 },
    },
  });
}

export function findOrThrow(id: string) {
  return prisma.fieldTask.findUniqueOrThrow({ where: { id } });
}

export function deleteMany(tx: Tx, id: string, version: number | undefined) {
  return tx.fieldTask.deleteMany({ where: { id, ...(version ? { version } : {}) } });
}

export function tombstone(
  tx: Tx,
  data: { recordId: string; farmerId: string; plotId: string; season: string },
) {
  return tx.deletedRecord.create({
    data: { kind: "TASK", recordId: data.recordId, farmerId: data.farmerId, plotId: data.plotId, season: data.season },
  });
}
