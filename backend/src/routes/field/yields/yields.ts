import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { pathId } from "../shared/common";
import { send } from "../shared/reply";
import { createYield, deleteYield, listYields, updateYield } from "./yields.service";

export const yieldsRouter = Router();

yieldsRouter.get(
  "/plots/:plotId/yields",
  route(async (req, res) => {
    send(res, await listYields(currentUser(req), pathId(req.params.plotId)));
  }),
);

yieldsRouter.post(
  "/plots/:plotId/yields",
  route(async (req, res) => {
    send(res, await createYield(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

yieldsRouter.patch(
  "/yields/:yieldId",
  route(async (req, res) => {
    send(res, await updateYield(currentUser(req), pathId(req.params.yieldId), req.body));
  }),
);

yieldsRouter.delete(
  "/yields/:yieldId",
  route(async (req, res) => {
    send(res, await deleteYield(currentUser(req), pathId(req.params.yieldId), req.query));
  }),
);
