import { lockBoundaries, readBoundaryIn, writeBoundary } from "../../../plot/boundary";
import { restoreOverlapMessage } from "../../../plot/live";
import { HttpError } from "../../../http/http";
import { refuseDeleted, versionConflict, versionQuery, wasDeletedBy } from "../../../plot/offline";
import { blockingOverlaps } from "../../../plot/overlap";
import {
  farmerIdsForList,
  mayEditPlot,
  ownedPlot,
  requireFarmer,
  requireOfficer,
  toDetail,
  visiblePlot,
} from "../../../plot/plotAccess";
import { pickSeason } from "../../../plot/plotSeason";
import { areaFields } from "../../../plot/serialize";
import { measureSurvey } from "../../../plot/survey";
import type { AuthUser } from "../../../auth/types";
import { savePhoto } from "../../../http/upload";
import { field, queryText } from "../shared/common";
import { transaction } from "../shared/db";
import {
  createPlot,
  createSurvey,
  findForDelete,
  findOwner,
  forgetDeleted,
  listDeleted,
  overlaps,
  overlapsIn,
  rememberDeleted,
  restore,
  setPhoto,
  softDelete,
  updateFields,
} from "./plotEdits.repository";
import {
  assertFits,
  assertSeason,
  boundaryTx,
  createPlotBody,
  measurePoints,
  overlapCheckBody,
  plotOwnerFor,
  surveyRecord,
  updatePlotBody,
} from "../shared/plotHelpers";
import { notifyUsers } from "../notifications/notifications.repository";
import { createMeasureRequest, officersOf } from "../plotRequests/plotRequests.repository";
import { created, noContent, ok } from "../shared/reply";
import { forgetPlotDetail } from "../plots/plotDetailCache";
import { forgetPlotList } from "../plots/plotListCache";
import { forgetYearCounts } from "../plots/yearCountsCache";
import { forgetPlotOutlines } from "../plots/plots.service";

const deletedError = () => new HttpError(410, "แปลงนี้ถูกลบไปแล้ว", { code: "DELETED" });

/** แปลงถูกลบ (soft) และผู้เรียกมีสิทธิ์กับแปลงนี้ → 410 ให้แอปย้ายงานในคิวไป "รายการแก้ไม่สำเร็จ" */
async function refuseSoftDeleted(user: AuthUser, plotId: string): Promise<void> {
  const plot = await findForDelete(plotId);
  if (plot?.deletedAt && (await mayEditPlot(user, plot.farmerId))) throw deletedError();
}

/** Same checks as saving, without saving. Lets the app warn while the farmer is still in the field. */
export async function checkOverlap(user: AuthUser, body: unknown) {
  const input = overlapCheckBody.parse(body);
  let farmerId = user.id;
  if (input.plotId) {
    requireFarmer(user);
    await ownedPlot(user, input.plotId);
  } else {
    await assertSeason(input.season);
    farmerId = await plotOwnerFor(user, input.farmerId);
  }

  const measured = input.survey ? measureSurvey(input.survey, new Date()) : measurePoints(input.points!);
  const rows = await overlaps(measured.ring, input.season, input.plotId);
  const conflicts = blockingOverlaps(rows, measured.areaSqm, farmerId);
  const errorText =
    conflicts.length > 0
      ? `ทับ ${conflicts.length} แปลง (ปี ${input.season}): ${conflicts
          .map((item) => `${item.name ?? "แปลงชาวไร่อื่น"} ${item.overlapPercent}%`)
          .join(", ")}`
      : undefined;
  return ok(
    {
      ...areaFields(measured.areaSqm),
      points: measured.ring,
      conflicts,
    },
    errorText,
  );
}

