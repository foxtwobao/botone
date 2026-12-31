// Offline checks for the B13 review fixes: member-session fencing and space-change whitelist.
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, describe, expect, it } from "vitest";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-b13-review-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

function loadEts(relative: string): Promise<Record<string, unknown>> {
  const target = path.join(outDir, `${path.basename(relative, ".ets")}.ts`);
  writeFileSync(target, readFileSync(path.join(appRoot, relative), "utf8"));
  return import(pathToFileURL(target).href);
}

describe("member session", () => {
  it("refuses share and late loads after invalidation", async () => {
    const mod = await loadEts("entry/src/main/ets/features/organizations/member-session.ets");
    let state = mod.openMemberSession(1) as {
      generation: number;
      epoch: number;
      ended: boolean;
    };
    const ticket = mod.memberSessionTicket(state, 1) as number;
    state = mod.endMemberSession(state) as typeof state;
    expect(mod.memberSessionAccepts(state, 1, ticket)).toBe(false);
    expect(mod.memberSessionTicket(state, 1)).toBeNull();
  });
});

describe("space change kinds", () => {
  it("includes integrationInventory", async () => {
    const mod = await loadEts("entry/src/main/ets/realtime/space-change.ets");
    expect(mod.isSpaceChangeKind("integrationInventory")).toBe(true);
  });
});
