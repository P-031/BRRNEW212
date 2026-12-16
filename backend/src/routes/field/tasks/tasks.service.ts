import { z } from "zod";
import { HttpError } from "../../../http/http";
import { baseVersion, clientId, refuseDeleted, versionConflict, versionQuery, wasDeletedBy } from "../../../plot/offline";
import { ownedPlot, requireFarmer, viewablePlot, visiblePlot } from "../../../plot/plotAccess";
import { taskJson, taskKindByName } from "../../../plot/serialize";
import type { AuthUser } from "../../../auth/types";
import { field, parseDate } from "../shared/common";
import { transaction } from "../shared/db";
import { created, noContent, ok } from "../shared/reply";
import { create, deleteMany, findById, findOrThrow, listByPlot, tombstone, updateFields } from "./tasks.repository";

const taskNames = ["ปลูก", "ใส่ปุ๋ย", "พ่นยา", "ตัดอ้อย", "เตรียมแปลง", "ดูแล"] as const;

const taskBody = z.object({
  id: clientId,
  kind: z.enum(taskNames),
  date: z.string(),
  done: z.boolean().default(false),
});

const updateTaskBody = z
  .object({
    version: baseVersion,
    kind: z.enum(taskNames).optional(),
    date: z.string().optional(),
    done: z.boolean().optional(),
  })
  .refine((value) => value.kind !== undefined || value.date !== undefined || value.done !== undefined, {
    message: "ไม่มีข้อมูลให้แก้",
  });

export async function listTasks(user: AuthUser, plotId: string) {
  const { plot } = await viewablePlot(user, plotId);
  const tasks = await listByPlot(plot.id);
  return ok({ items: tasks.map(taskJson) });
}

export async function createTask(user: AuthUser, plotId: string, body: unknown) {
  const plot = await visiblePlot(user, plotId);
  const input = taskBody.parse(body);

  const existing = await findById(input.id);
  if (existing) {
    if (existing.plotId !== plot.id) throw new HttpError(409, "รหัสงานนี้ถูกใช้แล้ว");
    return ok(taskJson(existing));
  }
  await refuseDeleted("TASK", input.id);

  const task = await create({
    id: input.id,
    plotId: plot.id,
    kind: taskKindByName[input.kind],
    date: parseDate(input.date),
    done: input.done,
  });
  return created(taskJson(task));
}

export async function updateTask(user: AuthUser, taskId: string, body: unknown) {
  const existing = await findById(taskId);
  if (!existing) {
    await refuseDeleted("TASK", taskId);
    throw new HttpError(404, "ไม่พบงาน");
  }
  await ownedPlot(user, existing.plotId);
  const input = updateTaskBody.parse(body);

  const updated = await updateFields(taskId, input.version, {
    kind: input.kind ? taskKindByName[input.kind] : undefined,
    date: input.date ? parseDate(input.date) : undefined,
    done: input.done,
  });
  const current = taskJson(await findOrThrow(taskId));
  if (updated.count === 0) throw versionConflict(current);
  return ok(current);
}

export async function deleteTask(user: AuthUser, taskId: string, query: unknown) {
  requireFarmer(user);
  const version = versionQuery(field(query, "version"));

  const existing = await findById(taskId);
  if (!existing) {
    if (await wasDeletedBy("TASK", taskId, user.id)) return noContent();
    throw new HttpError(404, "ไม่พบงาน");
  }
  const plot = await ownedPlot(user, existing.plotId);

  const removed = await transaction(async (tx) => {
    const result = await deleteMany(tx, taskId, version);
    if (result.count === 0) return false;
    await tombstone(tx, { recordId: taskId, farmerId: user.id, plotId: plot.id, season: plot.season });
    return true;
  });
  if (!removed) throw versionConflict(taskJson(await findOrThrow(taskId)));
  return noContent();
}