export async function createParcel(user: AuthUser, body: unknown) {
  const input = createPlotBody.parse(body);
  const season = pickSeason(input.season, input.productionYear) ?? "";
  const farmerId = await plotOwnerFor(user, input.farmerId);
  const plotId = input.id;
  const existing = await findOwner(plotId);
  if (existing) {
    if (existing.farmerId !== farmerId) throw new HttpError(409, "รหัสแปลงนี้ถูกใช้แล้ว");
    // ส่งซ้ำจากคิวออฟไลน์หลังแปลงถูกลบไปแล้ว — ห้ามคืนแปลงนั้นเหมือนสร้างสำเร็จ
    if (existing.deletedAt) throw deletedError();
    return ok(await toDetail(await visiblePlot(user, plotId)));
  }
  await refuseDeleted("PLOT", plotId);
  if (season) await assertSeason(season);

  const measured = input.survey ? measureSurvey(input.survey, new Date()) : measurePoints(input.points!);
  const surveyedAt = input.survey?.finishedAt ?? new Date();
  const awaitsApproval = user.role === "FARMER";
  let requestId: string | undefined;
  await transaction(async (tx) => {
    await lockBoundaries(tx);
    await assertFits(tx, measured, farmerId, season);
    await createPlot(tx, {
      published: !awaitsApproval,
      id: plotId,
      farmerId,
      name: input.name,
      variety: input.caneVariety || input.variety,
      season,
      officerName: input.officerName,
      project: input.project,
      caneGroup: input.caneGroup,
      zone: input.zone,
      province: input.province,
      district: input.district,
      subdistrict: input.subdistrict,
      village: input.village,
      rootNo: input.rootNo,
      sequenceNo: input.sequenceNo,
      prevPlotNo: input.prevPlotNo,
      caneType: input.caneType,
      caneVariety: input.caneVariety,
      ownership: input.ownership,
      terrain: input.terrain,
      hasLoss: input.hasLoss,
      lossRai: input.lossRai,
      targetYield: input.targetYield,
      note: input.note,
      groupKind: input.groupKind,
      areaSqm: measured.areaSqm,
      centerLat: measured.center.latitude,
      centerLng: measured.center.longitude,
      surveyedAt,
    });
    await writeBoundary(tx, plotId, measured.ring);
    if (input.survey) {
      await createSurvey(tx, surveyRecord(plotId, input.survey, measured));
    }
    if (awaitsApproval) {
      const request = await createMeasureRequest(tx, {
        plotId,
        requester: user.displayName,
      });
      requestId = request.id;
    }
  }, boundaryTx);

  if (requestId) {
    const officers = await officersOf(farmerId);
    await notifyUsers(
      officers.map((item) => item.officerId),
      "มีแปลงรออนุมัติ",
      `${user.displayName}ส่งแปลง ${input.name} รออนุมัติ`,
      requestId,
    );
  }
  if (!awaitsApproval) {
    await forgetYearCounts();
    await forgetPlotList();
  }

  return created(await toDetail(await visiblePlot(user, plotId)));
}

export async function updateParcel(user: AuthUser, plotId: string, body: unknown) {
  await refuseSoftDeleted(user, plotId);
  const plot = await visiblePlot(user, plotId);
  const input = updatePlotBody.parse(body);
  const season = pickSeason(input.season, input.productionYear);
  if (season) await assertSeason(season);
  const survey = input.survey;
  const measured = survey ? measureSurvey(survey, new Date()) : undefined;
  if (measured && user.role !== "FARMER") {
    throw new HttpError(403, "เฉพาะเจ้าของแปลงที่แก้เส้นขอบได้");
  }

  const saved = await transaction(async (tx) => {
    if (measured) await lockBoundaries(tx);
    const updated = await updateFields(tx, plotId, input.version, {
      name: input.name,
      variety: input.caneVariety || input.variety,
      officerName: input.officerName,
      project: input.project,
      caneGroup: input.caneGroup,
      zone: input.zone,
      province: input.province,
      district: input.district,
      subdistrict: input.subdistrict,
      village: input.village,
      rootNo: input.rootNo,
      sequenceNo: input.sequenceNo,
      prevPlotNo: input.prevPlotNo,
      caneType: input.caneType,
      caneVariety: input.caneVariety,
      ownership: input.ownership,
      terrain: input.terrain,
      hasLoss: input.hasLoss,
      lossRai: input.lossRai,
      targetYield: input.targetYield,
      note: input.note,
      groupKind: input.groupKind,
      cutStatus: input.cutStatus,
      season,
      areaSqm: measured?.areaSqm,
      centerLat: measured?.center.latitude,
      centerLng: measured?.center.longitude,
      surveyedAt: survey?.finishedAt,
      version: { increment: 1 },
    });
    if (updated.count === 0) return false;
    // ย้ายปีการผลิต: tombstone ของปีเดิม ให้เครื่องที่ถือปีเดิมลบแปลงนี้ออก
    if (season !== undefined && season !== plot.season) {
      await rememberDeleted(tx, { plotId, farmerId: plot.farmerId, season: plot.season });
    }
    if (survey && measured) {
      await assertFits(tx, measured, plot.farmerId, season ?? plot.season, plotId);
      await writeBoundary(tx, plotId, measured.ring);
      await createSurvey(tx, surveyRecord(plotId, survey, measured));
    }
    return true;
  }, boundaryTx);

  const detail = await toDetail(await visiblePlot(user, plotId));
  if (!saved) throw versionConflict(detail);
  await forgetPlotDetail(plotId);
  if (plot.published) await forgetPlotList();
  if (plot.published && season !== undefined && season !== plot.season) await forgetYearCounts();
  if (plot.published && measured) forgetPlotOutlines();
  return ok(detail);
}

