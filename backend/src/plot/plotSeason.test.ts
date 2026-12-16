import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { pickSeason } from "./plotSeason";

describe("pickSeason", () => {
    it("uses season when it is sent", () => {
        assert.equal(pickSeason("2569/70", "2568/69"), "2569/70");
    });

    it("uses productionYear when season is missing", () => {
        assert.equal(pickSeason(undefined, "2568/69"), "2568/69");
    });

    it("returns undefined when neither is sent", () => {
        assert.equal(pickSeason(undefined, undefined), undefined);
    });
});