import { Router } from "express";
import { currentUser } from "../auth/auth";
import { route } from "../http/http";
import { send } from "./field/shared/reply";
import { metaOptions } from "./meta.service";

export const metaRouter = Router();

metaRouter.get(
  "/meta/options",
  route(async (req, res) => {
    send(res, await metaOptions(currentUser(req)));
  }),
);
