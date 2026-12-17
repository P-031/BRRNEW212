import { Prisma } from "@prisma/client";
import type { LatLng } from "./area";
import { ringFromGeoJson } from "./geojsonRing";
import { livePlotSql } from "./live";
import { prisma } from "../db/prisma";

type Db = Pick<typeof prisma, "$executeRaw" | "$queryRaw">;

export type Box = {
  west: number;
  south: number;
  east: number;
  north: number;
};

export type MapPlotRow = {
  id: string;
  name: string;
  variety: string;
  areaSqm: number;
  centerLat: number;
  centerLng: number;
  version: number;
  surveyedAt: Date | null;
  createdAt: Date;
  updatedAt: Date;
  farmerId: string;
  username: string;
  displayName: string;
  phone: string | null;
  email: string | null;
  season: string;
  status: string | null;
  officerName: string | null;
  project: string | null;
  caneGroup: string | null;
  zone: string | null;
  province: string | null;
  district: string | null;
  subdistrict: string | null;
  village: string | null;
  rootNo: string | null;
  sequenceNo: string | null;
  prevPlotNo: string | null;
  caneType: string | null;
  caneVariety: string | null;
  ownership: string | null;
  terrain: string | null;
  hasLoss: string | null;
  lossRai: number | null;
  targetYield: number | null;
  note: string | null;
  groupKind: string | null;
  cutStatus: string | null;
  plantedAt: Date | null;
  maintainGroup: string | null;
  harvestGroup: string | null;
  photoUrl: string | null;
  outline: string | null;
};

const plotMetaColumns = Prisma.sql`
  p.status, p."officerName", p.project, p."caneGroup", p.zone, p.province, p.district,
  p.subdistrict, p.village, p."rootNo", p."sequenceNo", p."prevPlotNo",
  p."caneType", p."caneVariety", p.ownership, p.terrain, p."hasLoss",
  p."lossRai", p."targetYield", p.note, p."groupKind", p."cutStatus",
  p."plantedAt", p."maintainGroup", p."harvestGroup", p."photoUrl"
`;

export type OverlapRow = {
  id: string;
  name: string;
  farmerId: string;
  areaSqm: number;
  overlapSqm: number;
};

/** Any fixed number works. Every boundary write takes this lock so two overlapping saves cannot both pass the check. */
const boundaryLockKey = 4_810_201;

/** GeoJSON is [longitude, latitude] and a ring must end on its first corner. */
function polygonGeoJson(ring: LatLng[]): string {
  const coordinates = ring.map((point) => [point.longitude, point.latitude]);
  coordinates.push(coordinates[0]);
  return JSON.stringify({ type: "Polygon", coordinates: [coordinates] });
}

export { ringFromGeoJson };

export async function writeBoundary(db: Db, plotId: string, ring: LatLng[]): Promise<void> {
  await db.$executeRaw`
    UPDATE "Plot"
    SET boundary = ST_SetSRID(ST_GeomFromGeoJSON(${polygonGeoJson(ring)}), 4326)
    WHERE id = ${plotId}
  `;
}

export async function readBoundary(plotId: string): Promise<LatLng[]> {
  const rows = await prisma.$queryRaw<Array<{ geojson: string | null }>>`
    SELECT ST_AsGeoJSON(boundary) AS geojson FROM "Plot" WHERE id = ${plotId}
  `;
  return ringFromGeoJson(rows[0]?.geojson ?? null);
}

export async function readBoundaries(plotIds: string[]): Promise<Map<string, LatLng[]>> {
  if (plotIds.length === 0) return new Map();
  const rows = await prisma.$queryRaw<Array<{ id: string; geojson: string | null }>>`
    SELECT id, ST_AsGeoJSON(boundary) AS geojson FROM "Plot" WHERE id IN (${Prisma.join(plotIds)})
  `;
  return new Map(rows.map((row) => [row.id, ringFromGeoJson(row.geojson)]));
}

