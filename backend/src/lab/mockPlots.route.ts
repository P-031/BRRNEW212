import { Router } from "express";
import { prisma } from "../db/prisma";
import { ramCache } from "./ramCache";

export const mockPlotsLabRouter = Router();

// ตั้งชื่อ key แยกตามปี จะได้ไม่ปนกัน เช่น "mock-plots:2569/70"
function cacheKey(season: string) {
  return `mock-plots:${season}`;
}

function readSeason(value: unknown) {
  return typeof value === "string" && value.length > 0 ? value : "2569/70";
}

function readText(value: unknown, fallback: string) {
  return typeof value === "string" && value.length > 0 ? value : fallback;
}

// เวลาที่ใช้ หน่วยวินาที (ทศนิยม 4 ตำแหน่ง) เช่น { seconds: 0.7421, time: "0.7421 s" }
function elapsed(started: number) {
  const seconds = Math.round(((performance.now() - started) / 1000) * 10000) / 10000;
  return { seconds, time: `${seconds.toFixed(4)} s` };
}

// GET /lab/mock-plots?season=2569/70          → ใช้ RAM cache (Miss แล้วค่อยไป DB)
// GET /lab/mock-plots?season=2569/70&nocache=1 → ข้าม cache ไปดึง DB ตรงๆ (ไม่เขียนลง cache)
mockPlotsLabRouter.get("/lab/mock-plots", async (req, res) => {
  const started = performance.now();
  const season = readSeason(req.query.season);
  const key = cacheKey(season);
  const noCache = req.query.nocache === "1";

  if (noCache) {
    const items = await prisma.mockPlot.findMany({
      where: { season },
      orderBy: { id: "asc" },
    });
    res.json({ source: "database (nocache)", ...elapsed(started), count: items.length, season, items });
    return;
  }

  const cached = ramCache.get<unknown[]>(key);
  if (cached) {
    res.json({ source: "ram-cache", ...elapsed(started), count: cached.length, season, items: cached });
    return;
  }

  const items = await prisma.mockPlot.findMany({
    where: { season },
    orderBy: { id: "asc" },
  });
  ramCache.set(key, items);

  res.json({ source: "database", ...elapsed(started), count: items.length, season, items });
});

// GET /lab/mock-plots/cache-stats  ดูสถิติ hit/miss และ key ที่อยู่ใน RAM
mockPlotsLabRouter.get("/lab/mock-plots/cache-stats", (_req, res) => {
  res.json(ramCache.stats());
});

// POST /lab/mock-plots/cache-clear  ล้าง cache ทั้งหมด (ไว้กดตอนเริ่มเดโม)
mockPlotsLabRouter.post("/lab/mock-plots/cache-clear", (_req, res) => {
  ramCache.clear();
  res.json({ ok: true, cleared: true });
});

// POST /lab/mock-plots  เพิ่มแปลงทดลอง 1 แปลง แล้วล้าง cache ของปีนั้นทันที (Invalidation)
mockPlotsLabRouter.post("/lab/mock-plots", async (req, res) => {
  const body = (req.body ?? {}) as Record<string, unknown>;
  const season = readSeason(body.season);
  const areaRai = typeof body.areaRai === "number" && Number.isFinite(body.areaRai) ? body.areaRai : 10;
  const created = await prisma.mockPlot.create({
    data: {
      season,
      code: readText(body.code, `MOCK-NEW-${Date.now()}`),
      name: readText(body.name, "แปลงทดลองที่เพิ่มใหม่"),
      zone: readText(body.zone, "เขต 1"),
      caneType: readText(body.caneType, "อ้อยปลูกใหม่"),
      areaRai,
    },
  });
  const cleared = ramCache.delete(cacheKey(season));
  res.status(201).json({ ok: true, id: created.id, season, cacheCleared: cleared });
});

// DELETE /lab/mock-plots/:id  ลบแปลงทดลอง 1 แปลง แล้วล้าง cache ของปีนั้นทันที (Invalidation)
mockPlotsLabRouter.delete("/lab/mock-plots/:id", async (req, res) => {
  const id = Number(req.params.id);
  if (!Number.isInteger(id)) {
    res.status(400).json({ error: "id ต้องเป็นตัวเลข" });
    return;
  }
  const found = await prisma.mockPlot.findUnique({ where: { id } });
  if (!found) {
    res.status(404).json({ error: "ไม่พบแปลงทดลองนี้" });
    return;
  }
  await prisma.mockPlot.delete({ where: { id } });
  const cleared = ramCache.delete(cacheKey(found.season));
  res.json({ ok: true, id, season: found.season, cacheCleared: cleared });
});
