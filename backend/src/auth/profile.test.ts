import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { emptyToNull, passwordBody, profileBody } from "./profile";

describe("emptyToNull", () => {
    it("keeps undefined so Prisma leaves the field alone", () => {
        assert.equal(emptyToNull(undefined), undefined);
    });

    it("turns an empty string into null to clear the field", () => {
        assert.equal(emptyToNull(""), null);
    });

    it("keeps a real value", () => {
        assert.equal(emptyToNull("0812345678"), "0812345678");
    });
});

describe("profileBody", () => {
    it("accepts a phone and an email", () => {
        assert.deepEqual(profileBody.parse({ phone: "081-234-5678", email: "test@example.com"}),{
            phone: "081-234-5678", 
            email: "test@example.com",
        });
    });
    it("accepts empty strings so the app can clear the field", () => {
        assert.deepEqual(profileBody.parse({ phone: "", email: ""}), {phone: "", email: ""});
    });

    it("accepts an empty body", () => {
        assert.deepEqual(profileBody.parse({}), {});
    });

    it("rejects letters in the phone", () => {
        assert.throws(() => profileBody.parse({ phone: "call me" }));
    });
       
    it("rejects a broken email", () => {
        assert.throws(() => profileBody.parse({ email: "now-an-email" }));
    });
});

describe("passwordBody", () => {
    it("accepts a new password of 8+ characters", () => {
        assert.doesNotThrow(() => passwordBody.parse({ currentPassword: "old-pass", newPassword: "new-pass-1" }));
    });
    it("rejects a short new password", () => {
        assert.throws(() => passwordBody.parse({ currentPassword: "old-pass", newPassword: "short" }));
    });
    it("rejects reusing the current password", () => {
        assert.throws(() => passwordBody.parse({ currentPassword: "same-pass", newPassword: "same-pass" }));
    });
});