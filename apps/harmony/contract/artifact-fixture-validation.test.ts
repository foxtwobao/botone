import { crc32, inflateSync } from "node:zlib";
import { appContract } from "@rakazo/contracts/app-contract";
import { beforeEach, describe, expect, it } from "vitest";
import { handleArtifactRoute, resetArtifacts } from "../scripts/artifact-fixture.mjs";

type FixtureArtifact = {
  id: string;
  botId: string | null;
  runId: string | null;
  version: number;
  contentBase64: string;
  size: number;
};
type ArtifactList = { items: FixtureArtifact[]; nextCursor: string | null };
type ArtifactState = { calls: Array<{ proc: string }> };

function invoke<T = unknown>(
  path: string,
  input: Record<string, unknown> = {},
): { status: number; body: T } {
  const result = { status: 0, body: "" };
  const req = { url: path, headers: { authorization: "Bearer fake-token" } };
  const res = {
    writeHead(status: number): void {
      result.status = status;
    },
    end(body: string): void {
      result.body = body;
    },
    once(): void {},
  };
  expect(
    handleArtifactRoute(req, res, JSON.stringify(path.startsWith("/__") ? input : { json: input })),
  ).toBe(true);
  return { status: result.status, body: (result.body ? JSON.parse(result.body).json : null) as T };
}

describe("Harmony artifact fixture contracts", () => {
  beforeEach(() => resetArtifacts());

  it("paginates without duplicates and enforces bot and source filters", () => {
    const first = invoke<ArtifactList>("/rpc/artifacts/listSpace", { limit: 2 });
    expect(first.status).toBe(200);
    expect(first.body.items).toHaveLength(2);
    expect(first.body.nextCursor).toBe("offset:2");
    const second = invoke<ArtifactList>("/rpc/artifacts/listSpace", {
      limit: 2,
      cursor: first.body.nextCursor,
    });
    expect(second.body.items).toHaveLength(2);
    expect(second.body.items.map((item) => item.id)).not.toEqual(
      first.body.items.map((item) => item.id),
    );
    const beta = invoke<ArtifactList>("/rpc/artifacts/listSpace", { botId: "bot-2" });
    expect(beta.body.items.length).toBeGreaterThan(0);
    expect(beta.body.items.every((item) => item.botId === "bot-2")).toBe(true);
    const botMade = invoke<ArtifactList>("/rpc/artifacts/listSpace", { madeByBots: true });
    expect(botMade.body.items.some((item) => item.id === "artifact-meeting")).toBe(true);
    expect(botMade.body.items.some((item) => item.id === "artifact-upload")).toBe(false);
    for (const input of [
      { cursor: "2" },
      { limit: 0 },
      { limit: 61 },
      { botId: 7 },
      { madeByBots: "yes" },
    ]) {
      expect(invoke<ArtifactList>("/rpc/artifacts/listSpace", input).status).toBe(400);
    }
  });

  it("reads exact versions, returns empty content and removes a whole family", () => {
    const versions = invoke<FixtureArtifact[]>("/rpc/artifacts/listVersions", {
      familyId: "artifact-notes-v1",
    });
    expect(versions.body.map((item) => item.version)).toEqual([2, 1]);
    const old = invoke<FixtureArtifact>("/rpc/artifacts/getById", {
      artifactId: "artifact-notes-v1",
    });
    expect(old.body.version).toBe(1);
    expect(Buffer.from(old.body.contentBase64, "base64").toString()).toContain("Version one");
    const empty = invoke<FixtureArtifact>("/rpc/artifacts/getById", {
      artifactId: "artifact-empty",
    });
    expect(empty.status).toBe(200);
    expect(empty.body.contentBase64).toBe("");
    expect(empty.body.size).toBe(0);

    invoke("/__artifactControl", { failDeleteId: "artifact-notes-v2" });
    expect(invoke("/rpc/artifacts/remove", { artifactId: "artifact-notes-v2" }).status).toBe(503);
    expect(
      invoke<FixtureArtifact[]>("/rpc/artifacts/listVersions", { familyId: "artifact-notes-v2" })
        .body,
    ).toHaveLength(2);
    invoke("/__artifactControl", {});
    expect(invoke("/rpc/artifacts/remove", { artifactId: "artifact-notes-v2" }).body).toEqual({
      ok: true,
    });
    expect(
      invoke<FixtureArtifact[]>("/rpc/artifacts/listVersions", { familyId: "artifact-notes" })
        .status,
    ).toBe(404);
    expect(
      invoke<FixtureArtifact>("/rpc/artifacts/getById", { artifactId: "artifact-notes-v1" }).status,
    ).toBe(404);
  });

  it("returns a decodable image through the target-scoped artifact contract", () => {
    const result = invoke<FixtureArtifact>("/rpc/artifacts/get", {
      botId: "bot-1",
      artifactId: "artifact-image",
    });
    expect(result.status).toBe(200);
    const image = appContract.artifacts.get["~orpc"].outputSchema.parse(result.body);
    const png = Buffer.from(image.contentBase64, "base64");
    expect(png.subarray(0, 8).toString("hex")).toBe("89504e470d0a1a0a");
    let offset = 8;
    const data: Buffer[] = [];
    while (offset + 12 <= png.length) {
      const length = png.readUInt32BE(offset);
      const type = png.toString("ascii", offset + 4, offset + 8);
      const chunk = png.subarray(offset + 4, offset + 8 + length);
      expect(crc32(chunk)).toBe(png.readUInt32BE(offset + 8 + length));
      if (type === "IDAT") data.push(chunk.subarray(4));
      offset += length + 12;
    }
    expect(offset).toBe(png.length);
    expect(inflateSync(Buffer.concat(data)).length).toBeGreaterThan(0);
    expect(invoke("/rpc/artifacts/get", { botId: "bot-1", artifactId: 123 }).status).toBe(400);
  });

  it("validates markup and creates one idempotent marked copy", () => {
    const input = {
      botId: "bot-1",
      artifactId: "artifact-image",
      clientNonce: "fixture-mark:marked",
      marks: [
        {
          kind: "stroke",
          points: [
            [0, 0],
            [0.5, 0.5],
          ],
        },
      ],
    };
    expect(invoke<FixtureArtifact>("/rpc/artifacts/markUp", { ...input, marks: [] }).status).toBe(
      400,
    );
    expect(
      invoke<FixtureArtifact>("/rpc/artifacts/markUp", {
        ...input,
        marks: [{ kind: "pin", at: [2, 0] }],
      }).status,
    ).toBe(400);
    expect(
      invoke<FixtureArtifact>("/rpc/artifacts/markUp", { ...input, botId: "bot-2" }).status,
    ).toBe(404);
    const first = invoke<FixtureArtifact>("/rpc/artifacts/markUp", input);
    const retry = invoke<FixtureArtifact>("/rpc/artifacts/markUp", input);
    expect(first.status).toBe(200);
    expect(retry.body.id).toBe(first.body.id);
    expect(first.body.contentBase64).toBeUndefined();
    const state = invoke<ArtifactState>("/__artifactState");
    expect(state.body.calls.filter((call) => call.proc === "markUp")).toHaveLength(5);
  });

  it("can fail one list read without making later retries fail", () => {
    invoke("/__artifactControl", { failNextList: true });
    expect(invoke<ArtifactList>("/rpc/artifacts/listSpace", {}).status).toBe(503);
    expect(invoke<ArtifactList>("/rpc/artifacts/listSpace", {}).status).toBe(200);
  });
});
