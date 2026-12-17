import { Prisma } from "@prisma/client";
import { prisma } from "../../../db/prisma";
import { dropAliveTombstones, livePlot } from "../../../plot/live";
import { summarySelect } from "../../../plot/plotAccess";

export function distinctSeasons(farmerIds: string[] | null) {
  return prisma.plot.findMany({
    where:
      farmerIds === null
        ? { published: true, ...livePlot }
        : { published: true, ...livePlot, farmerId: { in: farmerIds } },
    distinct: ["season"],
    select: { season: true },
    orderBy: { season: "desc" },
  });
}

export function countBySeason(farmerIds: string[] | null) {
  return prisma.plot.groupBy({
    by: ["season"],
    where:
      farmerIds === null
        ? { published: true, ...livePlot }
        : { published: true, ...livePlot, farmerId: { in: farmerIds } },
    _count: { _all: true },
    orderBy: { season: "desc" },
  });
}

export async function search(input: {
  farmerIds: string[] | null;
  season?: string;
  years: string[];
  includeBlank: boolean;
  zones: string[];
  caneTypes: string[];
  planted?: string;
  groupKind?: string;
  search?: string;
  cursor?: { createdAt: Date; id: string };
  limit: number;
}) {
  const and: Prisma.PlotWhereInput[] = [{ published: true }, livePlot];
  if (input.farmerIds !== null) and.push({ farmerId: { in: input.farmerIds } });
  if (input.season) and.push({ season: input.season });
  else if (input.years.length > 0 || input.includeBlank) {
    const yearOr: Prisma.PlotWhereInput[] = [];
    if (input.years.length > 0) yearOr.push({ season: { in: input.years } });
    if (input.includeBlank) yearOr.push({ season: "" });
    and.push({ OR: yearOr });
  }
  if (input.zones.length > 0) and.push({ zone: { in: input.zones } });
  if (input.caneTypes.length > 0) and.push({ caneType: { in: input.caneTypes } });
  if (input.planted === "1") and.push({ caneType: { not: "" } });
  if (input.planted === "0") and.push({ OR: [{ caneType: null }, { caneType: "" }] });
  if (input.groupKind === "harvest" || input.groupKind === "maintain") {
    const word = input.groupKind === "harvest" ? "ตัด" : "บำรุง";
    and.push({
      OR: [
        { groupKind: input.groupKind },
        { caneGroup: { contains: word } },
        { maintainGroup: { contains: word } },
        { harvestGroup: { contains: word } },
      ],
    });
  }
  if (input.search) {
    and.push({
      OR: [
        { name: { contains: input.search, mode: "insensitive" } },
        { rootNo: { contains: input.search, mode: "insensitive" } },
        { sequenceNo: { contains: input.search, mode: "insensitive" } },
        { farmer: { displayName: { contains: input.search, mode: "insensitive" } } },
        { farmer: { username: { contains: input.search, mode: "insensitive" } } },
      ],
    });
  }

  const filtered: Prisma.PlotWhereInput = { AND: and };
  const where: Prisma.PlotWhereInput = input.cursor
    ? {
        AND: [
          filtered,
          {
            OR: [
              { createdAt: { lt: input.cursor.createdAt } },
              { AND: [{ createdAt: input.cursor.createdAt }, { id: { lt: input.cursor.id } }] },
            ],
          },
        ],
      }
    : filtered;

  const [total, plots] = await Promise.all([
    prisma.plot.count({ where: filtered }),
    prisma.plot.findMany({
      where,
      orderBy: [{ createdAt: "desc" }, { id: "desc" }],
      take: input.limit + 1,
      select: summarySelect,
    }),
  ]);
  return { total, plots };
}

/**
 * tombstone ของแปลงในปีนั้นหลัง since — ตัด id ที่ยังมีชีวิตอยู่และผู้เรียกยังมองเห็นออก
 * (เช่น เปลี่ยนเจ้าของแล้วดู scope=all) กันแอปลบแปลงที่ยังอยู่ทิ้ง
 */
export async function deletedSince(season: string, since: Date, farmerIds: string[] | null) {
  const rows = await prisma.deletedRecord.findMany({
    where: {
      kind: "PLOT",
      season,
      deletedAt: { gt: since },
      ...(farmerIds ? { farmerId: { in: farmerIds } } : {}),
    },
    select: { recordId: true },
  });
  if (rows.length === 0) return rows;
  const alive = await prisma.plot.findMany({
    where: {
      id: { in: rows.map((row) => row.recordId) },
      season,
      published: true,
      ...livePlot,
      ...(farmerIds ? { farmerId: { in: farmerIds } } : {}),
    },
    select: { id: true },
  });
  return dropAliveTombstones(rows, alive.map((plot) => plot.id));
}

export function listSurveys(plotId: string) {
  return prisma.plotSurvey.findMany({
    where: { plotId },
    orderBy: { createdAt: "desc" },
  });
}
