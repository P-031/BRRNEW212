import { randomUUID } from "node:crypto";
import { z } from "zod";
import { activityPhotoJson, assertPhotoSlot } from "../../../plot/activityPhoto";
import { decodeCursor, encodeCursor } from "../../../plot/cursor";
import { HttpError } from "../../../http/http";
import { baseVersion, refuseDeleted, versionConflict, versionQuery, wasDeletedBy } from "../../../plot/offline";
import { farmerIdsForList, toDetail, viewablePlot, visiblePlot } from "../../../plot/plotAccess";
import { activityJson } from "../../../plot/serialize";
import type { AuthUser } from "../../../auth/types";
import { savePhoto } from "../../../http/upload";
import { field, parseDate, queryText } from "../shared/common";
import { transaction } from "../shared/db";
import {
  addPhoto,
  countPhotos,
  create,
  deleteMany,
  findById,
  findOrThrow,
  listByPlot,
  listPage,
  listPhotos,
  setPlantedAt,
  tombstone,
  updateFields,
} from "./activities.repository";
import { forgetPlotDetail } from "../plots/plotDetailCache";
import { forgetPlotList } from "../plots/plotListCache";
import { created, noContent, ok } from "../shared/reply";

const activityBody = z
  .object({
    id: z.string().trim().min(1).max(80).optional(),
    plantedAt: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
    detailPending: z.boolean().default(false),
    photoCount: z.number().int().min(0).max(3).default(0),
  })
  .passthrough();

const updateActivityBody = z
  .object({
    version: baseVersion,
    plantedAt: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).optional(),
    detailPending: z.boolean().optional(),
    photoCount: z.number().int().min(0).max(3).optional(),
  })
  .passthrough()
  .refine((value) => Object.keys(value).some((key) => key !== "version"), {
    message: "ไม่มีข้อมูลที่ให้แก้ไข",
  });

export async function listActivities(user: AuthUser, query: unknown) {
  const limit = z.coerce.number().int().min(1).max(50).default(30).parse(queryText(field(query, "limit")));
  const cursorText = queryText(field(query, "cursor"));
  const farmerIds = await farmerIdsForList(user, undefined);
  if (farmerIds.length === 0) return ok({ items: [], nextCursor: null });

  const cursor = cursorText ? decodeCursor(cursorText) : undefined;
  const rows = await listPage(farmerIds, cursor, limit);
  const page = rows.slice(0, limit);
  const last = page[page.length - 1];
  return ok({
    items: page.map(activityJson),
    nextCursor: rows.length > limit && last ? encodeCursor(last.createdAt, last.id) : null,
  });
}

export async function listPlotActivities(user: AuthUser, plotId: string) {
  const { plot } = await viewablePlot(user, plotId);
  const rows = await listByPlot(plot.id);
  return ok({ items: rows.map(activityJson) });
}

export async function createActivity(user: AuthUser, plotId: string, body: unknown) {
  const plot = await visiblePlot(user, plotId);
  const input = activityBody.parse(body);
  const { id, plantedAt: plantedAtText, detailPending, photoCount, ...rest } = input;
  const activityId = id ?? randomUUID();
  const plantedAt = plantedAtText ? parseDate(plantedAtText) : null;
  const detail = Object.fromEntries(
    Object.entries(rest).filter(([, value]) => value !== undefined && value !== null),
  );

  if (id) {
    const existing = await findById(id);
    if (existing) {
      if (existing.plotId !== plot.id) throw new HttpError(409, "รหัสกิจกรรมนี้ถูกใช้แล้ว");
      return ok(activityJson(existing));
    }
    await refuseDeleted("ACTIVITY", id);
  }

  const saved = await transaction(async (tx) => {
    const createdRow = await create(tx, {
      id: activityId,
      plotId: plot.id,
      plantedAt,
      detailPending,
      photoCount,
      detail,
    });
    if (plantedAt && !plot.plantedAt) {
      const updated = await setPlantedAt(tx, plot.id, plot.version, plantedAt);
      if (updated.count === 0) throw versionConflict(await toDetail(plot));
    }
    return createdRow;
  });
  if (plantedAt && !plot.plantedAt) {
    await forgetPlotDetail(plot.id);
    if (plot.published) await forgetPlotList();
  }
  return created(activityJson(saved));
}

