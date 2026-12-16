import { Prisma } from "@prisma/client";
import { z } from "zod";
import { normalizeRing, polygonAreaSqm, ringCenter, type LatLng } from "../../../plot/area";
import { isValidRing, overlappingPlots } from "../../../plot/boundary";
import { HttpError } from "../../../http/http";
import { baseVersion, clientId } from "../../../plot/offline";
import { blockingOverlaps, overlapError } from "../../../plot/overlap";
import { cutStatuses } from "../../../plot/serialize";
import { firstCrossingEdge, surveyRules, type MeasuredSurvey, type Survey } from "../../../plot/survey";
import type { AuthUser } from "../../../auth/types";
import { officerCaresFor } from "../plotEdits/plotEdits.repository";
import { findOption } from "./options.repository";

export const isoTime = z
  .string()
  .datetime({ offset: true })
  .transform((value) => new Date(value));

export const cornerSchema = z.object({
  latitude: z.number().finite().gte(-90).lte(90),
  longitude: z.number().finite().gte(-180).lte(180),
  accuracyM: z.number().finite().positive().max(10_000),
  capturedAt: isoTime,
});

/** One more corner than the rule allows, in case the walk ends back on the first corner. */
export const surveySchema = z.object({
  startedAt: isoTime,
  finishedAt: isoTime,
  corners: z.array(cornerSchema).min(surveyRules.minCorners).max(surveyRules.maxCorners + 1),
});

export const seasonText = z.string().trim().min(1).max(80);

export const optionalText = (max: number) => z.string().trim().max(max).optional();

export const pointSchema = z.object({
  latitude: z.number().finite().gte(-90).lte(90),
  longitude: z.number().finite().gte(-180).lte(180),
});

export const formFields = {
  officerName: optionalText(120),
  project: optionalText(120),
  caneGroup: optionalText(120),
  zone: optionalText(120),
  province: optionalText(120),
  district: optionalText(120),
  subdistrict: optionalText(120),
  village: optionalText(120),
  rootNo: optionalText(40),
  sequenceNo: optionalText(40),
  prevPlotNo: optionalText(120),
  caneType: optionalText(120),
  caneVariety: optionalText(120),
  ownership: optionalText(120),
  terrain: optionalText(120),
  hasLoss: optionalText(200),
  lossRai: z.number().finite().nonnegative().optional(),
  targetYield: z.number().finite().nonnegative().max(30).optional(),
  note: optionalText(2000),
  groupKind: z.enum(["harvest", "maintain"]).optional(),
};

export async function assertSeason(season: string): Promise<void> {
  const known = await findOption("productionYears", season);
  if (!known) throw new HttpError(400, "ปีการผลิตไม่อยู่ในตัวเลือก");
}

export const createPlotBody = z
.object({
  id: clientId,
  name: z.string().trim().min(1).max(120),
  variety: z.string().trim().max(120).default(""),
  season: seasonText.optional(),
  productionYear: seasonText.optional(),
  farmerId: z.string().trim().min(1).max(64).optional(),
  ...formFields,
  survey: surveySchema.optional(),
  points: z.array(pointSchema).min(surveyRules.minCorners).max(surveyRules.maxCorners).optional(),
})
.refine((value) => value.survey !== undefined || value.points !== undefined, {
  message: "ต้องมีจุดมุมของแปลง",
});

export const updatePlotBody = z
.object({
  version: baseVersion,
  name: z.string().trim().min(1).max(120).optional(),
  variety: z.string().trim().max(120).optional(),
  season: seasonText.optional(),
  productionYear: seasonText.optional(),
  ...formFields,
  survey: surveySchema.optional(),
  cutStatus: z.enum(cutStatuses).optional(),
})
.refine((value) => Object.entries(value).some(([key, item]) => key !== "version" && item !== undefined), {
  message: "ไม่มีข้อมูลให้แก้",
});

export const overlapCheckBody = z
.object({
  survey: surveySchema.optional(),
  points: z.array(pointSchema).min(surveyRules.minCorners).max(surveyRules.maxCorners).optional(),
  season: seasonText,
  plotId: z.string().trim().min(1).max(64).optional(),
  farmerId: z.string().trim().min(1).max(64).optional(),
})
.refine((value) => value.survey !== undefined || value.points !== undefined, {
  message: "ต้องมีจุดมุมของแปลง",
});

/** Boundary saves wait on one lock, so give them longer than Prisma's 5 second default. */
export const boundaryTx = { maxWait: 10_000, timeout: 20_000 };

/** Call with the boundary lock held. */
export async function assertFits(
  tx: Prisma.TransactionClient,
  measured: MeasuredSurvey,
  farmerId: string,
  season: string,
  plotId?: string,
) {
  if (!(await isValidRing(tx, measured.ring))) {
    throw new HttpError(400, "ขอบแปลงไม่ถูกต้อง", { code: "SURVEY_INVALID"});
  }
  const rows = await overlappingPlots(tx, measured.ring, season, plotId);
  const conflicts = blockingOverlaps(rows, measured.areaSqm, farmerId);
  if (conflicts.length > 0) throw overlapError(conflicts);
  
}

export function surveyRecord(plotId: string, survey: Survey, measured: MeasuredSurvey) {
  return {
    plotId,
    startedAt: survey.startedAt,
    finishedAt: survey.finishedAt,
    areaSqm: measured.areaSqm,
    corners: measured.corners.map((corner) => ({
      latitude: corner.latitude,
      longitude: corner.longitude,
      accuracyM: corner.accuracyM,
      capturedAt: corner.capturedAt.toISOString(),
    })),
  };
}

export function measurePoints(points: LatLng[]): MeasuredSurvey {
  const ring = normalizeRing(points);
  if (ring.length < surveyRules.minCorners) {
    throw new HttpError(400, `ต้องมีจุดมุมอย่างน้อย ${surveyRules.minCorners} จุด`, { code: "SURVEY_INVALID"});
  }
  const crossing = firstCrossingEdge(ring);
  if (crossing >= 0) {
    throw new HttpError(400, `ขอบแปลงตัดกันเองที่ช่วงมุม ${crossing}`, {
       code: "SURVEY_CROSSING",
       corner: crossing + 1,      
      });
  }
  const areaSqm = polygonAreaSqm(ring);
  if (areaSqm < surveyRules.minAreaSqm) {
    throw new HttpError(400, `แปลงต้องใหญ่อย่างน้อย ${surveyRules.minAreaSqm} ตารางเมตร`, { code: "SURVEY_INVALID"});
  }
  const capturedAt = new Date();
  return {
    ring,
    areaSqm,
    center: ringCenter(ring),
    corners: ring.map((point) => ({...point, accuracyM: 0, capturedAt})),
  };
  };

/** ชาวไร่ได้ตัวเอง นักส่งเสริมได้ชาวไร่ในความดูแลที่ส่ง farmerId มา */
export async function plotOwnerFor(user: AuthUser, farmerId: string | undefined): Promise<string> {
  if (user.role === "OFFICER") {
    if (!farmerId) throw new HttpError(400, "ต้องเลือกชาวไร่");
    const link = await officerCaresFor(user.id, farmerId);
    if (!link) throw new HttpError(404, "ไม่พบชาวไร่");
    return farmerId;
  }
  if (user.role !== "FARMER") throw new HttpError(403, "เฉพาะชาวไร่ที่สร้างแปลงได้");
  if (farmerId && farmerId !== user.id) throw new HttpError(403, "บันทึกแปลงได้เฉพาะตัวคุณเอง");
  return user.id;
}