/** อ่านขอบแปลงภายในทรานแซกชัน (ใช้ตอนกู้คืน) — ไม่กรอง deletedAt เพราะต้องอ่านแปลงที่ถูกลบได้ */
export async function readBoundaryIn(db: Db, plotId: string): Promise<LatLng[]> {
  const rows = await db.$queryRaw<Array<{ geojson: string | null }>>`
    SELECT ST_AsGeoJSON(boundary) AS geojson FROM "Plot" WHERE id = ${plotId}
  `;
  return ringFromGeoJson(rows[0]?.geojson ?? null);
}

/** Held until the transaction ends. */
export async function lockBoundaries(db: Db): Promise<void> {
  await db.$executeRaw`SELECT pg_advisory_xact_lock(${boundaryLockKey}::bigint)`;
}

export async function isValidRing(db: Db, ring: LatLng[]): Promise<boolean> {
  const rows = await db.$queryRaw<Array<{ valid: boolean }>>`
    SELECT ST_IsValid(ST_SetSRID(ST_GeomFromGeoJSON(${polygonGeoJson(ring)}), 4326)) AS valid
  `;
  return rows[0]?.valid === true;
}

/** Every live (not soft-deleted) plot of any farmer that shares ground with the ring, with the shared area in square metres.
 *  ไม่กรอง published เพราะแปลงรออนุมัติก็ต้องกันทับ */
export async function overlappingPlots(
  db: Db,
  ring: LatLng[],
  season: string,
  excludePlotId?: string,
): Promise<OverlapRow[]> {
  return db.$queryRaw<OverlapRow[]>`
    WITH drawn AS (SELECT ST_SetSRID(ST_GeomFromGeoJSON(${polygonGeoJson(ring)}), 4326) AS geom)
    SELECT p.id, p.name, p."farmerId", p."areaSqm",
           ST_Area(ST_Intersection(ST_MakeValid(p.boundary), drawn.geom)::geography) AS "overlapSqm"
    FROM "Plot" p, drawn
    WHERE p.season = ${season}
      AND ${livePlotSql}
      AND p.boundary && drawn.geom
      AND ST_Intersects(p.boundary, drawn.geom)
      AND p.id <> ${excludePlotId ?? ""}
    ORDER BY "overlapSqm" DESC
  `;
}

export type OutlineRing = { latitude: number; longitude: number }[];

export type OutlinePart = { type: string; rings: OutlineRing[] };

/**
 * รูปสรุปเฉพาะกรอบที่กำลังดู แยกตามประเภทจุดเสี่ยง
 * บัฟเฟอร์จุดกลางประมาณ 300 ม. ขึ้นไปตามความกว้างของจอ
 * แปลงสีเดียวกันที่อยู่ใกล้กันหลอมเป็นก้อนเดียว รวมแปลงไม่เสียหาย (ม่วง)
 * คนละสียังแยกกัน ช่องว่างระหว่างกลุ่มไม่ถูกหุบเป็นสี่เหลี่ยมทั้งจังหวัด
 * ซูมออกไกลแค่ไหนก็รวม — กรอบทั้งชุดมีแปลงหลักหมื่นใบ ผลเหลือไม่กี่ก้อน
 * แอปทิ้งเองถ้าเกิน 60 วง เพื่อไม่ให้เธรดแผนที่ค้าง
 */
