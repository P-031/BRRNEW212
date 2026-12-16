import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { pathId } from "../shared/common";
import { listRiskPoints, saveConfirm, saveCut, saveProject, saveRiskPoint } from "./plotForms.service";
import { send } from "../shared/reply";

export const plotFormsRouter = Router();

plotFormsRouter.get(
  "/risk-points",
  route(async (req, res) => {
    send(res, await listRiskPoints(currentUser(req)));
  }),
);

plotFormsRouter.put(
  "/plots/:plotId/risk-point",
  route(async (req, res) => {
    send(res, await saveRiskPoint(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

plotFormsRouter.put(
  "/plots/:plotId/project",
  route(async (req, res) => {
    send(res, await saveProject(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

plotFormsRouter.put(
  "/plots/:plotId/confirm",
  route(async (req, res) => {
    send(res, await saveConfirm(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

plotFormsRouter.put(
  "/plots/:plotId/cut",
  route(async (req, res) => {
    send(res, await saveCut(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);
