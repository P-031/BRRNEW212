-- Soft delete แปลง (BRR) — เพิ่มอย่างเดียว ไม่ลบ/ไม่แก้ข้อมูลเดิม รันซ้ำได้ปลอดภัย
-- ใช้: Get-Content prisma\sql\plot_soft_delete.sql -Raw | npx prisma db execute --stdin
ALTER TABLE "Plot"
  ADD COLUMN IF NOT EXISTS "deletedAt" TIMESTAMP(3),
  ADD COLUMN IF NOT EXISTS "deletedBy" TEXT,
  ADD COLUMN IF NOT EXISTS "restoredAt" TIMESTAMP(3);

-- หน้า "ถังขยะ" / งานลบถาวร (ตรงกับ @@index([deletedAt]) ใน schema)
CREATE INDEX IF NOT EXISTS "Plot_deletedAt_idx" ON "Plot"("deletedAt");

-- Partial indexes เฉพาะแปลงที่ยังไม่ถูกลบ
CREATE INDEX IF NOT EXISTS "Plot_live_season_updatedAt_id_idx" ON "Plot"(season, "updatedAt", id)
  WHERE "deletedAt" IS NULL AND published = true;
CREATE INDEX IF NOT EXISTS "Plot_live_published_createdAt_id_idx" ON "Plot"(published, "createdAt", id)
  WHERE "deletedAt" IS NULL;
CREATE INDEX IF NOT EXISTS "Plot_live_farmerId_season_idx" ON "Plot"("farmerId", season)
  WHERE "deletedAt" IS NULL;
-- GiST ไม่ใส่ published เพราะการเช็กทับต้องเห็นแปลงรออนุมัติด้วย
CREATE INDEX IF NOT EXISTS "Plot_boundary_live_gist" ON "Plot" USING GIST (boundary)
  WHERE "deletedAt" IS NULL;

-- tombstone ของ scope=all (ตรงกับ @@index([season, deletedAt]) ใน schema)
CREATE INDEX IF NOT EXISTS "DeletedRecord_season_deletedAt_idx" ON "DeletedRecord"(season, "deletedAt");
