import { Router } from "express";
import { currentUser } from "../auth/auth";
import { route } from "../http/http";
import { send } from "./field/shared/reply";
import { syncSince } from "./sync.service";

export const syncRouter = Router();

syncRouter.get(
  "/sync",
  route(async (req, res) => {
    send(res, await syncSince(currentUser(req), req.query));
  }),
);
