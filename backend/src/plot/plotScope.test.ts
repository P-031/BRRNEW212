import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { hideContact, plotScope } from "./plotScope";

describe("plotScope", () => {
  it("defaults to mine when the query is missing", () => {
    assert.equal(plotScope(undefined), "mine");
  });

  it("accepts mine and all", () => {
    assert.equal(plotScope("mine"), "mine");
    assert.equal(plotScope("all"), "all");
  });

  it("rejects anything else", () => {
    assert.throws(() => plotScope("everyone"));
  });
});

describe("hideContact", () => {
  it("drops phone and email but keeps the owner name and other fields", () => {
    const plot = {
      id: "p1",
      name: "แปลง ก",
      farmer: { id: "u1", username: "f001", displayName: "สมชาย", phone: "0812345678", email: "a@b.co" },
    };
    const out = hideContact(plot);
    assert.deepEqual(out.farmer, { id: "u1", username: "f001", displayName: "สมชาย" });
    assert.equal(out.name, "แปลง ก");
    assert.equal(out.id, "p1");
    assert.equal("phone" in out.farmer, false);
    assert.equal("email" in out.farmer, false);
  });
});
