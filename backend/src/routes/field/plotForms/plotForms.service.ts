import { z } from "zod";
import { HttpError } from "../../../http/http";
import { versionConflict } from "../../../plot/offline";
import { farmerIdsForList, toDetail, visiblePlot } from "../../../plot/plotAccess";
import { cutStatuses } from "../../../plot/serialize";
import type { AuthUser } from "../../../auth/types";
import { parseDate } from "../shared/common";
import { transaction } from "../shared/db";
import { findOption } from "../shared/options.repository";
import {
  listRisks,
  setCutStatus,
  upsertConfirm,
  upsertCut,
  upsertProject,
  upsertRisk,
} from "./plotForms.repository";
import { forgetPlotDetail } from "../plots/plotDetailCache";
import { forgetPlotList } from "../plots/plotListCache";
import { ok } from "../shared/reply";

function riskJson(row: {
  plotId: string;
  type: string;
  name: string | null;
  note: string | null;
  severity: number | null;
  updatedAt: Date;
}) {
  return {
    plotId: row.plotId,
    type: row.type,
    name: row.name,
    severity: row.severity,
    note: row.note,
    updatedAt: row.updatedAt.toISOString(),
  };
}

const riskBody = z.object({
  type: z.string().trim().min(1).max(80),
  name: z.string().trim().max(200).nullish(),
  note: z.string().trim().max(500).nullish(),
  severity: z.number().int().min(1).max(5).nullish(),
});

const dayText = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).nullish();
const tonsText = z.string().trim().max(20).nullish();

function dayOrNull(value: string | null | undefined): Date | null | undefined {
  if (value == null) return value;
  return parseDate(value);
}

function tonsOrNull(value: string | null | undefined): number | null | undefined {
  if (value == null) return value;
  if (value === "") return null;
  const n = Number(value);
  if (!Number.isFinite(n) || n < 0) throw new HttpError(400, "จำนวนตันไม่ถูกต้อง");
  return n;
}

function isoDay(value: Date | null): string | null {
  if (!value) return null;
  return value.toISOString().slice(0, 10);
}

const projectBody = z.object({
  items: z.array(z.string().trim().min(1).max(120)).max(30),
  choices: z.record(z.string().max(80), z.string().max(80)).optional(),
  passed: z.boolean(),
});

const confirmBody = z.object({
  targetYear: z.string().trim().min(1).max(80),
  status: z.string().trim().min(1).max(80),
  note: z.string().trim().max(500).nullish(),
  photoCount: z.number().int().min(0).max(10).default(0),
  recordedBy: z.string().trim().max(120).nullish(),
});

const cutBody = z.object({
  status: z.string().trim().min(1).max(80),
  statusCode: z.string().trim().max(8).nullish(),
  startDate: dayText,
  endDate: dayText,
  estimateTons: tonsText,
  cutCaneTons: tonsText,
});

export async function listRiskPoints(user: AuthUser) {
  const farmerIds = await farmerIdsForList(user, undefined);
  if (farmerIds.length === 0) return ok({ items: [] });
  const rows = await listRisks(farmerIds);
  return ok({ items: rows.map(riskJson) });
}

export async function saveRiskPoint(user: AuthUser, plotId: string, body: unknown) {
  const plot = await visiblePlot(user, plotId);
  const input = riskBody.parse(body);
  const existing = await findOption("riskLevels", input.type);
  if (!existing) throw new HttpError(400, "ประเภทจุดเสี่ยงไม่อยู่ในตัวเลือก");

  const row = await upsertRisk(plot.id, {
    type: input.type,
    name: input.name ?? null,
    note: input.note ?? null,
    severity: input.severity ?? null,
  });
  return ok(riskJson(row));
}

export async function saveProject(user: AuthUser, plotId: string, body: unknown) {
  const plot = await visiblePlot(user, plotId);
  const input = projectBody.parse(body);
  const row = await upsertProject(plot.id, {
    items: input.items,
    choices: input.choices ?? {},
    passed: input.passed,
  });
  return ok({
    plotId: row.plotId,
    items: row.items,
    choices: row.choices ?? {},
    passed: row.passed,
    updatedAt: row.updatedAt.toISOString(),
  });
}

export async function saveConfirm(user: AuthUser, plotId: string, body: unknown) {
  const plot = await visiblePlot(user, plotId);
  const input = confirmBody.parse(body);
  const row = await upsertConfirm(plot.id, {
    targetYear: input.targetYear,
    status: input.status,
    note: input.note ?? null,
    photoCount: input.photoCount,
    recordedBy: input.recordedBy ?? null,
  });
  return ok({
    plotId: row.plotId,
    targetYear: row.targetYear,
    status: row.status,
    note: row.note,
    photoCount: row.photoCount,
    recordedBy: row.recordedBy,
    updatedAt: row.updatedAt.toISOString(),
  });
}

export async function saveCut(user: AuthUser, plotId: string, body: unknown) {
  const plot = await visiblePlot(user, plotId);
  const input = cutBody.parse(body);
  const estimateTons = tonsOrNull(input.estimateTons);
  const cutCaneTons = tonsOrNull(input.cutCaneTons);
  const known = (cutStatuses as readonly string[]).includes(input.status);
  const row = await transaction(async (tx) => {
    const saved = await upsertCut(tx, plot.id, {
      status: input.status,
      statusCode: input.statusCode ?? null,
      startDate: dayOrNull(input.startDate) ?? null,
      endDate: dayOrNull(input.endDate) ?? null,
      estimateTons: estimateTons ?? null,
      cutCaneTons: cutCaneTons ?? null,
    });
    if (known) {
      const updated = await setCutStatus(tx, plot.id, plot.version, input.status);
      if (updated.count === 0) throw versionConflict(await toDetail(plot));
    }
    return saved;
  });
  if (known) {
    await forgetPlotDetail(plot.id);
    if (plot.published) await forgetPlotList();
  }
  return ok({
    plotId: row.plotId,
    status: row.status,
    statusCode: row.statusCode,
    startDate: isoDay(row.startDate),
    endDate: isoDay(row.endDate),
    estimateTons: row.estimateTons,
    cutCaneTons: row.cutCaneTons,
    updatedAt: row.updatedAt.toISOString(),
  });
}
