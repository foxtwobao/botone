// Differential check for the user bubble's colors. bot-bubble-colors.ets gives your own bubbles in
// a bot's chat the bot's color under white text, deepened in OKLCH only as far as 3:1 contrast,
// exactly as core's chatUserBubbleColors does; a photo or white avatar keeps the neutral bubble.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { BOT_COLOR_LIST } from "@rakazo/contracts";
import { chatUserBubbleColors } from "@rakazo/core";
import { afterAll, describe, expect, it } from "vitest";
import type * as bubbleColorsPort from "../entry/src/main/ets/thread/bot-bubble-colors.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(tmpdir(), "harmony-bubble-colors-port-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));

/** One port as erasable TS, with the generated file it reads beside it in the same layout. */
async function loadPort<T>(name: string, ...imports: string[]): Promise<T> {
  for (const each of [name, ...imports]) {
    const file = path.join(outDir, `${each}.ts`);
    mkdirSync(path.dirname(file), { recursive: true });
    writeFileSync(
      file,
      readFileSync(path.join(appRoot, `entry/src/main/ets/${each}.ets`), "utf8")
        .replace(/from '(\.[^']*?)'/g, "from '$1.ts'")
        .replace(/Record<string, Object>/g, "Record<string, object>"),
    );
  }
  return (await import(pathToFileURL(path.join(outDir, `${name}.ts`)).href)) as T;
}

const port = await loadPort<typeof bubbleColorsPort>(
  "thread/bot-bubble-colors",
  "uikit/tokens.generated",
);
const generated = (await import(
  pathToFileURL(path.join(outDir, "uikit/tokens.generated.ts")).href
)) as {
  BOT_COLOR_LIST: unknown;
};

const VALUES = [
  ...BOT_COLOR_LIST.flatMap((color) => [
    color.id,
    color.name,
    color.name.toLowerCase(),
    color.hex,
    color.hex.toLowerCase(),
    color.previousHex ?? "",
  ]),
  "#abc",
  "#AABBCC",
  "#ff781c",
  "#FFFFFF",
  "#ffffff",
  "#000000",
  "#12345",
  "#GGGGGG",
  "#FF781C::shape_3",
  "::shape_3",
  "#FF781C::shape_x",
  "#00C972::wear_mail.wizard.pilot",
  "#00C972::wear_mail.wizard",
  "#00C972::wear_mail.wizard.pilot.extra",
  "#00C972::wear_tea.wizard.pilot",
  "data:image/png;base64,AAAA",
  "/api/v1/bot-avatars/space-1/bot_2/0123456789abcdef0123456789abcdef",
  "/api/v1/bot-avatars/space-1/bot_2/short",
  "",
  "not a color",
  "violet ",
  "VIOLET",
  "Forge Orange",
];
const IDENTITIES = [
  "bot_1",
  "bot_2",
  "bot-3",
  "b",
  "",
  "飞书办公助手",
  "0",
  "a".repeat(200),
  ...Array.from({ length: 300 }, (_unused, index) => `bot_${index}`),
];

describe("harmony user bubble colors", () => {
  it("carries the contracts palette", () => {
    expect(generated.BOT_COLOR_LIST).toEqual(BOT_COLOR_LIST);
  });

  it("matches core's chatUserBubbleColors for every palette value and identity", () => {
    for (const identity of IDENTITIES) {
      for (const value of VALUES) {
        expect(
          port.chatUserBubbleColors(value, identity),
          `${JSON.stringify(value)} / ${identity}`,
        ).toEqual(chatUserBubbleColors(value, identity) ?? null);
      }
    }
  });

  it("keeps white text readable on every color it returns", () => {
    for (const value of VALUES) {
      const colors = port.chatUserBubbleColors(value, "bot_1");
      if (colors !== null) {
        expect(colors.foreground).toBe("#FFFFFF");
        expect(port.contrastRatio(colors.background, "#FFFFFF")).toBeGreaterThanOrEqual(3);
      }
    }
  });
});
