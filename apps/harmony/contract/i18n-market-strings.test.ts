// Market UI copy uses the same runtime catalog as the rest of Harmony. These cases check both
// halves: call sites pass literal msgids to t(), and codegen's catalog reader keeps the three
// shipped translations instead of falling back to fixed English constants.
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
import { readCatalog } from "../scripts/po.ts";

const appRoot = path.join(path.dirname(fileURLToPath(import.meta.url)), "..");
const localesDir = path.join(appRoot, "../../packages/i18n/locales");
const marketMessages: Record<string, Record<string, string>> = {
  "Bot market": { "zh-CN": "Bot 市场", "zh-TW": "Bot 市場" },
  "Add bot": { "zh-CN": "添加机器人", "zh-TW": "新增機器人" },
  Engineering: { "zh-CN": "工程", "zh-TW": "工程" },
  Sales: { "zh-CN": "销售", "zh-TW": "銷售" },
  Operations: { "zh-CN": "运营", "zh-TW": "營運" },
  "No bots on the market yet.": { "zh-CN": "市场上还没有 Bot。", "zh-TW": "市場上還沒有機器人。" },
  "Could not load the market": { "zh-CN": "无法加载 Bot 市场", "zh-TW": "無法載入機器人市場" },
  "Could not load the bot": { "zh-CN": "无法加载 Bot", "zh-TW": "無法載入機器人" },
  "Could not add the bot": { "zh-CN": "无法添加 Bot", "zh-TW": "無法新增機器人" },
  "A newer version of this bot is available.": {
    "zh-CN": "此 Bot 有新版本可用。",
    "zh-TW": "此機器人有新版本可用。",
  },
  "What you get": { "zh-CN": "你将获得", "zh-TW": "你將獲得" },
  "Demo data, not your real content.": {
    "zh-CN": "演示数据，不是你的真实内容。",
    "zh-TW": "示範資料，不是你的真實內容。",
  },
  "This bot was just updated. Check it again.": {
    "zh-CN": "此 Bot 刚刚更新，请重新查看。",
    "zh-TW": "此機器人剛剛更新，請重新查看。",
  },
};

const pageSource = [
  "entry/src/main/ets/features/market/MarketPage.ets",
  "entry/src/main/ets/features/market/MarketBotPage.ets",
  "entry/src/main/ets/stores/market-store.ets",
]
  .map((name) => readFileSync(path.join(appRoot, name), "utf8"))
  .join("\n");

describe("Harmony market runtime translations", () => {
  it("uses literal catalog msgids at every market call site", () => {
    for (const msgid of Object.keys(marketMessages)) {
      expect(pageSource, msgid).toContain(`t('${msgid}')`);
    }
    const fixedStrings = readFileSync(
      path.join(appRoot, "entry/src/main/ets/i18n/harmony-strings.ets"),
      "utf8",
    );
    expect(fixedStrings).not.toMatch(/\b(?:MARKET_[A-Z_]+|ADD_BOT)\b/);
  });

  it.each(["en", "zh-CN", "zh-TW"])("ships every market msgid in %s", (locale) => {
    const catalog = readCatalog(localesDir, locale);
    for (const [msgid, translations] of Object.entries(marketMessages)) {
      expect(catalog[msgid], msgid).toBe(locale === "en" ? msgid : translations[locale]);
    }
  });
});
