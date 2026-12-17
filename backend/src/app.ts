import cors from "cors";
import express from "express";
import { rateLimit } from "express-rate-limit";
import { requireAuth } from "./auth/auth";
import { env } from "./config/env";
import { errorHandler } from "./http/http";
import { prisma } from "./db/prisma";
import { accountRouter } from "./routes/account";
import { fieldRouter } from "./routes/field/index";
import { sessionRouter } from "./routes/session";
import { syncRouter } from "./routes/sync";
import { metaRouter } from "./routes/meta";
import { mockPlotsLabRouter } from "./lab/mockPlots.route";
import {  uploadDir } from "./http/upload";
import compression from "compression";

export function createApp() {
  const app = express();
  if (process.env.TRUST_PROXY === "1") {
    app.set("trust proxy", 1);
  }
  app.disable("x-powered-by");
  app.use((_req, res, next) => {
    res.setHeader("X-Content-Type-Options", "nosniff");
    res.setHeader("X-Frame-Options", "DENY");
    res.setHeader("Referrer-Policy", "no-referrer");
    next();
  });
  app.use(compression());
  app.use(express.json({ limit: "1mb" }));
  if (process.env.NODE_ENV !== "production" || process.env.LOG_REQUESTS === "1") {
    app.use((req, res, next) => {
      if (req.path === "/ready" || req.path === "/health") {
        next();
        return;
      }
      res.on("finish", () => {
        const reason = typeof res.locals.errorText === "string" ? ` - ${res.locals.errorText}` : "";
        const line = `${req.method} ${req.originalUrl} ${res.statusCode}${reason}`;
        if (res.statusCode >= 400) console.error(`\x1b[31m${line}\x1b[0m`);
        else console.log(line);
      });
      next();
    });
  }

  app.use(cors({ origin: env.corsOrigins.length ? env.corsOrigins : true, credentials: true }));

  app.get("/health", (_req, res) => {
    res.json({ ok: true });
  });
  app.get("/ready", async (_req, res) => {
    try {
      await prisma.$queryRaw`SELECT 1`;
      res.json({ ok: true });
    } catch {
      res.status(503).json({ ok: false, error: "ยังต่อฐานข้อมูลไม่ได้" });
    }
  });

  const limitOptions = {
    windowMs: 60_000,
    max: 10,
    standardHeaders: true,
    legacyHeaders: false,
    message: { error: "เรียกบ่อยเกินไป กรุณารอสักครู่แล้วลองใหม่"},
  };
  app.use("/api/v1/auth/token", rateLimit(limitOptions));
  app.use("/api/v1/auth/refresh", rateLimit({ ...limitOptions, max: 30 }));
  app.use(sessionRouter);
  if (process.env.NODE_ENV !== "production") {
    app.use(mockPlotsLabRouter);
  }
  app.use(requireAuth);
  app.use("/uploads", express.static(uploadDir));
  app.use(accountRouter);
  app.use(metaRouter);
  app.use(fieldRouter);
  app.use(syncRouter);
  app.use((_req, res) => {
    res.status(404).json({ error: "ไม่พบเส้นทาง" });
  });
  app.use(errorHandler);
  return app;
}
