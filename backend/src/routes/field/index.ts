import { Router } from "express";
import { activitiesRouter } from "./activities/activities";
import { notificationsRouter } from "./notifications/notifications";
import { plotEditsRouter } from "./plotEdits/plotEdits";
import { plotFormsRouter } from "./plotForms/plotForms";
import { plotRequestsRouter } from "./plotRequests/plotRequests";
import { plotsRouter } from "./plots/plots";
import { tasksRouter } from "./tasks/tasks";
import { yieldsRouter } from "./yields/yields";

/** plotsRouter must stay first: /plots/years, /plots/map, /plots/changes come before /plots/:plotId. */
export const fieldRouter = Router();

fieldRouter.use(plotsRouter);
fieldRouter.use(plotEditsRouter);
fieldRouter.use(plotRequestsRouter);
fieldRouter.use(activitiesRouter);
fieldRouter.use(yieldsRouter);
fieldRouter.use(tasksRouter);
fieldRouter.use(plotFormsRouter);
fieldRouter.use(notificationsRouter);
