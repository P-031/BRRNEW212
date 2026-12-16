import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { pathId } from "../shared/common";
import { createPlotRequest, decidePlotRequest, listPlotRequests } from "./plotRequests.service";
import { send } from "../shared/reply";

export const plotRequestsRouter = Router();

plotRequestsRouter.post(
  "/plots/:plotId/requests",
  route(async (req, res) => {
    send(res, await createPlotRequest(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

plotRequestsRouter.get(
  "/plot-requests",
  route(async (req, res) => {
    send(res, await listPlotRequests(currentUser(req), req.query));
  }),
);

plotRequestsRouter.patch(
  "/plot-requests/:requestId",
  route(async (req, res) => {
    send(res, await decidePlotRequest(currentUser(req), pathId(req.params.requestId), req.body));
  }),
);
