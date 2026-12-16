import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { areaFields, formatDate, publicProfile, plotSummary }from "./serialize";

describe("formatDate", () => {
    it("formats a UTC date as YYYY-MM-DD", () => {
        assert.equal(formatDate(new Date("2026-01-05T00:00:00.000Z")), "2026-01-05");
    });

    it("pads month and day with zero", () => {
        // 17:00 UTC of 30 Nov is already 1 Dec in Thailand (UTC+7)
        assert.equal(formatDate(new Date("2026-11-30T17:00:00.000Z")), "2026-11-30");
    });
});

describe("publiProfile", () => {
    it("retuens public fields and maps OFFICER to officer", () => {
        assert.deepEqual(
            publicProfile({
                id: "u1",
                username: "officer1",
                role: "OFFICER",
                displayName: "Officer One",
            }),
            {
            id: "u1",
            username: "officer1",
            displayName: "Officer One",
            role: "officer",
            },
        );
    });

    it("maps FARMER to farmer", () => {
        assert.equal(
            publicProfile({
                id: "u2",
                username: "farmer1",
                role: "FARMER",
                displayName: "Farmer One",
            }).role,
            "farmer",
        );
    });
});

describe("areaFields", () => {
    it("keeps square meters and splits Thai area", () => {
        assert.deepEqual(areaFields(1600), {
            areaSqm: 1600,
            area: { rai: 1, ngan: 0, wa: 0, raiDecimal: 1 },
        });
    });
});

const samplePlot = {
    id: "p1",
    name: "แปลง 1",
    variety: "",
    areaSqm: 1600,
    centerLat: 15.0,
    centerLng: 102.0,
    version: 1,
    surveyedAt: null,
    createdAt: new Date("2026-01-01T00:00:00.000Z"),
    updatedAt: new Date("2026-01-01T00:00:00.000Z"),
    season : "2569/70",
    farmer: { id: "u2", username: "farmer1", displayName: "farmer one", phone: null, email: null},
};

describe("plotSummary", () => {
    it("sends photoUrl as null when the plot has no photo", () => {
        assert.equal(plotSummary(samplePlot).photoUrl, null);
    });

    it("sends the stored photoUrl", () => {
        const out = plotSummary({ ...samplePlot, photoUrl: "/uploads/plots/a.jpg" });
        assert.equal(out.photoUrl, "/uploads/plots/a.jpg");
    });
});
