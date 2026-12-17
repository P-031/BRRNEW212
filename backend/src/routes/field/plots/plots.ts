import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { field, pathId, queryText } from "../shared/common";
import { listMapPlots, listPackedPlotChanges, listPlotChanges, listPlotOutline, listPlotRisks, listPlotSurveys, listPlots, listSeasons, listYears, plotDetail, surveyRuleSet } from "./plots.service";
import { send } from "../shared/reply";
import { listDeletedParcels } from "../plotEdits/plotEdits.service";

export const plotsRouter = Router();

plotsRouter.get("/survey-rules", (_req, res) => {
  send(res, surveyRuleSet());
});

plotsRouter.get(
  "/seasons",
  route(async (req, res) => {
    send(res, await listSeasons(currentUser(req), req.query));
  }),
);

plotsRouter.get(
  "/plots/years",
  route(async (req, res) => {
    send(res, await listYears(currentUser(req), req.query));
  }),
);

plotsRouter.get(
  "/plots",
  route(async (req, res) => {
    send(res, await listPlots(currentUser(req), req.query));
  }),
);

plotsRouter.get(
  "/plots/outline",
  route(async (req, res) => {
    send(res, await listPlotOutline(currentUser(req), req.query));
  }),
);

plotsRouter.get(
  "/plots/risks",
  route(async (req, res) => {
    send(res, await listPlotRisks(currentUser(req), req.query));
  }),
);

plotsRouter.get(
  "/plots/map",
  route(async (req, res) => {
    send(res, await listMapPlots(currentUser(req), req.query));
  }),
);

plotsRouter.get(
  "/plots/changes",
  route(async (req, res) => {
    if (queryText(field(req.query, "pack")) === "1") {
      send(res, await listPackedPlotChanges(currentUser(req), req.query));
    } else {
      send(res, await listPlotChanges(currentUser(req), req.query));
    }
  }),
);

/** ต้องอยู่ก่อน /plots/:plotId */
plotsRouter.get(
  "/plots/deleted",
  route(async (req, res) => {
    send(res, await listDeletedParcels(currentUser(req), req.query));
  }),
);

plotsRouter.get(
  "/plots/:plotId",
  route(async (req, res) => {
    send(res, await plotDetail(currentUser(req), pathId(req.params.plotId)));
  }),
);

plotsRouter.get(
  "/plots/:plotId/surveys",
  route(async (req, res) => {
    send(res, await listPlotSurveys(currentUser(req), pathId(req.params.plotId)));
  }),
);
