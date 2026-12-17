import { z } from "zod";
import { countPlotsInBox, plotsChangedSince, plotsInBox, plotsOutline, readBoundaries, ringFromGeoJson, riskTypesInBox, seasonBounds, type ChangedPlotRow, type MapPlotRow } from "../../../plot/boundary";
import { encodePolyline } from "../../../plot/polyline";
import { decodeCursor, encodeCursor } from "../../../plot/cursor";
import { HttpError } from "../../../http/http";
import { syncOverlapMs } from "../../../plot/offline";
import { editableFarmerIds, farmerIdsForScope, loadPlotForDetail, mayEditPlot, toDetail, viewablePlot } from "../../../plot/plotAccess";
import { plotScope } from "../../../plot/plotScope";
import { plotMeta, plotSummary, surveyJson } from "../../../plot/serialize";
import { surveyRules } from "../../../plot/survey";
import type { AuthUser } from "../../../auth/types";
import { coordinate, csv, field, queryText } from "../shared/common";
import { countBySeason, deletedSince, distinctSeasons, listSurveys, search } from "./plots.repository";
import { cachedPlotDetail } from "./plotDetailCache";
import { cachedPlotList } from "./plotListCache";
import { cachedYearCounts } from "./yearCountsCache";
import { ok } from "../shared/reply";

export function surveyRuleSet() {
  return ok(surveyRules);
}

export async function listSeasons(user: AuthUser, query: unknown) {
  const scope = plotScope(queryText(field(query, "scope")));
  const farmerIds = await farmerIdsForScope(user, queryText(field(query, "farmerId")), scope);
  if (farmerIds !== null && farmerIds.length === 0) return ok({ items: [] as string[] });
  const rows = await distinctSeasons(farmerIds);
  return ok({ items: rows.map((row) => row.season) });
}

export async function listYears(user: AuthUser, query: unknown) {
  const scope = plotScope(queryText(field(query, "scope")));
  const farmerIds = await farmerIdsForScope(user, queryText(field(query, "farmerId")), scope);
  if (farmerIds !== null && farmerIds.length === 0) return ok({ items: [] });
  const items = await cachedYearCounts(farmerIds, async () => {
    const rows = await countBySeason(farmerIds);
    return rows.map((row) => ({
      year: row.season === "" ? null : row.season,
      count: row._count._all,
    }));
  });
  return ok({ items });
}

export async function listPlots(user: AuthUser, query: unknown) {
  const limit = z.coerce.number().int().min(1).max(50).default(30).parse(queryText(field(query, "limit")));
  const cursorText = queryText(field(query, "cursor"));
  const season = queryText(field(query, "season"));
  const years = csv(field(query, "years"));
  const includeBlank = queryText(field(query, "nullYear")) === "1";
  const zones = csv(field(query, "zone"));
  const caneTypes = csv(field(query, "caneType"));
  const planted = queryText(field(query, "planted"));
  const groupKind = queryText(field(query, "groupKind"));
  const searchText = queryText(field(query, "search"));
  const requestedFarmerId = queryText(field(query, "farmerId"));
  const scope = plotScope(queryText(field(query, "scope")));
  const farmerIds = await farmerIdsForScope(user, requestedFarmerId, scope);
  if (farmerIds !== null && farmerIds.length === 0) {
    return ok({ items: [], nextCursor: null, total: 0 });
  }

  const plainFirstPage =
    limit === 30 &&
    !cursorText &&
    !season &&
    years.length === 0 &&
    !includeBlank &&
    zones.length === 0 &&
    caneTypes.length === 0 &&
    !planted &&
    !groupKind &&
    !searchText &&
    !requestedFarmerId;
  const load = () =>
    loadPlotPage({
      farmerIds,
      season,
      years,
      includeBlank,
      zones,
      caneTypes,
      planted,
      groupKind,
      search: searchText,
      cursorText,
      limit,
    });
  const page = plainFirstPage ? await cachedPlotList(farmerIds, load) : await load();
  return ok(await applyListAudience(user, scope, page));
}

async function loadPlotPage(input: {
  farmerIds: string[] | null;
  season?: string;
  years: string[];
  includeBlank: boolean;
  zones: string[];
  caneTypes: string[];
  planted?: string;
  groupKind?: string;
  search?: string;
  cursorText?: string;
  limit: number;
}) {
  const cursor = input.cursorText ? decodeCursor(input.cursorText) : undefined;
  const { total, plots } = await search({
    farmerIds: input.farmerIds,
    season: input.season,
    years: input.years,
    includeBlank: input.includeBlank,
    zones: input.zones,
    caneTypes: input.caneTypes,
    planted: input.planted,
    groupKind: input.groupKind,
    search: input.search,
    cursor,
    limit: input.limit,
  });
  const page = plots.slice(0, input.limit);
  const outlines = await readBoundaries(page.map((plot) => plot.id));
  const last = page[page.length - 1];
  return {
    items: page.map((plot) => ({
      ...plotSummary(plot),
      meta: plotMeta(plot),
      outline: outlines.get(plot.id) ?? [],
    })),
    nextCursor: plots.length > input.limit && last ? encodeCursor(last.createdAt, last.id) : null,
    total,
  };
}

