import { z } from "zod";
import type { LatLng } from "../../../plot/area";
import { readBoundaries } from "../../../plot/boundary";
import { decodeCursor, encodeCursor } from "../../../plot/cursor";
import { HttpError } from "../../../http/http";
import { farmerIdsForList, visiblePlot } from "../../../plot/plotAccess";
import type { AuthUser } from "../../../auth/types";
import { transaction } from "../shared/db";
import { notifyUsers } from "../notifications/notifications.repository";
import { findOption } from "../shared/options.repository";
import {
  create,
  findById,
  findCare,
  findFarmer,
  findSaved,
  listForFarmers,
  lockPending,
  officersOf,
  rememberPreviousFarmer,
  updatePlot,
} from "./plotRequests.repository";
import { field, queryText } from "../shared/common";
import { created, ok } from "../shared/reply";
import { forgetPlotDetail } from "../plots/plotDetailCache";
import { forgetPlotList } from "../plots/plotListCache";
import { forgetYearCounts } from "../plots/yearCountsCache";

const plotRequestBody = z.object({
  kind: z.enum(["status", "edit", "group"]),
  value: z.string().trim().min(1).max(200).optional(),
  reason: z.string().trim().max(200).optional(),
  canePlantMode: z.string().trim().max(80).optional(),
  caneTypeNew: z.string().trim().max(80).optional(),
  newPlotCode: z.string().trim().regex(/^\d{1,10}$/, "รหัสแปลงต้องเป็นตัวเลข").optional(),
  newFarmer: z.string().trim().max(120).optional(),
  newFarmerId: z.string().trim().min(1).max(64).optional(),
  newProductionYear: z.string().trim().max(20).optional(),
  newZone: z.string().trim().max(120).optional(),
  maintainGroup: z.string().trim().max(120).optional(),
  harvestGroup: z.string().trim().max(120).optional(),
});

const decideBody = z.object({ status: z.string().trim().min(1).max(80) });

const requestKindLabel: Record<string, string> = {
  status: "สถานะแปลง",
  edit: "แก้ไขแปลง",
  group: "กลุ่มแปลง",
  measure: "นำส่งแปลงใหม่",
};

function payloadText(payload: unknown, key: string): string | undefined {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) return undefined;
  const value = (payload as Record<string, unknown>)[key];
  return typeof value === "string" && value.trim() !== "" ? value.trim() : undefined;
}

function plotRequestJson(
  row: {
    id: string;
    plotId: string;
    kind: string;
    status: string;
    requester: string | null;
    payload: unknown;
    createdAt: Date;
    plot: {
      name: string;
      season: string;
      areaSqm?: number;
      farmer?: { displayName: string } | null;
    };
  },
  outline: LatLng[],
) {
  return {
    id: row.id,
    plotId: row.plotId,
    plotName: row.plot.name,
    productionYear: row.plot.season === "" ? null : row.plot.season,
    farmerName: row.plot.farmer?.displayName,
    areaSqm: row.plot.areaSqm,
    requester: row.requester,
    kind: row.kind,
    payload: row.payload ?? {},
    status: row.status,
    createdAt: row.createdAt.toISOString(),
    outline,
  };
}

export async function createPlotRequest(user: AuthUser, plotId: string, body: unknown) {
  const plot = await visiblePlot(user, plotId);
  const input = plotRequestBody.parse(body);
  if (input.kind === "status") {
    if (!input.value) throw new HttpError(400, "ยังไม่ได้เลือกสถานะ");
    const allowed = await findOption("plotStatuses", input.value);
    if (!allowed) throw new HttpError(400, "สถานะไม่อยู่ในตัวเลือก");
  }
  if (input.kind === "group") {
    if (!input.maintainGroup && !input.harvestGroup) {
      throw new HttpError(400, "ยังไม่ได้เลือกกลุ่ม");
    }
    for (const label of [input.maintainGroup, input.harvestGroup]) {
      if (!label) continue;
      const allowed = await findOption("caneGroups", label);
      if (!allowed) throw new HttpError(400, "กลุ่มไม่อยู่ในตัวเลือก");
    }
  }
  if (input.kind === "edit") {
    for (const [group, label] of [
      ["productionYears", input.newProductionYear],
      ["zones", input.newZone],
    ] as const) {
      if (!label) continue;
      const allowed = await findOption(group, label);
      if (!allowed) throw new HttpError(400, "ค่าที่ขอเปลี่ยนไม่อยู่ในตัวเลือก");
    }
  }
  const payload = Object.fromEntries(
    Object.entries({
      value: input.value,
      reason: input.reason,
      canePlantMode: input.canePlantMode,
      caneTypeNew: input.caneTypeNew,
      newPlotCode: input.newPlotCode,
      newFarmer: input.newFarmer,
      newFarmerId: input.newFarmerId,
      newProductionYear: input.newProductionYear,
      newZone: input.newZone,
      maintainGroup: input.maintainGroup,
      harvestGroup: input.harvestGroup,
    }).filter((entry) => entry[1] !== undefined),
  );
  const row = await create({
    plotId,
    kind: input.kind,
    value: input.value ?? "",
    requester: user.displayName,
    payload,
  });
  const officers = await officersOf(plot.farmerId);
  await notifyUsers(
    officers.map((item) => item.officerId).filter((id) => id !== user.id),
    "มีคำขอใหม่",
    `${user.displayName}ส่งคำขอ${requestKindLabel[input.kind] ?? ""} แปลง ${plot.name}`,
    row.id,
  );
  return created({ id: row.id, kind: row.kind, value: row.value, status: row.status });
}

