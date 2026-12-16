import { Router } from "express";
import { currentUser } from "../auth/auth";
import { route } from "../http/http";
import { singlePhoto } from "../http/upload";
import {
  changePassword,
  currentAccount,
  farmerList,
  linkFarmer,
  officerList,
  saveAccountPhoto,
  unlinkFarmer,
  updateAccount,
} from "./account.service";
import { send } from "./field/shared/reply";

export const accountRouter = Router();

accountRouter.get(
  "/me",
  route(async (req, res) => {
    send(res, currentAccount(currentUser(req)));
  }),
);

accountRouter.patch(
  "/me",
  route(async (req, res) => {
    send(res, await updateAccount(currentUser(req), req.body));
  }),
);

accountRouter.post(
  "/me/photo",
  singlePhoto,
  route(async (req, res) => {
    send(res, await saveAccountPhoto(currentUser(req), req.file));
  }),
);

accountRouter.put(
  "/me/password",
  route(async (req, res) => {
    send(res, await changePassword(currentUser(req), req.body));
  }),
);

accountRouter.get(
  "/officers",
  route(async (_req, res) => {
    send(res, await officerList());
  }),
);

accountRouter.get(
  "/farmers",
  route(async (req, res) => {
    send(res, await farmerList(currentUser(req)));
  }),
);

accountRouter.post(
  "/farmers",
  route(async (req, res) => {
    send(res, await linkFarmer(currentUser(req), req.body));
  }),
);

accountRouter.delete(
  "/farmers/:farmerId",
  route(async (req, res) => {
    send(res, await unlinkFarmer(currentUser(req), req.params.farmerId));
  }),
);
