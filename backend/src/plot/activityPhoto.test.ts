import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { activityPhotoJson, assertPhotoSlot, maxActivityPhotos } from "./activityPhoto";

describe("assertPhotoSlot", () => {
    it("allows a photo while there is room", () => {
        assert.doesNotThrow(() => assertPhotoSlot(0));
        assert.doesNotThrow(() => assertPhotoSlot(maxActivityPhotos - 1));
    });

    it("refuses once the activity is full", () => {
        assert.throws(() => assertPhotoSlot(maxActivityPhotos), /ไม่เกิน 3 รูป/);
    });
});

describe("activityPhotoJson", () => {
    it("sends the date as ISO text", () => {
        assert.deepEqual(
            activityPhotoJson({id: "ph1", url: "/uploads/activities/a.jpg", createdAt: new Date("2026-12-01T03:00:00.000Z")}),
            { id: "ph1", url: "/uploads/activities/a.jpg", createdAt: "2026-12-01T03:00:00.000Z"}
        );
    });
});