/** scope=all ใส่ canEdit รายคน และตัดเบอร์ของแปลงที่แก้ไม่ได้ — ไม่ได้จำส่วนนี้ไว้ใน Redis */
async function applyListAudience<T extends { items: { farmer: { id: string; username: string; displayName: string; phone: string | null; email: string | null } }[] }>(
  user: AuthUser,
  scope: ReturnType<typeof plotScope>,
  page: T,
) {
  if (scope !== "all") return page;
  const editable = await editableFarmerIds(user);
  return {
    ...page,
    items: page.items.map((item) => {
      const canEdit = editable.has(item.farmer.id);
      if (canEdit) return { ...item, canEdit };
      return {
        ...item,
        canEdit,
        farmer: {
          id: item.farmer.id,
          username: item.farmer.username,
          displayName: item.farmer.displayName,
          phone: null,
          email: null,
        },
      };
    }),
  };
}

function mapPlotPayload(row: MapPlotRow, canEdit: boolean | undefined) {
  const plot = {
    ...row,
    farmer: {
      id: row.farmerId,
      username: row.username,
      displayName: row.displayName,
      ...(canEdit === false ? {} : { phone: row.phone, email: row.email }),
    },
  };
  return { ...plotSummary(plot), meta: plotMeta(plot) };
}

export async function listMapPlots(user: AuthUser, query: unknown) {
  const box = {
    west: coordinate(field(query, "west"), -180, 180),
    south: coordinate(field(query, "south"), -90, 90),
    east: coordinate(field(query, "east"), -180, 180),
    north: coordinate(field(query, "north"), -90, 90),
  };
  if (box.west >= box.east || box.south >= box.north) {
    throw new HttpError(400, "กรอบแผนที่ไม่ถูกต้อง");
  }
  const limit = z.coerce.number().int().min(1).max(2_000).default(200).parse(queryText(field(query, "limit")));
  const season = queryText(field(query, "season"));
  const years = csv(field(query, "years"));
  const includeBlank = queryText(field(query, "nullYear")) === "1";
  const scope = plotScope(queryText(field(query, "scope")));
  const farmerIds = await farmerIdsForScope(user, queryText(field(query, "farmerId")), scope);
  if (farmerIds !== null && farmerIds.length === 0) {
    return ok({ items: [], truncated: false, total: 0 });
  }
  const yearFilter = {
    seasons: season ? [season] : years,
    includeBlank: season ? false : includeBlank,
  };
  const editable = scope === "all" ? await editableFarmerIds(user) : null;
  const [rows, total] = await Promise.all([
    plotsInBox(farmerIds, box, limit + 1, yearFilter),
    countPlotsInBox(farmerIds, box, yearFilter),
  ]);
  return ok({
    items: rows.slice(0, limit).map((row) => {
      const canEdit = editable ? editable.has(row.farmerId) : undefined;
      return {
        ...mapPlotPayload(row, canEdit),
        outline: ringFromGeoJson(row.outline),
        ...(canEdit === undefined ? {} : { canEdit }),
      };
    }),
    truncated: rows.length > limit,
    total,
  });
}

/** จุดเสี่ยงในกรอบจอ — แผนที่เอาไปทาสีขอบแปลงจริงตอนซูมใกล้ */
export async function listPlotRisks(user: AuthUser, query: unknown) {
  const box = {
    west: coordinate(field(query, "west"), -180, 180),
    south: coordinate(field(query, "south"), -90, 90),
    east: coordinate(field(query, "east"), -180, 180),
    north: coordinate(field(query, "north"), -90, 90),
  };
  if (box.west >= box.east || box.south >= box.north) {
    throw new HttpError(400, "กรอบแผนที่ไม่ถูกต้อง");
  }
  const season = queryText(field(query, "season"));
  const years = csv(field(query, "years"));
  const includeBlank = queryText(field(query, "nullYear")) === "1";
  const scope = plotScope(queryText(field(query, "scope")));
  const farmerIds = await farmerIdsForScope(user, queryText(field(query, "farmerId")), scope);
  if (farmerIds !== null && farmerIds.length === 0) return ok({ items: [] });
  const rows = await riskTypesInBox(farmerIds, box, {
    seasons: season ? [season] : years,
    includeBlank: season ? false : includeBlank,
  });
  return ok({ items: rows });
}

