CREATE TABLE IF NOT EXISTS "ActivityPhoto" (
    "id" TEXT NOT NULL,
    "activityId" TEXT NOT NULL,
    "url" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "ActivityPhoto_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "ActivityPhoto_activityId_fkey" FOREIGN KEY ("activityId")
    REFERENCES "PlotActivity"("id") ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE INDEX IF NOT EXISTS "ActivityPhoto_activityId_idx" ON "ActivityPhoto"("activityId");