export async function plotsOutline(
  farmerIds: string[] | null,
  box: Box,
  years?: { seasons: string[]; includeBlank: boolean },
  filters?: {
    zones: string[];
    caneTypes: string[];
    planted?: "0" | "1";
    groups: string[];
  },
  radiusOverride?: number,
): Promise<{ count: number; parts: OutlinePart[] }> {
  const seasons = years?.seasons ?? [];
  const includeBlank = years?.includeBlank ?? false;
  const yearSql =
    seasons.length > 0 && includeBlank
      ? Prisma.sql`AND (p.season IN (${Prisma.join(seasons)}) OR p.season = '')`
      : seasons.length > 0
        ? Prisma.sql`AND p.season IN (${Prisma.join(seasons)})`
        : includeBlank
          ? Prisma.sql`AND p.season = ''`
          : Prisma.empty;
  const farmerSql =
    farmerIds === null
      ? Prisma.empty
      : Prisma.sql`AND p."farmerId" IN (${Prisma.join(farmerIds)})`;
  const zones = filters?.zones ?? [];
  const caneTypes = filters?.caneTypes ?? [];
  const groups = filters?.groups ?? [];
  const zoneSql =
    zones.length > 0 ? Prisma.sql`AND p.zone IN (${Prisma.join(zones)})` : Prisma.empty;
  const caneSql =
    caneTypes.length > 0
      ? Prisma.sql`AND p."caneType" IN (${Prisma.join(caneTypes)})`
      : Prisma.empty;
  const plantedSql =
    filters?.planted === "1"
      ? Prisma.sql`AND p."caneType" IS NOT NULL AND p."caneType" <> ''`
      : filters?.planted === "0"
        ? Prisma.sql`AND (p."caneType" IS NULL OR p."caneType" = '')`
        : Prisma.empty;
  const groupSql =
    groups.length > 0
      ? Prisma.sql`AND p."caneGroup" IN (${Prisma.join(groups)})`
      : Prisma.empty;
  const whereSql = Prisma.sql`
    WHERE p.published = true
      AND ${livePlotSql}
      AND p.boundary IS NOT NULL
      AND p.boundary && ST_MakeEnvelope(
        ${box.west}::float8, ${box.south}::float8, ${box.east}::float8, ${box.north}::float8, 4326
      )
      ${farmerSql}
      ${yearSql}
      ${zoneSql}
      ${caneSql}
      ${plantedSql}
      ${groupSql}
  `;
  const counted = await prisma.$queryRaw<{ count: number }[]>`
    SELECT COUNT(*)::int AS count FROM "Plot" p ${whereSql}
  `;
  const count = Number(counted[0]?.count ?? 0);
  if (count === 0) return { count, parts: [] };
  // อย่างน้อย ~300 ม. เพื่อให้แปลงสีเดียวกันที่อยู่ใกล้กันติดกัน
  // จอกว้างขึ้นขยายระยะรวมตาม แต่ไม่เกิน ~1.3 กม. กันกลายเป็นสี่เหลี่ยมทั้งผืน
  const span = Math.max(box.east - box.west, box.north - box.south);
  const autoRadius = Math.min(0.012, Math.max(0.003, span / 28));
  const radius =
    radiusOverride != null && Number.isFinite(radiusOverride)
      ? Math.min(0.012, Math.max(0.003, radiusOverride))
      : autoRadius;
  const rows = await prisma.$queryRaw<{ kind: string; outline: string | null }[]>`
    SELECT COALESCE(r.type, '') AS kind,
           ST_AsGeoJSON(
             ST_SimplifyPreserveTopology(
               ST_UnaryUnion(ST_Collect(ST_Buffer(ST_Centroid(p.boundary), ${radius}::float8, 1))),
               ${(radius / 6)}::float8
             ),
             4
           ) AS outline
    FROM "Plot" p
    LEFT JOIN "RiskPoint" r ON r."plotId" = p.id
    ${whereSql}
    GROUP BY COALESCE(r.type, '')
  `;
  const parts: OutlinePart[] = [];
  for (const row of rows) {
    const rings = outerRings(row.outline);
    if (rings.length > 0) parts.push({ type: row.kind ?? "", rings });
  }
  return { count, parts };
}

function outerRings(text: string | null): OutlineRing[] {
  if (!text) return [];
  const geometry = JSON.parse(text) as { type?: string; coordinates?: number[][][] | number[][][][] };
  const polygons =
    geometry.type === "Polygon"
      ? [geometry.coordinates as number[][][]]
      : geometry.type === "MultiPolygon"
        ? (geometry.coordinates as number[][][][])
        : [];
  const rings: OutlineRing[] = [];
  for (const polygon of polygons) {
    const outer = polygon[0] ?? [];
    const points = outer
      .slice(0, -1)
      .map(([longitude, latitude]) => ({ latitude, longitude }))
      .filter((p) => Number.isFinite(p.latitude) && Number.isFinite(p.longitude));
    if (points.length >= 3) rings.push(points);
  }
  return rings;
}

