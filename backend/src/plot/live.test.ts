import assert from "node:assert/strict";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { describe, it } from "node:test";
import { dropAliveTombstones, liveChildrenSince, livePlot, livePlotSql, restoreOverlapMessage } from "./live";

const srcDir = join(__dirname, "..");

function tsFiles(dir: string): string[] {
  const out: string[] = [];
  for (const name of readdirSync(dir)) {
    const full = join(dir, name);
    if (statSync(full).isDirectory()) {
      if (name === "scripts" || name === "lab") continue;
      out.push(...tsFiles(full));
    } else if (name.endsWith(".ts") && !name.endsWith(".test.ts")) {
      out.push(full);
    }
  }
  return out;
}

/** ข้อความในวงเล็บของ call ที่เริ่มตรง index (นับวงเล็บให้ตรงคู่) */
function callArgs(text: string, start: number): string {
  const open = text.indexOf("(", start);
  let depth = 0;
  for (let i = open; i < text.length; i += 1) {
    if (text[i] === "(") depth += 1;
    if (text[i] === ")") {
      depth -= 1;
      if (depth === 0) return text.slice(open, i + 1);
    }
  }
  return text.slice(open);
}

describe("livePlot", () => {
  it("filters soft-deleted plots for Prisma Client", () => {
    assert.deepEqual(livePlot, { deletedAt: null });
  });

  it("raw SQL fragment is literal so Postgres can pick the partial index", () => {
    assert.equal(livePlotSql.sql, 'p."deletedAt" IS NULL');
    assert.deepEqual(livePlotSql.values, []);
  });

  it("restore overlap message is Thai and explicit", () => {
    assert.match(restoreOverlapMessage, /กู้คืนไม่ได้/);
    assert.match(restoreOverlapMessage, /ซ้อนทับ/);
  });
});

describe("dropAliveTombstones", () => {
  it("keeps everything when nothing is alive", () => {
    const rows = [{ recordId: "a" }, { recordId: "b" }];
    assert.deepEqual(dropAliveTombstones(rows, []), rows);
  });

  it("drops ids that are still alive (owner change / restored)", () => {
    const rows = [{ recordId: "a" }, { recordId: "b" }, { recordId: "c" }];
    assert.deepEqual(dropAliveTombstones(rows, ["b"]), [{ recordId: "a" }, { recordId: "c" }]);
  });
});

describe("liveChildrenSince", () => {
  it("full copy only hides children of deleted plots", () => {
    assert.deepEqual(liveChildrenSince(["f1"], "2569/70", undefined), {
      plot: { farmerId: { in: ["f1"] }, season: "2569/70", deletedAt: null },
    });
  });

  it("delta also resends children of plots restored after since", () => {
    const since = new Date("2026-12-17T00:00:00.000Z");
    assert.deepEqual(liveChildrenSince(["f1"], "2569/70", since), {
      plot: { farmerId: { in: ["f1"] }, season: "2569/70", deletedAt: null },
      OR: [{ updatedAt: { gt: since } }, { plot: { restoredAt: { gt: since } } }],
    });
  });
});

describe("soft delete guard (กันลืมเติม deletedAt)", () => {
  it("every raw SQL read of \"Plot\" in boundary.ts filters deleted plots", () => {
    const text = readFileSync(join(srcDir, "plot", "boundary.ts"), "utf8");
    const segments = text.split("`").filter((part, index) => index % 2 === 1);
    const reads = segments.filter((part) => /FROM "Plot"/.test(part));
    assert.ok(reads.length >= 10, "expected the PostGIS queries to be found");
    for (const query of reads) {
      const byIdAfterAccessCheck = /FROM "Plot" WHERE id (=|IN)/.test(query);
      const filtered = query.includes("livePlotSql") || query.includes("${whereSql}");
      assert.ok(byIdAfterAccessCheck || filtered, `raw SQL without deletedAt filter:\n${query}`);
    }
    const whereSql = text.slice(text.indexOf("const whereSql"), text.indexOf("const counted"));
    assert.match(whereSql, /livePlotSql/);
  });

  it("every Prisma read of plot outside scripts/lab mentions deletedAt or livePlot", () => {
    const pattern = /\b(prisma|tx)\.plot\.(findMany|findFirst|findUnique|findFirstOrThrow|findUniqueOrThrow|count|groupBy|aggregate)\b/g;
    let found = 0;
    for (const file of tsFiles(srcDir)) {
      const text = readFileSync(file, "utf8");
      for (const match of text.matchAll(pattern)) {
        found += 1;
        const args = callArgs(text, match.index ?? 0);
        const ok = /deletedAt|livePlot/.test(args) || /\bwhere(,|: filtered\b)/.test(args);
        assert.ok(ok, `${file}: plot read without deletedAt filter: ${args.slice(0, 200)}`);
      }
    }
    assert.ok(found >= 8);
  });
});
