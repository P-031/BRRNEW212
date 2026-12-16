import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { imageExtension } from "./upload";

describe("imageExtension", () => {
    it("maps jpeg to .jpg", () => {
        assert.equal(imageExtension("image/jpeg"), ".jpg");
    });

    it("maps png and webp" , () => {
        assert.equal(imageExtension("image/png"), ".png" );
        assert.equal(imageExtension("image/webp"), ".webp");
    });

    it("rejects anything that is not a photo", () => {
        assert.equal(imageExtension("image/svg+xml"), null);
        assert.equal(imageExtension("application/pdf"), null);
    });
});