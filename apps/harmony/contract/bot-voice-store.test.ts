// Exercises the real voiceForBot/setVoiceForBot store wiring (with kit and engine edges stubbed)
// over consecutive reads: an explicit cross-language choice must stay chosen instead of being
// downgraded to a plain auto-assignment string on the first read.
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { afterAll, beforeEach, describe, expect, it } from "vitest";
import type * as voiceStorePort from "../entry/src/main/ets/voice/bot-voices-store.ets";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const outDir = mkdtempSync(path.join(realpathSync(tmpdir()), "harmony-voice-store-"));
afterAll(() => rmSync(outDir, { force: true, recursive: true }));
mkdirSync(path.join(outDir, "voice"), { recursive: true });

for (const name of ["voice-assignment", "bot-voices"]) {
  const source = readFileSync(
    path.join(appRoot, `entry/src/main/ets/voice/${name}.ets`),
    "utf8",
  ).replace(/from '(\.[^']*?)'/g, "from '$1.ts'");
  writeFileSync(path.join(outDir, `voice/${name}.ts`), source);
}

writeFileSync(
  path.join(outDir, "voice/store-dependencies.ts"),
  `export interface StubVoice {
  identifier: string;
  language: string;
  name: string;
}
export const state: {
  systemLanguage: string;
  offered: StubVoice[];
  persisted: Record<string, Object> | null;
  saveCount: number;
} = {
  systemLanguage: 'zh-CN',
  offered: [
    { identifier: 'voice-en', language: 'en-US', name: 'Samantha' },
    { identifier: 'voice-zh', language: 'zh-CN', name: 'Tingting' },
  ],
  persisted: null,
  saveCount: 0,
};
export const i18n = { System: { getSystemLanguage: (): string => state.systemLanguage } };
export const installedVoices = async (): Promise<StubVoice[]> => state.offered;
export const voiceIdentifier = (voice: StubVoice): string => voice.identifier;
export const loadBotVoices = async (): Promise<Record<string, Object> | null> =>
  state.persisted === null ? null : JSON.parse(JSON.stringify(state.persisted));
export const saveBotVoices = async (next: Record<string, Object>): Promise<void> => {
  state.persisted = JSON.parse(JSON.stringify(next));
  state.saveCount += 1;
};
`,
);

const storeSource = readFileSync(
  path.join(appRoot, "entry/src/main/ets/voice/bot-voices-store.ets"),
  "utf8",
);
const transformed = storeSource
  .replace(/^import (?!type\b)[\s\S]*?from ['"][^'"]+['"];\n/gm, "")
  .replace("import type { textToSpeech } from '@kit.CoreSpeechKit';\n", "");
if (transformed.includes("@kit.") || transformed.includes("./device-speech")) {
  throw new Error("bot-voices-store imports were not fully stubbed");
}
writeFileSync(
  path.join(outDir, "voice/bot-voices-store.ts"),
  `import { assignableDeviceVoices, chooseBotVoice } from './bot-voices.ts';
import { i18n, installedVoices, voiceIdentifier, loadBotVoices, saveBotVoices } from './store-dependencies.ts';
${transformed}`,
);

const store = (await import(
  pathToFileURL(path.join(outDir, "voice/bot-voices-store.ts")).href
)) as typeof voiceStorePort;
const deps = (await import(
  pathToFileURL(path.join(outDir, "voice/store-dependencies.ts")).href
)) as {
  state: {
    systemLanguage: string;
    offered: { identifier: string; language: string; name: string }[];
    persisted: Record<string, unknown> | null;
    saveCount: number;
  };
};

beforeEach(() => {
  deps.state.systemLanguage = "zh-CN";
  deps.state.offered = [
    { identifier: "voice-en", language: "en-US", name: "Samantha" },
    { identifier: "voice-zh", language: "zh-CN", name: "Tingting" },
  ];
  deps.state.persisted = null;
  deps.state.saveCount = 0;
});

describe("bot voice store persistence across consecutive reads", () => {
  it("keeps an explicit cross-language choice on repeated reads without rewriting it", async () => {
    await store.setVoiceForBot("bot-1", "voice-en");
    expect(deps.state.saveCount).toBe(1);

    expect(await store.voiceForBot("bot-1")).toBe("voice-en");
    expect(deps.state.persisted).toEqual({ "bot-1": { chosen: "voice-en" } });
    expect(await store.voiceForBot("bot-1")).toBe("voice-en");
    expect(await store.voiceForBot("bot-1")).toBe("voice-en");
    expect(deps.state.saveCount).toBe(1);
    expect(deps.state.persisted).toEqual({ "bot-1": { chosen: "voice-en" } });
  });

  it("assigns an automatic local voice once and does not rewrite it on later reads", async () => {
    expect(await store.voiceForBot("bot-zh")).toBe("voice-zh");
    expect(deps.state.saveCount).toBe(1);
    expect(await store.voiceForBot("bot-zh")).toBe("voice-zh");
    expect(deps.state.saveCount).toBe(1);
  });

  it("keeps a legacy string preference in the phone language without rewriting", async () => {
    deps.state.persisted = { "bot-legacy": "voice-zh" };
    expect(await store.voiceForBot("bot-legacy")).toBe("voice-zh");
    expect(await store.voiceForBot("bot-legacy")).toBe("voice-zh");
    expect(deps.state.saveCount).toBe(0);
  });

  it("falls back and persists a new string assignment when the chosen voice disappears", async () => {
    await store.setVoiceForBot("bot-1", "voice-en");
    deps.state.offered = [{ identifier: "voice-zh", language: "zh-CN", name: "Tingting" }];
    expect(await store.voiceForBot("bot-1")).toBe("voice-zh");
    expect(deps.state.persisted).toEqual({ "bot-1": "voice-zh" });
  });
});
