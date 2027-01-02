// B10_SMOKE=1 adds these steps after sign-in, while the settings fixture still holds its
// defaults: the hub's groups, the General switches (one account write checked on the fixture),
// the language list and a live switch, Labs, the feedback form, and the spending limit page with
// its currency write. Device-side; the fixture records what the screens sent under /__settings.
import { readFileSync } from "node:fs";

const catalogs = ["en", "zh-CN", "zh-TW"].map((locale) =>
  JSON.parse(
    readFileSync(
      new URL(`../../entry/src/main/resources/rawfile/i18n/${locale}.json`, import.meta.url),
      "utf8",
    ),
  ),
);

export function createB10SmokeSteps({
  center,
  dumpNodes,
  fixture,
  findNode,
  sh,
  sleep,
  step,
  tapText,
  typeAt,
  waitFor,
}) {
  const label = (id) => catalogs.map((catalog) => catalog[id]);
  const back = () => sh('hdc shell "uitest uiInput keyEvent Back"');
  const openSettings = () => {
    tapText("inbox-settings");
    waitFor("settings", ["Settings", "设置", "設定"]);
  };
  const scrollTo = (variants) => {
    for (let index = 0; index < 8; index += 1) {
      if (findNode(...variants)) return;
      sh("hdc shell uitest uiInput swipe 540 1500 540 700 350");
      sleep(400);
    }
    throw new Error(`Row not found after scrolling: ${variants[0]}`);
  };
  const scrollUp = (variants) => {
    for (let index = 0; index < 8; index += 1) {
      if (findNode(...variants)) return;
      sh("hdc shell uitest uiInput swipe 540 800 540 1500 350");
      sleep(400);
    }
    throw new Error(`Row not found after scrolling up: ${variants[0]}`);
  };
  const wrote = (procedure, match) => {
    const state = JSON.parse(fixture("/__settings")).json;
    if (!state.writes.some((write) => write.procedure === procedure && match(write.input))) {
      throw new Error(`Missing fixture write for ${procedure}: ${JSON.stringify(state.writes)}`);
    }
  };
  return {
    hub() {
      step("settings hub groups and usage", () => {
        openSettings();
        waitFor("account card", ["ada@example.com"]);
        for (const id of [
          "General",
          "Models",
          "Approvals",
          "Spending limit",
          "Computers",
          "Integrations",
          "Skills",
          "Bot templates",
          "Artifacts",
          "Pages shared with you",
          "Pages",
          "Tasks",
          "Lists",
          "Usage",
          "Credits",
          "Changelog",
          "Send feedback",
          "Sign out",
        ]) {
          scrollTo(label(id));
        }
        back();
        waitFor("inbox after hub", ["Alpha", "Beta"]);
      });
    },

    general() {
      step("general switches save to the account", () => {
        openSettings();
        tapText(...label("General"));
        waitFor("general page", label("Appearance"));
        for (const id of [
          "Bot style",
          "Language",
          "Haptics",
          "Notifications",
          "Live working status",
          "Agent messages",
          "Scheduled tasks",
          "Needs attention",
          "Notification sounds",
          "Stream replies",
          "Model picker in chat",
          "Send with Enter",
          "Load web images automatically",
          "Import an agent",
        ]) {
          scrollTo(label(id));
        }
        tapText(...label("Notification sounds"));
        sleep(700);
        wrote("preferences/update", (input) => input.chatPreferences?.notificationSounds === false);
        tapText(...label("Notification sounds"));
        sleep(700);
        wrote("preferences/update", (input) => input.chatPreferences?.notificationSounds === true);
        back();
        waitFor("settings after general", ["Settings", "设置", "設定"]);
        back();
        waitFor("inbox after general", ["Alpha", "Beta"]);
      });
    },

    language() {
      step("language list and a live switch", () => {
        openSettings();
        tapText(...label("General"));
        waitFor("general for language", label("Language"));
        tapText(...label("Language"));
        waitFor("language list", ["English"]);
        scrollTo(["Українська"]);
        scrollUp(["English"]);
        tapText("Deutsch");
        sleep(900);
        wrote("preferences/update", (input) => input.locale === "de");
        scrollUp(["English"]);
        tapText("English");
        sleep(900);
        wrote("preferences/update", (input) => input.locale === "en");
        back();
        back();
        waitFor("settings after language", ["Settings", "设置", "設定"]);
        back();
        waitFor("inbox after language", ["Alpha", "Beta"]);
      });
    },

    labs() {
      step("labs toggles save to the account", () => {
        openSettings();
        scrollTo(label("Labs"));
        tapText(...label("Labs"));
        waitFor("labs page", label("Dashboard"));
        tapText(...label("Dashboard"));
        sleep(700);
        wrote(
          "preferences/update",
          (input) => input.labToggle?.feature === "dashboard" && input.labToggle?.enabled === false,
        );
        tapText(...label("Dashboard"));
        sleep(700);
        wrote(
          "preferences/update",
          (input) => input.labToggle?.feature === "dashboard" && input.labToggle?.enabled === true,
        );
        back();
        waitFor("settings after labs", ["Settings", "设置", "設定"]);
        back();
        waitFor("inbox after labs", ["Alpha", "Beta"]);
      });
    },

    feedback() {
      step("feedback form submits", () => {
        openSettings();
        scrollTo(label("Send feedback"));
        tapText(...label("Send feedback"));
        waitFor("feedback page", label("What happened or what would you like to see?"));
        const fields = dumpNodes().filter((node) => node.input);
        if (fields.length === 0) throw new Error("Expected the feedback message field");
        const field = fields[fields.length - 1];
        typeAt(...center(field.bounds), "The smoke found a bug.");
        tapText(...label("Send"));
        sleep(700);
        waitFor("feedback thanks", label("Thanks for your feedback"));
        tapText(...label("OK"));
        wrote(
          "feedback/submit",
          (input) => input.kind === "bug" && input.description === "The smoke found a bug.",
        );
        waitFor("settings after feedback", ["Settings", "设置", "設定"]);
        back();
        waitFor("inbox after feedback", ["Alpha", "Beta"]);
      });
    },

    spending() {
      step("spending limit reads and changes currency", () => {
        openSettings();
        scrollTo(label("Spending limit"));
        tapText(...label("Spending limit"));
        waitFor("spending page", label("Amount"));
        waitFor(
          "spent line",
          label("{amount} spent this month").map((text) => text.replace("{amount}", "$23.40")),
        );
        waitFor("recent payments", label("Recent payments"));
        tapText(...label("Currency"));
        sleep(500);
        tapText("EUR");
        sleep(700);
        wrote(
          "spendingLimit/set",
          (input) => input.limit?.currency === "eur" && input.limit?.amount === 20000,
        );
        back();
        waitFor("settings after spending", ["Settings", "设置", "設定"]);
        back();
        waitFor("inbox after spending", ["Alpha", "Beta"]);
      });
    },
  };
}
