import { lockBoundaries, writeBoundary } from "../../../plot/boundary";
import { HttpError } from "../../../http/http";
import { refuseDeleted, versionConflict, versionQuery, wasDeletedBy } from "../../../plot/offline";
import { blockingOverlaps } from "../../../plot/overlap";
import { ownedPlot, requireFarmer, toDetail, visiblePlot } from "../../../plot/plotAccess";
import { pickSeason } from "../../../plot/plotSeason";
import { areaFields } from "../../../plot/serialize";
import { measureSurvey } from "../../../plot/survey";
import type { AuthUser } from "../../../auth/types";
import { savePhoto } from "../../../http/upload";
import { field } from "../shared/common";
import { transaction } from "../shared/db";
import {
  createPlot,
  createSurvey,
  deleteMany,
  findForDelete,
  findOwner,
  overlaps,
  rememberDeleted,
  setPhoto,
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

  const removed = await transaction(async (tx) => {
    const result = await deleteMany(tx, plotId, version);
    if (result.count === 0) return false;
    await rememberDeleted(tx, { plotId, farmerId: user.id, season: plot.season });
    return true;
  });
  if (!removed) throw versionConflict(await toDetail(await visiblePlot(user, plotId)));
  await forgetPlotDetail(plotId);
  if (plot.published) {
    await forgetPlotList();
    await forgetYearCounts();
  }
  return noContent();
}

export async function saveParcelPhoto(user: AuthUser, plotId: string, file: Express.Multer.File | undefined) {
  const plot = await ownedPlot(user, plotId);
  const photoUrl = await savePhoto("plots", file);
  await setPhoto(plot.id, photoUrl);
  await forgetPlotDetail(plot.id);
  if (plot.published) await forgetPlotList();
  return ok({ photoUrl });
}
