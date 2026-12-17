import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { singlePhoto } from "../../../http/upload";
import { pathId } from "../shared/common";
import { checkOverlap, createParcel, deleteParcel, restoreParcel, saveParcelPhoto, updateParcel } from "./plotEdits.service";
import { send } from "../shared/reply";

export const plotEditsRouter = Router();

plotEditsRouter.post(
  "/plots/overlap-check",
  route(async (req, res) => {
    send(res, await checkOverlap(currentUser(req), req.body));
  }),
);

plotEditsRouter.post(
  "/plots",
  route(async (req, res) => {
    send(res, await createParcel(currentUser(req), req.body));
  }),
);

plotEditsRouter.patch(
  "/plots/:plotId",
  route(async (req, res) => {
    send(res, await updateParcel(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

plotEditsRouter.delete(
  "/plots/:plotId",
  route(async (req, res) => {
    send(res, await deleteParcel(currentUser(req), pathId(req.params.plotId), req.query));
  }),
);

plotEditsRouter.post(
  "/plots/:plotId/restore",
  route(async (req, res) => {
    send(res, await restoreParcel(currentUser(req), pathId(req.params.plotId)));
  }),
);

plotEditsRouter.post(
  "/plots/:plotId/photo",
  singlePhoto,
  route(async (req, res) => {
    send(res, await saveParcelPhoto(currentUser(req), pathId(req.params.plotId), req.file));
  }),
);
