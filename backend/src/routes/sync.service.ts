import { z } from "zod";
import { readBoundaries } from "../plot/boundary";
import { syncOverlapMs } from "../plot/offline";
import { farmerIdsForList } from "../plot/plotAccess";
import { activityJson, plotDetail, taskJson, yieldJson } from "../plot/serialize";
import type { AuthUser } from "../auth/types";
import { field, queryText } from "./field/shared/common";
import { ok } from "./field/shared/reply";
import { loadChanges } from "./sync.repository";

/**
 * Everything the caller may read that changed after `since`. Leave `since` out for a full copy.
 * Records can come back more than once; apply them by id and keep the higher version.
 * A deleted plot takes its yields and tasks with it.
 * A restored plot comes back in plots, and all its yields, tasks and activities are sent again.
 */
export async function syncSince(user: AuthUser, query: unknown) {
  const started = Date.now();
  const parsed = z
    .object({
      since: z.string().datetime({ offset: true }).optional(),
      farmerId: z.string().min(1).max(64).optional(),
      season: z.string().trim().min(1).max(80),
    })
    .parse({
      since: queryText(field(query, "since")),
      farmerId: queryText(field(query, "farmerId")),
      season: queryText(field(query, "season")),
    });

  const since = parsed.since ? new Date(parsed.since) : undefined;
  const farmerIds = await farmerIdsForList(user, parsed.farmerId);
  const [plots, yields, tasks, activities, deleted] = await loadChanges(farmerIds, parsed.season, since);
  const outlines = await readBoundaries(plots.map((plot) => plot.id));

  return ok({
    next: new Date(started - syncOverlapMs).toISOString(),
    plots: plots.map((plot) => plotDetail({ ...plot, points: outlines.get(plot.id) ?? [] })),
    yields: yields.map(({ plot, ...record }) => yieldJson({ ...record, areaSqm: plot.areaSqm })),
    tasks: tasks.map(taskJson),
    activities: activities.map(activityJson),
    deleted: deleted.map((record) => ({
      kind: record.kind.toLowerCase(),
      id: record.recordId,
      plotId: record.plotId,
      deletedAt: record.deletedAt.toISOString(),
    })),
  });
}
