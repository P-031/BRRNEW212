import { prisma } from "../db/prisma";

export function loadOptionsAndPlaces() {
  return Promise.all([
    prisma.fromOption.findMany({ orderBy: [{ group: "asc" }, { sort: "asc" }, { label: "asc" }] }),
    prisma.place.findMany(),
  ]);
}

export function listRecentPlots(farmerIds: string[]) {
  return prisma.plot.findMany({
    where: { farmerId: { in: farmerIds } },
    select: { id: true, name: true },
    orderBy: { updatedAt: "desc" },
    take: 300,
  });
}
