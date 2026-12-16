import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { ringFromGeoJson } from "./geojsonRing";

describe("ringFromGeoJson", () => {
    it("returns an empty ring when there is no text", () => {
        assert.deepEqual(ringFromGeoJson(null), []);
        assert.deepEqual(ringFromGeoJson(""), []);
    });

    it("returns an empty ring when coordinates are missing", () => {
        assert.deepEqual(ringFromGeoJson(JSON.stringify({ type: "Polygon" })), []);
    });

    it("reads longitude latitude order and drops the closing corner", () => {
        const text = JSON.stringify({
            type: "Polygon",
            coordinates: [
                [
                    [100.12, 14.47],
                    [100.13, 14.47],
                    [100.13, 14.48],
                    [100.12, 14.47],
                ],
            ],
        });
        assert.deepEqual(ringFromGeoJson(text), [
            { latitude: 14.47, longitude: 100.12 },
            { latitude: 14.47, longitude: 100.13 },
            { latitude: 14.48, longitude: 100.13 },
        ]);
    });
});