const outlineCache = new Map<string, { at: number; body: { count: number; parts: { type: string; rings: { latitude: number; longitude: number }[][] }[] } }>();

/** ล้างรูปสรุปที่จำไว้ทั้งหมด — เรียกตอนลบ / กู้คืน / แก้ขอบแปลงที่เผยแพร่แล้ว */
export function forgetPlotOutlines(): void {
  outlineCache.clear();
}

/** จำนวนกรอบที่จำไว้สูงสุด — เกินแล้วทิ้งกรอบที่ไม่ได้ใช้นานสุด (LRU) */
const outlineCacheMax = 200;

/** รูปสรุปในกรอบจอ แยกสีตามจุดเสี่ยง — จำ 10 นาที กันคำนวณซ้ำตอนเลื่อนนิดเดียว */
export async function listPlotOutline(user: AuthUser, query: unknown) {
  const box = {
    west: coordinate(field(query, "west"), -180, 180),
    south: coordinate(field(query, "south"), -90, 90),
    east: coordinate(field(query, "east"), -180, 180),
    north: coordinate(field(query, "north"), -90, 90),
  };
  if (box.west >= box.east || box.south >= box.north) {
    throw new HttpError(400, "กรอบแผนที่ไม่ถูกต้อง");
  }
  const years = csv(field(query, "years"));
  const includeBlank = queryText(field(query, "nullYear")) === "1";
  const zones = csv(field(query, "zone"));
  const caneTypes = csv(field(query, "caneType"));
  const plantedText = queryText(field(query, "planted"));
  const planted = plantedText === "0" || plantedText === "1" ? plantedText : undefined;
  const groups = csv(field(query, "groups"));
  const scope = plotScope(queryText(field(query, "scope")));
  const farmerIds = await farmerIdsForScope(user, queryText(field(query, "farmerId")), scope);
  if (farmerIds !== null && farmerIds.length === 0) return ok({ count: 0, parts: [] });
  const round = (n: number) => Math.round(n * 1000) / 1000;
  const key = JSON.stringify({
    v: 5,
    farmerIds: farmerIds === null ? null : [...farmerIds].sort(),
    years: [...years].sort(),
    includeBlank,
    zones: [...zones].sort(),
    caneTypes: [...caneTypes].sort(),
    planted: planted ?? "",
    groups: [...groups].sort(),
    west: round(box.west),
    south: round(box.south),
    east: round(box.east),
    north: round(box.north),
    radius: queryText(field(query, "radius")) ?? "",
  });
  const hit = outlineCache.get(key);
  if (hit && Date.now() - hit.at < 10 * 60 * 1000) {
    // ย้ายไปท้าย Map = ใช้ล่าสุด
    outlineCache.delete(key);
    outlineCache.set(key, hit);
    return ok(hit.body);
  }
  const radiusText = queryText(field(query, "radius"));
  const radius = radiusText ? Number(radiusText) : undefined;
  const body = await plotsOutline(
    farmerIds,
    box,
    { seasons: years, includeBlank },
    { zones, caneTypes, planted, groups },
    radius != null && Number.isFinite(radius) ? radius : undefined,
  );
  outlineCache.delete(key);
  outlineCache.set(key, { at: Date.now(), body });
  while (outlineCache.size > outlineCacheMax) {
    const oldest = outlineCache.keys().next().value;
    if (oldest === undefined) break;
    outlineCache.delete(oldest);
  }
  return ok(body);
}

/** หน้าแปลงที่เปลี่ยนของปีนั้น — ใช้ร่วมระหว่างรูปแบบเดิมกับแบบ pack */
async function changedPage(user: AuthUser, query: unknown) {
  const started = Date.now();
  const season = z.string().trim().min(1).max(80).parse(queryText(field(query, "season")));
  const limit = z.coerce.number().int().min(1).max(2_000).default(1_000).parse(queryText(field(query, "limit")));
  const sinceText = queryText(field(query, "since"));
  const since = sinceText ? new Date(z.string().datetime({ offset: true }).parse(sinceText)) : null;
  const afterId = queryText(field(query, "afterId")) ?? null;
  const scope = plotScope(queryText(field(query, "scope")));
  const farmerIds = await farmerIdsForScope(user, undefined, scope);
  const syncedAt = new Date(started - syncOverlapMs).toISOString();
  if (farmerIds !== null && farmerIds.length === 0) {
    return { farmerIds, season, afterId, page: [], editable: null, deleted: [], hasMore: false, cursor: null, syncedAt };
  }
  const editable = scope === "all" ? await editableFarmerIds(user) : null;
  const rows = await plotsChangedSince(farmerIds, season, since, afterId, limit + 1, queryText(field(query, "low")) === "1");
  const page = rows.slice(0, limit);
  const last = page[page.length - 1];
  /// รายการลบส่งแค่หน้าแรก (ยังไม่มี afterId) ส่งซ้ำไม่เสียหาย
  const deleted = since && !afterId ? await deletedSince(season, since, farmerIds) : [];
  return {
    farmerIds,
    season,
    afterId,
    page,
    editable,
    deleted: deleted.map((item) => item.recordId),
    hasMore: rows.length > limit,
    cursor: last ? { since: last.updatedAt.toISOString(), afterId: last.id } : null,
    syncedAt,
  };
}