export async function updateActivity(user: AuthUser, activityId: string, body: unknown) {
  const existing = await findById(activityId);
  if (!existing) {
    await refuseDeleted("ACTIVITY", activityId);
    throw new HttpError(404, "ไม่พบกิจกรรม");
  }
  const plot = await visiblePlot(user, existing.plotId);
  const input = updateActivityBody.parse(body);
  const { version, plantedAt: plantedAtText, detailPending, photoCount, ...rest } = input;
  const plantedAt = plantedAtText ? parseDate(plantedAtText) : undefined;
  const incoming = Object.fromEntries(
    Object.entries(rest).filter(([, value]) => value !== undefined && value !== null),
  );
  const previous =
    existing.detail && typeof existing.detail === "object" && !Array.isArray(existing.detail)
      ? (existing.detail as Record<string, unknown>)
      : {};
  const detail = Object.keys(incoming).length > 0 ? { ...previous, ...incoming } : undefined;

  let plantedAtChanged = false;
  const saved = await transaction(async (tx) => {
    const updated = await updateFields(tx, activityId, version, {
      plantedAt,
      detailPending,
      photoCount,
      detail,
    });
    if (updated.count === 0) return null;
    const ownsPlantedAt = !plot.plantedAt || existing.plantedAt?.getTime() === plot.plantedAt.getTime();
    if (plantedAt && ownsPlantedAt) {
      const changed = await setPlantedAt(tx, plot.id, plot.version, plantedAt);
      if (changed.count === 0) throw versionConflict(await toDetail(plot));
      plantedAtChanged = true;
    }
    return findOrThrow(activityId, tx);
  });
  if (!saved) {
    const current = await findOrThrow(activityId);
    throw versionConflict(activityJson(current));
  }
  if (plantedAtChanged) {
    await forgetPlotDetail(plot.id);
    if (plot.published) await forgetPlotList();
  }
  return ok(activityJson(saved));
}

export async function deleteActivity(user: AuthUser, activityId: string, query: unknown) {
  const version = versionQuery(field(query, "version"));
  const existing = await findById(activityId);
  if (!existing) {
    if (await wasDeletedBy("ACTIVITY", activityId, user.id)) return noContent();
    throw new HttpError(404, "ไม่พบกิจกรรม");
  }
  const plot = await visiblePlot(user, existing.plotId);

  const removed = await transaction(async (tx) => {
    const result = await deleteMany(tx, activityId, version);
    if (result.count === 0) return false;
    await tombstone(tx, {
      recordId: activityId,
      farmerId: plot.farmerId,
      plotId: plot.id,
      season: plot.season,
    });
    return true;
  });
  if (!removed) {
    const current = await findOrThrow(activityId);
    throw versionConflict(activityJson(current));
  }
  return noContent();
}

export async function listActivityPhotos(user: AuthUser, activityId: string) {
  const activity = await findById(activityId);
  if (!activity) throw new HttpError(404, "ไม่พบกิจกรรม");
  await viewablePlot(user, activity.plotId);
  const rows = await listPhotos(activityId);
  return ok({ items: rows.map(activityPhotoJson) });
}

export async function addActivityPhoto(user: AuthUser, activityId: string, file: Express.Multer.File | undefined) {
  const activity = await findById(activityId);
  if (!activity) throw new HttpError(404, "ไม่พบกิจกรรม");
  await visiblePlot(user, activity.plotId);
  assertPhotoSlot(await countPhotos(activityId));
  const url = await savePhoto("activities", file);
  const row = await addPhoto(activityId, url);
  return created(activityPhotoJson(row));
}
