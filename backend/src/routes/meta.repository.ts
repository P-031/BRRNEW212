import { prisma } from "../db/prisma";
import { livePlot } from "../plot/live";

export function loadOptionsAndPlaces() {
  return Promise.all([
    prisma.fromOption.findMany({ orderBy: [{ group: "asc" }, { sort: "asc" }, { label: "asc" }] }),
    prisma.place.findMany(),
  ]);
}

export function listRecentPlots(farmerIds: string[]) {
  return prisma.plot.findMany({
    where: { farmerId: { in: farmerIds }, ...livePlot },
    select: { id: true, name: true },
    orderBy: { updatedAt: "desc" },
    take: 300,
  });
}