export async function listPlotChanges(user: AuthUser, query: unknown) {
  const { page, editable, deleted, hasMore, cursor, syncedAt } = await changedPage(user, query);
  return ok({
    items: page.map((row) => {
      const canEdit = editable ? editable.has(row.farmerId) : undefined;
      return {
        ...mapPlotPayload(row, canEdit),
        outline: ringFromGeoJson(row.outline),
        ...(row.outlineLow ? { outlineLow: ringFromGeoJson(row.outlineLow) } : {}),
        ...(canEdit === undefined ? {} : { canEdit }),
      };
    }),
    deleted,
    hasMore,
    cursor,
    syncedAt,
  });
}

/** แบบ pack — หน้าแรกแนบ bounds ของทั้งปีให้แอปเริ่มเก็บรูปสรุปได้เลย */
export async function listPackedPlotChanges(user: AuthUser, query: unknown) {
  const { farmerIds, season, afterId, page, editable, deleted, hasMore, cursor, syncedAt } = await changedPage(user, query);
  const bounds = afterId || (farmerIds !== null && farmerIds.length === 0) ? null : await seasonBounds(farmerIds, season);
  return ok({
    items: page.map((row) => packedPlot(row, editable ? editable.has(row.farmerId) : undefined)),
    deleted,
    hasMore,
    cursor,
    syncedAt,
    bounds,
  });
}

/**
 * แปลงหนึ่งใบเป็น JSON สำเร็จรูปที่แอปเขียนลง SQLite ได้ทันที + กรอบ bbox
 * ขอบแปลงเป็น encoded polyline (1e6) และตัด meta ที่เป็น null / area ที่แอปคำนวณเอง
 */
function packedPlot(row: ChangedPlotRow, canEdit: boolean | undefined) {
  const ring = ringFromGeoJson(row.outline);
  const { area: _area, ...summary } = mapPlotPayload(row, canEdit);
  const meta = Object.fromEntries(Object.entries(summary.meta).filter(([, value]) => value != null));
  const body = {
    ...summary,
    meta,
    outline: encodePolyline(ring),
    ...(canEdit === undefined ? {} : { canEdit }),
  };
  let box: [number, number, number, number] | null = null;
  if (ring.length > 0) {
    let w = Infinity, s = Infinity, e = -Infinity, n = -Infinity;
    for (const p of ring) {
      if (p.longitude < w) w = p.longitude;
      if (p.longitude > e) e = p.longitude;
      if (p.latitude < s) s = p.latitude;
      if (p.latitude > n) n = p.latitude;
    }
    box = [w, s, e, n];
  } else if (Number.isFinite(row.centerLat) && Number.isFinite(row.centerLng)) {
    box = [row.centerLng, row.centerLat, row.centerLng, row.centerLat];
  }
  return { id: row.id, updatedAt: row.updatedAt.toISOString(), box, json: JSON.stringify(body) };
}

export async function plotDetail(user: AuthUser, plotId: string) {
  const body = await cachedPlotDetail(plotId, async () => {
    const row = await loadPlotForDetail(plotId);
    if (!row) throw new HttpError(404, "ไม่พบแปลง");
    const { canEdit: _canEdit, ...detail } = await toDetail(row, true);
    return detail;
  });
  const canEdit = await mayEditPlot(user, body.farmer.id);
  const farmer = canEdit
    ? body.farmer
    : { id: body.farmer.id, username: body.farmer.username, displayName: body.farmer.displayName, phone: null, email: null };
  return ok({ ...body, farmer, canEdit });
}

export async function listPlotSurveys(user: AuthUser, plotId: string) {
  const { plot } = await viewablePlot(user, plotId);
  const surveys = await listSurveys(plot.id);
  return ok({ items: surveys.map(surveyJson) });
}
