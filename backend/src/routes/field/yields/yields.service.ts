import { z } from "zod";
import { HttpError } from "../../../http/http";
import { baseVersion, clientId, refuseDeleted, versionConflict, versionQuery, wasDeletedBy } from "../../../plot/offline";
import { ownedPlot, requireFarmer, viewablePlot } from "../../../plot/plotAccess";
import { yieldJson } from "../../../plot/serialize";
import type { AuthUser } from "../../../auth/types";
import { field } from "../shared/common";
import { transaction } from "../shared/db";
import { created, noContent, ok } from "../shared/reply";
import { create, deleteMany, findById, findOrThrow, listByPlot, tombstone, updateFields } from "./yields.repository";

const yieldBody = z.object({
  id: clientId,
  season: z.string().trim().min(1).max(80),
  weightTons: z.number().finite().nonnegative(),
});

const updateYieldBody = z
  .object({
    version: baseVersion,
    season: z.string().trim().min(1).max(80).optional(),
    weightTons: z.number().finite().nonnegative().optional(),
  })
  .refine((value) => value.season !== undefined || value.weightTons !== undefined, {
    message: "ไม่มีข้อมูลให้แก้",
  });

export async function listYields(user: AuthUser, plotId: string) {
  const { plot } = await viewablePlot(user, plotId);
  const records = await listByPlot(plot.id);
  return ok({
    items: records.map((record) => yieldJson({ ...record, areaSqm: plot.areaSqm })),
  });
}

export async function createYield(user: AuthUser, plotId: string, body: unknown) {
  const plot = await ownedPlot(user, plotId);
  const input = yieldBody.parse(body);

  const existing = await findById(input.id);
  if (existing) {
    if (existing.plotId !== plot.id) throw new HttpError(409, "รหัสผลผลิตนี้ถูกใช้แล้ว");
    return ok(yieldJson({ ...existing, areaSqm: plot.areaSqm }));
  }
  await refuseDeleted("YIELD", input.id);

  const record = await create({ id: input.id, plotId: plot.id, season: input.season, weightTons: input.weightTons });
  return created(yieldJson({ ...record, areaSqm: plot.areaSqm }));
}

export async function updateYield(user: AuthUser, yieldId: string, body: unknown) {
  const record = await findById(yieldId);
  if (!record) {
    await refuseDeleted("YIELD", yieldId);
    throw new HttpError(404, "ไม่พบผลผลิต");
  }
  const plot = await ownedPlot(user, record.plotId);
  const input = updateYieldBody.parse(body);

  const updated = await updateFields(yieldId, input.version, { season: input.season, weightTons: input.weightTons });
  const current = await findOrThrow(yieldId);
  const json = yieldJson({ ...current, areaSqm: plot.areaSqm });
  if (updated.count === 0) throw versionConflict(json);
  return ok(json);
}

export async function deleteYield(user: AuthUser, yieldId: string, query: unknown) {
  requireFarmer(user);
  const version = versionQuery(field(query, "version"));

  const record = await findById(yieldId);
  if (!record) {
    if (await wasDeletedBy("YIELD", yieldId, user.id)) return noContent();
    throw new HttpError(404, "ไม่พบผลผลิต");
  }
  const plot = await ownedPlot(user, record.plotId);

  const removed = await transaction(async (tx) => {
    const result = await deleteMany(tx, yieldId, version);
    if (result.count === 0) return false;
    await tombstone(tx, { recordId: yieldId, farmerId: user.id, plotId: plot.id, season: plot.season });
    return true;
  });
  if (!removed) {
    const current = await findOrThrow(yieldId);
    throw versionConflict(yieldJson({ ...current, areaSqm: plot.areaSqm }));
  }
  return noContent();
}
