import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { listNotifications, markNotificationsRead } from "./notifications.service";
import { send } from "../shared/reply";

export const notificationsRouter = Router();

notificationsRouter.get(
  "/notifications",
  route(async (req, res) => {
    send(res, await listNotifications(currentUser(req)));
  }),
);

notificationsRouter.post(
  "/notifications/read",
  route(async (req, res) => {
    send(res, await markNotificationsRead(currentUser(req)));
  }),
);
