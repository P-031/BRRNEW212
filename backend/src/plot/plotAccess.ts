import type { Prisma } from "@prisma/client";
import { readBoundary } from "./boundary";
import { HttpError } from "../http/http";
import { prisma } from "../db/prisma";
import { livePlot } from "./live";
import { hideContact, type PlotScope } from "./plotScope";
import { plotDetail } from "./serialize";
import type { AuthUser } from "../auth/types";

export const summarySelect = {
  id: true,
  name: true,
  variety: true,
  areaSqm: true,
  centerLat: true,
  centerLng: true,
  version: true,
  surveyedAt: true,
  createdAt: true,
  updatedAt: true,
  farmerId: true,
  season: true,
  officerName: true,
  project: true,
  caneGroup: true,
  zone: true,
  province: true,
  district: true,
  subdistrict: true,
  village: true,
  rootNo: true,
  sequenceNo: true,
  prevPlotNo: true,
  caneType: true,
  caneVariety: true,
  photoUrl: true,
  ownership: true,
  terrain: true,
  hasLoss: true,
  lossRai: true,
  targetYield: true,
  note: true,
  groupKind: true,
  status: true,
  published: true,
  cutStatus: true,
  plantedAt: true,
  maintainGroup: true,
  harvestGroup: true,
  farmer: { select: { id: true, username: true, displayName: true, phone: true, email: true } },
} satisfies Prisma.PlotSelect;

export const publicSelect = {
  ...summarySelect,
  farmer: { select: { id: true, username: true, displayName: true } },
} satisfies Prisma.PlotSelect;

export type PlotSummaryRow = Prisma.PlotGetPayload<{ select: typeof summarySelect }>;
export type PublicPlotRow = Prisma.PlotGetPayload<{ select: typeof publicSelect }>;

export async function farmerIdsForList(user: AuthUser, requestedFarmerId: string | undefined): Promise<string[]> {
  if (user.role === "FARMER") return [user.id];

  const links = await prisma.farmerCare.findMany({
    where: { officerId: user.id },
    select: { farmerId: true },
  });
  const assigned = new Set(links.map((link) => link.farmerId));
  if (!requestedFarmerId) return [...assigned];
  if (!assigned.has(requestedFarmerId)) throw new HttpError(404, "ไม่พบชาวไร่");
  return [requestedFarmerId];
}

/** โหลดแถวแปลงทั้งก้อนสำหรับหน้ารายละเอียด — ไม่เช็กสิทธิ์ (แปลงที่ถูกลบแล้วถือว่าไม่พบ) */
export function loadPlotForDetail(plotId: string): Promise<PlotSummaryRow | null> {
  return prisma.plot.findFirst({ where: { id: plotId, ...livePlot }, select: summarySelect });
}

/** แก้แปลงนี้ได้ไหม — ชาวไร่เจ้าของแปลง หรือนักส่งเสริมที่ดูแลชาวไร่คนนั้น */
export function mayEditPlot(user: AuthUser, farmerId: string): Promise<boolean> {
  return canEditPlot(user, farmerId);
}

async function canEditPlot(user: AuthUser, farmerId: string): Promise<boolean> {
  if (user.role === "FARMER") return farmerId === user.id;
  const link = await prisma.farmerCare.findUnique({
    where: { officerId_farmerId: { officerId: user.id, farmerId } },
  });
  return link !== null;
}

/** ใช้กับ route ที่แก้ข้อมูล — เห็นเฉพาะแปลงที่แก้ได้ (เหมือนเดิม) */
export async function visiblePlot(user: AuthUser, plotId: string): Promise<PlotSummaryRow> {
  const plot = await prisma.plot.findFirst({
    where: { id: plotId, ...livePlot },
    select: summarySelect,
  });
  if (!plot || !(await canEditPlot(user, plot.farmerId))) throw new HttpError(404, "ไม่พบแปลง");
  return plot;
}

/**
 * ดูอย่างเดียว — ใครล็อกอินก็ดูได้ทุกแปลง ห้ามใช้กับ route ที่แก้ข้อมูล
 * canEdit = สิทธิ์เดียวกับ visiblePlot; ถ้าแก้ไม่ได้ตัดเบอร์โทร/อีเมลเจ้าของแปลงออก
 */
export async function viewablePlot(
  user: AuthUser,
  plotId: string,
): Promise<{ plot: PublicPlotRow; canEdit: boolean }> {
  const row = await prisma.plot.findFirst({ where: { id: plotId, ...livePlot }, select: summarySelect });
  if (!row) throw new HttpError(404, "ไม่พบแปลง");
  const canEdit = await canEditPlot(user, row.farmerId);
  return { plot: canEdit ? row : hideContact(row), canEdit };
}

/**
 * รายชื่อชาวไร่ที่ใช้กรองลิสต์ — null = ไม่กรอง (เจ้าหน้าที่ scope=all)
 * ชาวไร่ได้แค่รหัสตัวเองเสมอ แม้ขอ scope=all
 */
export async function farmerIdsForScope(
  user: AuthUser,
  requestedFarmerId: string | undefined,
  scope: PlotScope,
): Promise<string[] | null> {
  if (user.role === "FARMER") return [user.id];
  if (scope === "mine") return farmerIdsForList(user, requestedFarmerId);
  return requestedFarmerId ? [requestedFarmerId] : null;
}

/** ชาวไร่ที่ user แก้แปลงได้ (ตัวเอง / ชาวไร่ในความดูแล) — ใช้ใส่ canEdit ในลิสต์ scope=all */
export async function editableFarmerIds(user: AuthUser): Promise<Set<string>> {
  return new Set(await farmerIdsForList(user, undefined));
}

export function requireOfficer(user: AuthUser, message = "เฉพาะเจ้าหน้าที่ที่ทำรายการนี้ได้"): void {
  if (user.role !== "OFFICER") throw new HttpError(403, message);
}

export function requireFarmer(user: AuthUser): void {
  if (user.role !== "FARMER") throw new HttpError(403, "เฉพาะชาวไร่ที่แก้ข้อมูลได้");
}

export async function ownedPlot(user: AuthUser, plotId: string) {
  requireFarmer(user);
  const plot = await prisma.plot.findFirst({ where: { id: plotId, ...livePlot } });
  if (!plot || plot.farmerId !== user.id) throw new HttpError(404, "ไม่พบแปลง");
  return plot;
}

export async function toDetail(plot: PublicPlotRow, canEdit = true) {
  return { ...plotDetail({ ...plot, points: await readBoundary(plot.id) }), canEdit };
}