/** ประเภทจุดเสี่ยงของแปลงในกรอบ — ใช้ทาสีขอบจริงตอนซูมใกล้ */
export async function riskTypesInBox(
  farmerIds: string[] | null,
  box: Box,
  years?: { seasons: string[]; includeBlank: boolean },
): Promise<{ id: string; type: string }[]> {
  const seasons = years?.seasons ?? [];
  const includeBlank = years?.includeBlank ?? false;
  const yearSql =
    seasons.length > 0 && includeBlank
      ? Prisma.sql`AND (p.season IN (${Prisma.join(seasons)}) OR p.season = '')`
      : seasons.length > 0
        ? Prisma.sql`AND p.season IN (${Prisma.join(seasons)})`
        : includeBlank
          ? Prisma.sql`AND p.season = ''`
          : Prisma.empty;
  const farmerSql =
    farmerIds === null ? Prisma.empty : Prisma.sql`AND p."farmerId" IN (${Prisma.join(farmerIds)})`;
  return prisma.$queryRaw<{ id: string; type: string }[]>`
    SELECT p.id, r.type
    FROM "Plot" p
    JOIN "RiskPoint" r ON r."plotId" = p.id
    WHERE p.published = true
      AND ${livePlotSql}
      AND p.boundary && ST_MakeEnvelope(
        ${box.west}::float8, ${box.south}::float8, ${box.east}::float8, ${box.north}::float8, 4326
      )
      ${farmerSql}
      ${yearSql}
  `;
}

/** จำนวนแปลงที่ขอบตัดกรอบ — ใช้บอกว่าซูมใกล้แล้วแสดงครบหรือถูกตัดที่เพดาน */
export async function countPlotsInBox(
  farmerIds: string[] | null,
  box: Box,
  years?: { seasons: string[]; includeBlank: boolean },
): Promise<number> {
  const seasons = years?.seasons ?? [];
  const includeBlank = years?.includeBlank ?? false;
  const yearSql =
    seasons.length > 0 && includeBlank
      ? Prisma.sql`AND (p.season IN (${Prisma.join(seasons)}) OR p.season = '')`
      : seasons.length > 0
        ? Prisma.sql`AND p.season IN (${Prisma.join(seasons)})`
        : includeBlank
          ? Prisma.sql`AND p.season = ''`
          : Prisma.empty;
  const farmerSql =
    farmerIds === null ? Prisma.empty : Prisma.sql`AND p."farmerId" IN (${Prisma.join(farmerIds)})`;
  const rows = await prisma.$queryRaw<{ count: number }[]>`
    SELECT COUNT(*)::int AS count
    FROM "Plot" p
    WHERE p.published = true
      AND ${livePlotSql}
      ${farmerSql}
      ${yearSql}
      AND p.boundary && ST_MakeEnvelope(
        ${box.west}::float8, ${box.south}::float8, ${box.east}::float8, ${box.north}::float8, 4326
      )
  `;
  return Number(rows[0]?.count ?? 0);
}

/** Plots whose outline touches the box, with corners thinned to the map's scale. */
export async function plotsInBox(
  farmerIds: string[] | null,
  box: Box,
  limit: number,
  years?: { seasons: string[]; includeBlank: boolean },
): Promise<MapPlotRow[]> {
  const seasons = years?.seasons ?? [];
  const includeBlank = years?.includeBlank ?? false;
  const yearSql =
    seasons.length > 0 && includeBlank
    ? Prisma.sql`AND (p.season IN (${Prisma.join(seasons)}) OR p.season = '')`
    : seasons.length > 0 
      ? Prisma.sql`AND p.season IN (${Prisma.join(seasons)})`
      : includeBlank
        ? Prisma.sql`AND p.season = ''`
        : Prisma.empty;
const farmerSql =
    farmerIds === null ? Prisma.empty : Prisma.sql`AND p."farmerId" IN (${Prisma.join(farmerIds)})`;
  const tolerance = Math.max(box.east - box.west, box.north - box.south) / 2000;
return prisma.$queryRaw<MapPlotRow[]>`
  SELECT p.id, p.name, p.variety, p."areaSqm", p."centerLat", p."centerLng", p.version,
         p."surveyedAt", p."createdAt", p."updatedAt", p."farmerId", p.season,
         ${plotMetaColumns},
         u.username, u."displayName", u.phone, u.email,
         ST_AsGeoJSON(ST_SimplifyPreserveTopology(p.boundary, ${tolerance}::float8)) AS outline
  FROM "Plot" p
  JOIN "User" u ON u.id = p."farmerId"
  WHERE p.published = true AND ${livePlotSql}
      ${farmerSql}
    ${yearSql}
    AND p.boundary && ST_MakeEnvelope(
      ${box.west}::float8, ${box.south}::float8, ${box.east}::float8, ${box.north}::float8, 4326
    )
      ORDER BY p."areaSqm" DESC, p.id
      LIMIT ${limit}
  `;
}

