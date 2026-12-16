import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { singlePhoto } from "../../../http/upload";
import {
  addActivityPhoto,
  createActivity,
  deleteActivity,
  listActivities,
  listActivityPhotos,
  listPlotActivities,
  updateActivity,
} from "./activities.service";
import { pathId } from "../shared/common";
import { send } from "../shared/reply";

export const activitiesRouter = Router();

activitiesRouter.get(
  "/activities",
  route(async (req, res) => {
    send(res, await listActivities(currentUser(req), req.query));
  }),
);

activitiesRouter.get(
  "/plots/:plotId/activities",
  route(async (req, res) => {
    send(res, await listPlotActivities(currentUser(req), pathId(req.params.plotId)));
  }),
);

activitiesRouter.post(
  "/plots/:plotId/activities",
  route(async (req, res) => {
    send(res, await createActivity(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

activitiesRouter.patch(
  "/activities/:activityId",
  route(async (req, res) => {
    send(res, await updateActivity(currentUser(req), pathId(req.params.activityId), req.body));
  }),
);

activitiesRouter.delete(
  "/activities/:activityId",
  route(async (req, res) => {
    send(res, await deleteActivity(currentUser(req), pathId(req.params.activityId), req.query));
  }),
);

activitiesRouter.get(
  "/activities/:activityId/photos",
  route(async (req, res) => {
    send(res, await listActivityPhotos(currentUser(req), pathId(req.params.activityId)));
  }),
);

activitiesRouter.post(
  "/activities/:activityId/photos",
  singlePhoto,
  route(async (req, res) => {
    send(res, await addActivityPhoto(currentUser(req), pathId(req.params.activityId), req.file));
  }),
);
