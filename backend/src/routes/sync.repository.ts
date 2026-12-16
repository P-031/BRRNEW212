import { prisma } from "../db/prisma";
import { summarySelect } from "../plot/plotAccess";

export function loadChanges(farmerIds: string[], season: string, since: Date | undefined) {
  const changed = since ? { gt: since } : undefined;
  return Promise.all([
    prisma.plot.findMany({
      where: { farmerId: { in: farmerIds }, season, updatedAt: changed },
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
      select: summarySelect,
    }),
    prisma.yieldRecord.findMany({
      where: { plot: { farmerId: { in: farmerIds }, season }, updatedAt: changed },
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
      include: { plot: { select: { areaSqm: true } } },
    }),
    prisma.fieldTask.findMany({
      where: { plot: { farmerId: { in: farmerIds }, season }, updatedAt: changed },
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
    }),
    prisma.plotActivity.findMany({
      where: { plot: { farmerId: { in: farmerIds }, season }, updatedAt: changed },
      orderBy: [{ updatedAt: "asc" }, { id: "asc" }],
    }),
    since
      ? prisma.deletedRecord.findMany({
          where: { farmerId: { in: farmerIds }, season, deletedAt: { gt: since } },
          orderBy: { deletedAt: "asc" },
        })
      : Promise.resolve([]),
  ]);
}
