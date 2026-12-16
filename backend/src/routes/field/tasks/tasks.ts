import { Router } from "express";
import { currentUser } from "../../../auth/auth";
import { route } from "../../../http/http";
import { pathId } from "../shared/common";
import { send } from "../shared/reply";
import { createTask, deleteTask, listTasks, updateTask } from "./tasks.service";

export const tasksRouter = Router();

tasksRouter.get(
  "/plots/:plotId/tasks",
  route(async (req, res) => {
    send(res, await listTasks(currentUser(req), pathId(req.params.plotId)));
  }),
);

tasksRouter.post(
  "/plots/:plotId/tasks",
  route(async (req, res) => {
    send(res, await createTask(currentUser(req), pathId(req.params.plotId), req.body));
  }),
);

tasksRouter.patch(
  "/tasks/:taskId",
  route(async (req, res) => {
    send(res, await updateTask(currentUser(req), pathId(req.params.taskId), req.body));
  }),
);

tasksRouter.delete(
  "/tasks/:taskId",
  route(async (req, res) => {
    send(res, await deleteTask(currentUser(req), pathId(req.params.taskId), req.query));
  }),
);