/** กรอบครอบแปลงทั้งปี — แอปใช้เริ่มเก็บรูปสรุปคู่กับการโหลดแปลง */
export async function seasonBounds(farmerIds: string[] | null, season: string): Promise<Box | null> {
  const farmerSql =
    farmerIds === null ? Prisma.empty : Prisma.sql`AND p."farmerId" IN (${Prisma.join(farmerIds)})`;
  const rows = await prisma.$queryRaw<{ west: number | null; south: number | null; east: number | null; north: number | null }[]>`
    SELECT MIN(ST_XMin(p.boundary)) AS west, MIN(ST_YMin(p.boundary)) AS south,
           MAX(ST_XMax(p.boundary)) AS east, MAX(ST_YMax(p.boundary)) AS north
    FROM "Plot" p
    WHERE p.published = true
      AND ${livePlotSql}
      AND p.boundary IS NOT NULL
      AND p.season = ${season}
      ${farmerSql}
  `;
  const row = rows[0];
  if (!row || row.west == null || row.south == null || row.east == null || row.north == null) return null;
  return { west: Number(row.west), south: Number(row.south), east: Number(row.east), north: Number(row.north) };
}

export type ChangedPlotRow = MapPlotRow & { outlineLow?: string | null };

/** แปลงของปีนั้นที่เปลี่ยนหลัง since เรียงตาม updatedAt แล้ว id เพื่อแบ่งหน้าได้ไม่ตกหล่น  */
export async function plotsChangedSince(
  farmerIds: string[] | null,
  season: string,
  since: Date | null,
  afterId: string | null,
  limit: number,
  withLow = false,
): Promise<ChangedPlotRow[]> {
  const farmerSql =
    farmerIds === null ? Prisma.empty : Prisma.sql`AND p."farmerId" IN (${Prisma.join(farmerIds)})`;
    // เทียบเป็นคู่ (updatedAt, id) ให้ Postgres ใช้ index (season, updatedAt, id) เป็น range ได้ตรงๆ
    const sinceSql = 
    since === null
    ? Prisma.empty
    : afterId === null
       ? Prisma.sql`AND p."updatedAt" > ${since}`
       : Prisma.sql`AND (p."updatedAt", p.id) > ( ${since}, ${afterId})`;
    const lowSql = withLow
      ? Prisma.sql`ST_AsGeoJSON(ST_SimplifyPreserveTopology(p.boundary, 0.00005::float8), 6) AS "outlineLow"`
      : Prisma.sql`NULL AS "outlineLow"`;
    return prisma.$queryRaw<ChangedPlotRow[]>`
     SELECT p.id, p.name, p.variety, p."areaSqm", p."centerLat", p."centerLng", p.version,
            p."surveyedAt", p."createdAt", p."updatedAt", p."farmerId", p.season,
            ${plotMetaColumns},
            u.username, u."displayName", u.phone, u.email,
            ST_AsGeoJSON(p.boundary, 6) As outline,
            ${lowSql}
    FROM "Plot" p
    JOIN "User" u ON u.id = p."farmerId"
    WHERE p.published = true
      AND ${livePlotSql}
      AND p.season = ${season}
      ${farmerSql} 
      ${sinceSql}
    ORDER BY p."updatedAt" ASC, p.id ASC
    LIMIT ${limit}
    `;
}
