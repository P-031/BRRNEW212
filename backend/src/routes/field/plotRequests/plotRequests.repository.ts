import { Prisma } from "@prisma/client";
import { prisma } from "../../../db/prisma";
import type { Tx } from "../shared/db";

export function create(data: {
  plotId: string;
  kind: string;
  value: string;
  requester: string;
  payload: Record<string, string | undefined>;
}) {
  return prisma.plotRequest.create({
    data: {
      plotId: data.plotId,
      kind: data.kind,
      value: data.value,
      status: "รออนุมัติ",
      requester: data.requester,
      payload: data.payload as Prisma.InputJsonValue,
    },
  });
}

/** คำขอจากชาวไร่ที่เพิ่งวัดแปลง — อยู่ใน transaction เดียวกับแถวแปลง */
export function createMeasureRequest(
  tx: Tx,
  data: { plotId: string; requester: string },
) {
  return tx.plotRequest.create({
    data: {
      plotId: data.plotId,
      kind: "measure",
      value: "วัดพื้นที่ใหม่",
      status: "รออนุมัติ",
      requester: data.requester,
      payload: {},
    },
  });
}

export function officersOf(farmerId: string) {
  return prisma.farmerCare.findMany({
    where: { farmerId },
    select: { officerId: true },
  });
}

export function listForFarmers(
  farmerIds: string[],
  cursor: { createdAt: Date; id: string } | undefined,
  take: number,
) {
  return prisma.plotRequest.findMany({
    where: {
      plot: { farmerId: { in: farmerIds }, deletedAt: null },
      ...(cursor
        ? {
            OR: [
              { createdAt: { lt: cursor.createdAt } },
              { createdAt: cursor.createdAt, id: { lt: cursor.id } },
            ],
          }
        : {}),
    },
    orderBy: [{ createdAt: "desc" }, { id: "desc" }],
    take,
    include: {
      plot: {
        select: {
          name: true,
          season: true,
          areaSqm: true,
          farmer: { select: { displayName: true } },
        },
      },
    },
  });
}

export function findById(id: string) {
  return prisma.plotRequest.findUnique({
    where: { id },
    include: { plot: { select: { name: true, season: true, farmerId: true } } },
  });
}

export function lockPending(tx: Tx, id: string, status: string) {
  return tx.plotRequest.updateMany({
    where: { id, status: "รออนุมัติ" },
    data: { status },
  });
}

export function findSaved(tx: Tx, id: string) {
  return tx.plotRequest.findUniqueOrThrow({
    where: { id },
    include: { plot: { select: { name: true, season: true } } },
  });
}

export function updatePlot(tx: Tx, plotId: string, data: Prisma.PlotUpdateInput) {
  // แปลงที่ถูกลบแล้ว (soft) ห้ามแก้ — ถ้าถูกลบระหว่างอนุมัติจะได้ P2025 แล้วทรานแซกชันย้อนกลับ
  return tx.plot.update({ where: { id: plotId, deletedAt: null }, data });
}

export function findFarmer(tx: Tx, id: string) {
  return tx.user.findUnique({ where: { id } });
}

export function findCare(tx: Tx, officerId: string, farmerId: string) {
  return tx.farmerCare.findUnique({
    where: { officerId_farmerId: { officerId, farmerId } },
  });
}

/** tombstone ของเจ้าของเดิม + ปีเดิม ใช้ทั้งตอนเปลี่ยนเจ้าของและเปลี่ยนปีการผลิต */
export function rememberPreviousFarmer(
  tx: Tx,
  plot: { id: string; farmerId: string; season: string },
) {
  return tx.deletedRecord.upsert({
    where: { kind_recordId: { kind: "PLOT", recordId: plot.id } },
    create: {
      kind: "PLOT",
      recordId: plot.id,
      farmerId: plot.farmerId,
      season: plot.season,
    },
    update: {
      farmerId: plot.farmerId,
      season: plot.season,
      deletedAt: new Date(),
    },
  });
}
