import { Router } from "express";
import { route } from "../http/http";
import { send } from "./field/shared/reply";
import { login, refresh } from "./session.service";

export const sessionRouter = Router();

sessionRouter.post(
  "/api/v1/auth/token",
  route(async (req, res) => {
    send(res, await login(req.body));
  }),
);

sessionRouter.post(
  "/api/v1/auth/refresh",
  route(async (req, res) => {
    send(res, await refresh(req.body));
  }),
);