export async function deleteParcel(user: AuthUser, plotId: string, query: unknown) {
  requireFarmer(user);
  const version = versionQuery(field(query, "version"));

  const plot = await findForDelete(plotId);
  if (!plot || plot.farmerId !== user.id) {
    if (await wasDeletedBy("PLOT", plotId, user.id)) return noContent();
    throw new HttpError(404, "ไม่พบแปลง");
  }

  // ลบซ้ำจากคิวออฟไลน์ (ถูกลบแบบ soft ไปแล้ว)
  if (plot.deletedAt) return noContent();

  const removed = await transaction(async (tx) => {
    const result = await softDelete(tx, plotId, version, user.id);
    if (result.count === 0) return false;
    await rememberDeleted(tx, { plotId, farmerId: user.id, season: plot.season });
    return true;
  });
  if (!removed) {
    const current = await findForDelete(plotId);
    if (current?.deletedAt) return noContent();
    throw versionConflict(await toDetail(await visiblePlot(user, plotId)));
  }
  await forgetPlotCaches(plotId, plot.published);
  return noContent();
}

async function forgetPlotCaches(plotId: string, published: boolean) {
  await forgetPlotDetail(plotId);
  if (published) {
    await forgetPlotList();
    await forgetYearCounts();
    forgetPlotOutlines();
  }
}

/**
 * POST /plots/:plotId/restore — กู้คืนแปลงที่ถูกลบ (soft) เฉพาะเจ้าหน้าที่ที่ดูแลชาวไร่เจ้าของแปลง
 * ทำในทรานแซกชันเดียว: ล็อกขอบแปลง → เช็กทับแปลงที่ยังมีชีวิต → ล้าง deletedAt → ลบ tombstone
 * กู้ซ้ำ (แปลงยังไม่ถูกลบ) ตอบ 200 พร้อมรายละเอียดปัจจุบัน
 */
export async function restoreParcel(user: AuthUser, plotId: string) {
  requireOfficer(user, "เฉพาะเจ้าหน้าที่ที่กู้คืนแปลงได้");
  const plot = await findForDelete(plotId);
  if (!plot || !(await mayEditPlot(user, plot.farmerId))) throw new HttpError(404, "ไม่พบแปลง");
  if (!plot.deletedAt) return ok(await toDetail(await visiblePlot(user, plotId)));
  if (plot.season) await assertSeason(plot.season);

  const restored = await transaction(async (tx) => {
    await lockBoundaries(tx);
    const ring = await readBoundaryIn(tx, plotId);
    if (ring.length >= 3) {
      const rows = await overlapsIn(tx, ring, plot.season, plotId);
      const conflicts = blockingOverlaps(rows, plot.areaSqm, plot.farmerId);
      if (conflicts.length > 0) {
        throw new HttpError(409, restoreOverlapMessage, { code: "PLOT_OVERLAP", conflicts });
      }
    }
    const result = await restore(tx, plotId);
    if (result.count === 0) return false;
    await forgetDeleted(tx, plotId);
    return true;
  }, boundaryTx);

  if (restored) await forgetPlotCaches(plotId, plot.published);
  return ok(await toDetail(await visiblePlot(user, plotId)));
}

/** GET /plots/deleted — รายการแปลงที่ถูกลบของชาวไร่ในความดูแล (เจ้าหน้าที่เท่านั้น) */
export async function listDeletedParcels(user: AuthUser, query: unknown) {
  requireOfficer(user, "เฉพาะเจ้าหน้าที่ที่ดูแปลงที่ถูกลบได้");
  const farmerIds = await farmerIdsForList(user, queryText(field(query, "farmerId")));
  if (farmerIds.length === 0) return ok({ items: [] });
  const season = queryText(field(query, "season"));
  const rows = await listDeleted(farmerIds, season, 200);
  return ok({
    items: rows.map((row) => ({
      id: row.id,
      name: row.name,
      season: row.season,
      areaSqm: row.areaSqm,
      published: row.published,
      farmer: { id: row.farmer.id, username: row.farmer.username, displayName: row.farmer.displayName },
      deletedAt: row.deletedAt?.toISOString() ?? null,
      deletedBy: row.deletedBy,
      version: row.version,
    })),
  });
}

export async function saveParcelPhoto(user: AuthUser, plotId: string, file: Express.Multer.File | undefined) {
  const plot = await ownedPlot(user, plotId);
  const photoUrl = await savePhoto("plots", file);
  await setPhoto(plot.id, photoUrl);
  await forgetPlotDetail(plot.id);
  if (plot.published) await forgetPlotList();
  return ok({ photoUrl });
}