export async function listPlotRequests(user: AuthUser, query: unknown) {
  const limit = z.coerce.number().int().min(1).max(500).default(500).parse(queryText(field(query, "limit")) || undefined);
  const cursorText = queryText(field(query, "cursor"));
  const cursor = cursorText ? decodeCursor(cursorText) : undefined;
  const farmerIds = await farmerIdsForList(user, undefined);
  if (farmerIds.length === 0) return ok({ items: [], nextCursor: null });
  const rows = await listForFarmers(farmerIds, cursor, limit + 1);
  const page = rows.slice(0, limit);
  const last = page[page.length - 1];
  const outlines = await readBoundaries(page.map((row) => row.plotId));
  return ok({
    items: page.map((row) => plotRequestJson(row, outlines.get(row.plotId) ?? [])),
    nextCursor: rows.length > limit && last ? encodeCursor(last.createdAt, last.id) : null,
  });
}

export async function decidePlotRequest(user: AuthUser, requestId: string, body: unknown) {
  if (user.role !== "OFFICER") throw new HttpError(403, "เฉพาะเจ้าหน้าที่ที่เปลี่ยนสถานะคำขอได้");
  const input = decideBody.parse(body);
  const allowed = await findOption("parcelStatuses", input.status);
  if (!allowed) throw new HttpError(400, "สถานะไม่อยู่ในตัวเลือก");

  const existing = await findById(requestId);
  if (!existing) throw new HttpError(404, "ไม่พบคำขอ");
  if (existing.status !== "รออนุมัติ") throw new HttpError(409, "คำขอนี้ตัดสินไปแล้ว");
  await visiblePlot(user, existing.plotId);

  const saved = await transaction(async (tx) => {
    const locked = await lockPending(tx, requestId, input.status);
    if (locked.count === 0) throw new HttpError(409, "คำขอนี้ตัดสินไปแล้ว");
    const updated = await findSaved(tx, requestId);
    if (input.status === "อนุมัติ" && existing.kind === "measure") {
      await updatePlot(tx, existing.plotId, { published: true, version: { increment: 1 } });
    }
    if (input.status === "อนุมัติ" && existing.kind === "status" && existing.value) {
      await updatePlot(tx, existing.plotId, { status: existing.value, version: { increment: 1 } });
    }
    if (input.status === "อนุมัติ" && existing.kind === "edit") {
      const caneType = payloadText(existing.payload, "caneTypeNew");
      const farmerId = payloadText(existing.payload, "newFarmerId");
      const code = payloadText(existing.payload, "newPlotCode");
      const year = payloadText(existing.payload, "newProductionYear");
      const zone = payloadText(existing.payload, "newZone");
      if (farmerId) {
        const farmer = await findFarmer(tx, farmerId);
        if (!farmer || farmer.role !== "FARMER") throw new HttpError(400, "ไม่พบชาวไร่คนใหม่");
        const link = await findCare(tx, user.id, farmerId);
        if (!link) throw new HttpError(400, "ชาวไร่คนนี้ไม่อยู่ในความดูแล");
      }
      // เปลี่ยนเจ้าของ หรือเปลี่ยนปีการผลิต: เขียน tombstone ของเจ้าของเดิม/ปีเดิม
      // ให้เครื่องที่ถือชุดข้อมูลเดิมลบแปลงนี้ออก (ฝั่งอ่านตัด id ที่ยังมองเห็นอยู่ออกเองใน deletedSince / sync)
      const movedFarmer = farmerId !== undefined && farmerId !== existing.plot.farmerId;
      const movedSeason = year !== undefined && year !== existing.plot.season;
      if (movedFarmer || movedSeason) {
        await rememberPreviousFarmer(tx, {
          id: existing.plotId,
          farmerId: existing.plot.farmerId,
          season: existing.plot.season,
        });
      }
      if (caneType || farmerId || code || year || zone) {
        const land = existing.plot.name.replace(/\s*#\d+\s*$/, "");
        await updatePlot(tx, existing.plotId, {
          caneType,
          name: code ? `${land} #${code}` : undefined,
          farmer: farmerId ? { connect: { id: farmerId } } : undefined,
          season: year,
          zone,
          version: { increment: 1 },
        });
      }
    }
    if (input.status === "อนุมัติ" && existing.kind === "group") {
      const maintainGroup = payloadText(existing.payload, "maintainGroup");
      const harvestGroup = payloadText(existing.payload, "harvestGroup");
      if (maintainGroup || harvestGroup) {
        await updatePlot(tx, existing.plotId, {
          maintainGroup,
          harvestGroup,
          version: { increment: 1 },
        });
      }
    }
    return updated;
  });

  const nextYear = payloadText(existing.payload, "newProductionYear");
  const nextFarmerId = payloadText(existing.payload, "newFarmerId");
  const countsChanged =
    input.status === "อนุมัติ" &&
    (existing.kind === "measure" ||
      (existing.kind === "edit" &&
        ((nextYear !== undefined && nextYear !== existing.plot.season) ||
          (nextFarmerId !== undefined && nextFarmerId !== existing.plot.farmerId))));
  if (input.status === "อนุมัติ") {
    await forgetPlotDetail(existing.plotId);
    await forgetPlotList();
  }
  if (countsChanged) await forgetYearCounts();

  await notifyUsers(
    [existing.plot.farmerId].filter((id) => id !== user.id),
    input.status === "อนุมัติ" ? "คำขอได้รับอนุมัติ" : "คำขอไม่ผ่าน",
    `คำขอ${requestKindLabel[existing.kind] ?? ""} แปลง ${existing.plot.name} ${input.status}`,
    existing.id,
  );

  const outlines = await readBoundaries([saved.plotId]);
  return ok(plotRequestJson(saved, outlines.get(saved.plotId) ?? []));
}
