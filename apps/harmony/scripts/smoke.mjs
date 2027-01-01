// Emulator smoke: one loud-failure pass over launch, sign-in, chat, settings and sign-out.
// Run twice to prove repeatability: node apps/harmony/scripts/smoke.mjs && node apps/harmony/scripts/smoke.mjs
// Requires the fixture on 8787, a connected emulator, devecocli and the installed app.
// Assertions accept the zh-CN and en strings of each msgid.
import { execFileSync } from "node:child_process";
import { mkdirSync } from "node:fs";
import process from "node:process";
import { createB06bSmokeSteps } from "./bots/smoke-b06b.mjs";
import { createB08aSmokeSteps } from "./computers/smoke-b08a.mjs";
import { createB08bSmokeSteps } from "./computers/smoke-b08b.mjs";
import { createB07SmokeSteps } from "./models/smoke-b07.mjs";
import { createB15SmokeSteps } from "./tasks/smoke-b15.mjs";

const PORT = process.env.SMOKE_PORT ?? "8787";
const EMAIL = "ada@example.com";
const PASSWORD = "good";
const MESSAGE = "smoke hello";
const REPLY = "smoke reply";
const MARKET_BOT = "Topic Watch";
const SHOT_DIR = process.env.B05_SHOT_DIR;
const SHOT_PREFIX = process.env.SMOKE_SHOT_PREFIX ?? "b05";

const run = (file, args, opts = {}) =>
  execFileSync(file, args, {
    encoding: "utf8",
    timeout: 30_000,
    stdio: ["ignore", "pipe", "pipe"],
    ...opts,
  });
const sh = (cmd) => run("/bin/sh", ["-c", cmd]);
const shot = (name) => {
  if (!SHOT_DIR) return;
  sleep(500);
  mkdirSync(SHOT_DIR, { recursive: true });
  const remote = `/data/local/tmp/${SHOT_PREFIX}-${name}.jpeg`;
  sh(`hdc shell snapshot_display -f ${remote}`);
  run("hdc", ["file", "recv", remote, `${SHOT_DIR}/${SHOT_PREFIX}-${name}.jpeg`]);
};
const routineUpdate = (input) =>
  run("curl", [
    "-fsS",
    "-X",
    "POST",
    `http://127.0.0.1:${PORT}/rpc/routines/update`,
    "-H",
    "content-type: application/json",
    "-H",
    "authorization: Bearer fake-token",
    "--data",
    JSON.stringify({ json: input }),
  ]);

let failed = "";
const step = (name, fn) => {
  try {
    fn();
    console.log(`ok   ${name}`);
  } catch (err) {
    failed = name;
    throw err;
  }
};
const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

function dumpNodes() {
  let raw = "";
  try {
    raw = sh("devecocli ui layout --format json 2>/dev/null");
  } catch {
    return [];
  }
  const start = raw.indexOf("[");
  const end = raw.lastIndexOf("]");
  if (start < 0 || end <= start) return [];
  let parsed;
  try {
    // devecocli may print a "New cli version" notice after the JSON; cut at the last bracket.
    parsed = JSON.parse(raw.slice(start, end + 1));
  } catch {
    return [];
  }
  const out = [];
  const walk = (node) => {
    if (Array.isArray(node)) {
      for (const child of node) walk(child);
      return;
    }
    const text = typeof node.text === "string" ? node.text : "";
    const input = node.type === "TextInput" || node.type === "TextArea";
    const toggle = node.type === "Toggle";
    if (text || node.id || input || toggle) {
      out.push({ text, id: node.id, bounds: node.bounds ?? [], input, toggle, type: node.type });
    }
    for (const child of node.children ?? []) walk(child);
  };
  walk(parsed);
  return out;
}

/** A node matching any given id or text fragment. */
function findNode(...variants) {
  return (
    dumpNodes().find((entry) => variants.some((v) => entry.id === v || entry.text.includes(v))) ??
    null
  );
}

function waitFor(label, variants, timeoutMs = 12_000) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const hit = findNode(...variants);
    if (hit) return hit;
    if (Date.now() > deadline) {
      const seen = dumpNodes()
        .map((e) => e.text)
        .join(" | ");
      throw new Error(`waitFor(${label}) timed out; screen: ${seen.slice(0, 400)}`);
    }
    sleep(400);
  }
}

const center = (bounds) => {
  const [x1, y1, x2, y2] = bounds;
  return [Math.round((x1 + x2) / 2), Math.round((y1 + y2) / 2)];
};

function tap(x, y) {
  sh(`hdc shell "uitest uiInput click ${x} ${y}"`);
  sleep(600);
}

function tapText(...variants) {
  const hit = waitFor(variants[0], variants);
  const [x, y] = center(hit.bounds);
  tap(x, y);
  return hit;
}

function tapExact(...variants) {
  waitFor(variants[0], variants);
  const matches = dumpNodes().filter((entry) => variants.includes(entry.text));
  if (!matches.length) throw new Error(`exact text missing: ${variants.join("/")}`);
  const target = matches[0];
  tap(...center(target.bounds));
  return target;
}

function longPressText(...variants) {
  const hit = waitFor(variants[0], variants);
  const [x, y] = center(hit.bounds);
  sh(`hdc shell "uitest uiInput longClick ${x} ${y}"`);
  sleep(700);
}

function typeAt(x, y, text) {
  tap(x, y);
  // devecocli ui text cuts at the first space; uitest keeps the whole string.
  sh(`hdc shell "uitest uiInput text '${text}'"`);
  sleep(300);
}

function fixture(path, body) {
  const payload = body === undefined ? "" : ` -d '${JSON.stringify(body)}'`;
  return sh(`curl -s -X POST http://127.0.0.1:${PORT}${path}${payload}`);
}

function integrationState() {
  return JSON.parse(
    run("curl", ["-s", "-X", "POST", `http://127.0.0.1:${PORT}/__integrationState`]),
  );
}

function waitForIntegration(label, predicate) {
  const deadline = Date.now() + 10_000;
  for (;;) {
    const state = integrationState();
    if (predicate(state)) return state;
    if (Date.now() > deadline) throw new Error(`waitForIntegration(${label}) timed out`);
    sleep(200);
  }
}

function routineState() {
  return JSON.parse(run("curl", ["-s", "-X", "POST", `http://127.0.0.1:${PORT}/__routineState`]));
}

function marketState() {
  return JSON.parse(run("curl", ["-s", "-X", "POST", `http://127.0.0.1:${PORT}/__marketState`]));
}

function waitForRoutine(label, predicate) {
  const deadline = Date.now() + 10_000;
  for (;;) {
    const state = routineState();
    if (predicate(state)) return state;
    if (Date.now() > deadline) throw new Error(`waitForRoutine(${label}) timed out`);
    sleep(200);
  }
}

function tapRoutineSwitch(name) {
  const nodes = dumpNodes();
  const label = nodes.find((entry) => entry.text.includes(name));
  if (!label) throw new Error(`routine row ${name} missing`);
  const labelY = (label.bounds[1] + label.bounds[3]) / 2;
  const toggle = nodes.find(
    (entry) => entry.toggle && Math.abs((entry.bounds[1] + entry.bounds[3]) / 2 - labelY) < 90,
  );
  if (!toggle) throw new Error(`Active switch for ${name} missing`);
  tap(...center(toggle.bounds));
}

function launch() {
  sh("hdc shell 'aa force-stop com.botone.app' ; sleep 1");
  sh("hdc shell 'aa start -a EntryAbility -b com.botone.app' >/dev/null");
  sleep(5000);
}

function scrollToSignOut() {
  for (let index = 0; index < 6; index += 1) {
    if (findNode("退出登录", "Sign out")) return;
    sh("hdc shell uitest uiInput swipe 540 1500 540 700 350");
    sleep(500);
  }
  throw new Error("sign-out action missing after scrolling settings");
}

const smokeTools = {
  center,
  dumpNodes,
  findNode,
  fixture,
  longPressText,
  sh,
  shot,
  sleep,
  step,
  tap,
  tapExact,
  tapText,
  typeAt,
  waitFor,
  waitForIntegration,
};
const b06b = createB06bSmokeSteps(smokeTools);
const b08a = createB08aSmokeSteps(smokeTools);
const b08b = createB08bSmokeSteps(smokeTools);
try {
  step("fixture reset", () => fixture("/__reset"));
  step("launch", launch);

  // A leftover session would land on the inbox; sign out first so every pass starts clean.
  step("clean session if present", () => {
    if (findNode("Alpha", "Beta")) {
      // The account avatar sits right of the Archived link in the inbox header.
      const archived = findNode("已归档", "Archived");
      if (archived) {
        tap(archived.bounds[2] + 80, 205); // the avatar's row
      }
      scrollToSignOut();
      tapText("退出登录", "Sign out");
      waitFor("sign-in", ["登录 BotONE", "Sign in to BotONE", "注册 BotONE", "Sign up for BotONE"]);
    }
  });
  step("server page", () => {
    tapText("更换服务器", "Change server");
    waitFor("server page", ["使用默认服务器", "Use default server"]);
    const field = dumpNodes().find((entry) => entry.input);
    if (!field) throw new Error("server URL field missing");
    typeAt(...center(field.bounds), `http://10.0.2.2:${PORT}`);
    sh('hdc shell "uitest uiInput keyEvent 2054"');
    sleep(500);
    tapText("保存", "Save");
    waitFor("fixture sign-in", [
      "登录 BotONE",
      "Sign in to BotONE",
      "注册 BotONE",
      "Sign up for BotONE",
    ]);
  });
  step("sign in", () => {
    // The app opens on the sign-up tab (three fields, one named Name). The fixture's
    // ada@example.com has an account, so switch to the sign-in tab when it is showing.
    const nameTab = dumpNodes().find((e) => e.text === "名称" || e.text === "Name");
    if (nameTab) {
      // The tab link: 已有账户？ and 登录 are separate text nodes side by side; the link is
      // the 登录/Sign in node right of the sentence.
      const link = dumpNodes().find(
        (e) =>
          (e.text === "登录" || e.text === "Sign in") &&
          e.bounds[1] >= nameTab.bounds[1] &&
          e.bounds[0] > nameTab.bounds[0],
      );
      if (link) {
        const [x, y] = center(link.bounds);
        tap(x, y);
        sleep(800);
      }
    }
    // The login form's inputs, top to bottom: email, then password. Drive each field by its own
    // node so the layout can shift.
    const fields = dumpNodes()
      .filter((e) => e.input)
      .sort((a, b) => a.bounds[1] - b.bounds[1]);
    if (fields.length < 2) throw new Error(`expected two fields, saw ${fields.length}`);
    typeAt(...center(fields[0].bounds), EMAIL);
    typeAt(...center(fields[1].bounds), PASSWORD);
    sh('hdc shell "uitest uiInput keyEvent 2054"');
    waitFor("inbox", ["Alpha", "Beta"]);
  });
  if (process.env.B15_SMOKE === "1") {
    for (const runStep of Object.values(createB15SmokeSteps(smokeTools))) runStep();
  }
  b08b.globalUpdates();
  if (SHOT_DIR) b08a.lightBaseline();
  step("open chat", () => {
    tapText("Alpha");
    waitFor("composer", ["thread-send"]);
  });
  step("bot profile, routines, settings and model links", () => {
    tapText("Alpha");
    waitFor("bot profile", ["Edit", "编辑", "編輯"]);
    shot("bot-profile-light");
    tapText("Routines", "例行任务", "例行任務");
    waitFor("bot routines", ["Daily brief"]);
    shot("bot-routines-light");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("profile after routines", ["Edit", "编辑", "編輯"]);
    fixture("/__modelScript", {
      credentials: [
        {
          id: "cred-smoke",
          provider: "fake-provider",
          label: "Fake Maker",
          modelId: "fake-model",
          enabledModelIds: ["fake-model", "fake-slow"],
        },
      ],
    });
    tapText("Edit", "编辑", "編輯");
    waitFor("bot settings", ["Chat settings", "聊天设置", "聊天設定"]);
    shot("bot-settings-light");
    for (let index = 0; index < 5; index += 1) {
      const advanced = findNode("Advanced", "高级", "高級", "進階");
      if (advanced && advanced.bounds[1] >= 0 && advanced.bounds[3] < 1700) break;
      sh("hdc shell uitest uiInput swipe 540 1450 540 700 350");
      sleep(400);
    }
    tapText("Advanced", "高级", "高級", "進階");
    for (let index = 0; index < 7; index += 1) {
      const rows = dumpNodes()
        .filter((entry) => entry.text === "Model" || entry.text === "模型")
        .sort((a, b) => a.bounds[1] - b.bounds[1]);
      if (rows.length >= 2 && rows.at(-1).bounds[3] < 1700) {
        shot("bot-settings-advanced-light");
        tap(...center(rows.at(-1).bounds));
        break;
      }
      sh("hdc shell uitest uiInput swipe 540 1500 540 650 350");
      sleep(400);
      if (index === 6) throw new Error("bot model row missing from advanced settings");
    }
    waitFor("bot model picker", ["Fake Fast Model"]);
    shot("bot-model-light");
    tapText("Fake Slow Model");
    waitFor("settings model draft", ["Save", "保存", "儲存"]);
    if (!findNode("Fake Slow Model")) throw new Error("selected model draft is not shown");
    shot("bot-settings-model-draft-light");
    tapText("Save", "保存", "儲存");
    waitFor("profile after settings", ["Edit", "编辑", "編輯"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("chat after settings", ["thread-send"]);
  });
  b08b.executionSettings();
  b08b.ownComputer();
  b08b.maintenanceAndHome();
  b08a.profileAndDesktop();
  step("bot actions menu duplicates into a real chat", () => {
    tapText("Alpha");
    waitFor("profile for actions", ["Edit", "编辑", "編輯"]);
    tapText("⋯");
    waitFor("bot actions menu", ["Duplicate", "复制", "複製"]);
    shot("bot-actions-menu-light");
    const duplicate = dumpNodes()
      .filter((entry) => ["Duplicate", "复制", "複製"].includes(entry.text))
      .sort((a, b) => a.bounds[1] - b.bounds[1])[0];
    if (!duplicate) throw new Error("Duplicate menu item missing");
    tap(...center(duplicate.bounds));
    waitFor("duplicated bot chat", ["Alpha copy"], 15_000);
    waitFor("duplicated bot composer", ["thread-send"]);
    shot("bot-duplicate-chat-light");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("inbox after duplicate", ["Alpha copy", "Beta"]);
  });

  b06b.share();

  step("new bot creation replaces the form with its chat", () => {
    tapText("+", "添加");
    tapText("New bot", "新建 Bot", "新增機器人");
    waitFor("new bot form", ["新建 Bot", "New bot", "新增機器人"]);
    const name = dumpNodes().find((entry) => entry.input);
    if (!name) throw new Error("new bot name field missing");
    shot("new-bot-light");
    typeAt(...center(name.bounds), "Smoke Bot");
    sh('hdc shell "uitest uiInput keyEvent 2054"');
    waitFor("created bot chat", ["Smoke Bot"], 15_000);
    waitFor("created bot composer", ["thread-send"]);
    shot("new-bot-chat-light");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("inbox after create", ["Smoke Bot", "Alpha"]);
    tapText("Alpha");
    waitFor("composer after bot management", ["thread-send"]);
  });
  step("group composite creation, member profile and live rename", () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("inbox before new group", ["Alpha", "Beta"]);
    tapText("+", "添加");
    tapText("New group", "新建群聊", "新增群組聊天", "新建群组", "新增群組");
    tapText("Alpha");
    tapText("Beta");
    tapText("Next", "下一步");
    waitFor("new group name", ["Group name", "群组名称", "群組名稱"]);
    shot("new-group-composite-light");
    const groupName = dumpNodes().find((entry) => entry.input);
    if (!groupName) throw new Error("new group name field missing");
    typeAt(...center(groupName.bounds), "Smoke Team");
    sh('hdc shell "uitest uiInput keyEvent 2054"');
    waitFor("created group chat", ["Smoke Team"], 15_000);
    waitFor("created group composer", ["thread-send"]);
    shot("new-group-chat-light");
    tapText("Smoke Team");
    waitFor("group settings", ["Group settings", "群组设置", "群組設定"]);
    shot("group-settings-light");
    tapText("Alpha");
    waitFor("group member profile", ["Edit", "编辑", "編輯"]);
    shot("group-member-profile-light");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("group settings after member", ["Group settings", "群组设置", "群組設定"]);
    const rename = dumpNodes().find((entry) => entry.input);
    if (!rename) throw new Error("group rename field missing");
    tap(rename.bounds[2] - 24, Math.round((rename.bounds[1] + rename.bounds[3]) / 2));
    sh("hdc shell \"uitest uiInput text ' renamed'\"");
    sh('hdc shell "uitest uiInput keyEvent 2054"');
    waitFor("renamed open group chat", ["Smoke Team renamed"], 15_000);
    waitFor("renamed group composer", ["thread-send"]);
    shot("group-renamed-chat-light");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("inbox after group rename", ["Smoke Team renamed", "Alpha"]);
    tapText("Alpha");
    waitFor("composer after group management", ["thread-send"]);
  });

  step("market via the + menu", () => {
    // Back to the inbox first: the + button lives there.
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(1200);
    tapText("+", "添加");
    tapText("Get a bot");
    waitFor("market list", [MARKET_BOT, "Added", "已添加", "暂无机器人"]);
    shot("market-list-light");
    tapText(MARKET_BOT);
    waitFor("listing", ["Add bot", "添加机器人", "Open", "打开"]);
    shot("market-detail-light");
    let installSent = false;
    for (let attempt = 0; attempt < 12 && !installSent; attempt += 1) {
      const add = findNode("Add bot", "添加机器人");
      if (add) tap(...center(add.bounds));
      sleep(500);
      installSent = marketState().installs.some((row) => row.slug === "topic-watch");
      if (!installSent) sleep(500);
    }
    if (!installSent) throw new Error("market install was not submitted");
    // The install lands the chat: the composer proves the bot thread opened.
    waitFor("chat after install", ["thread-send"], 15_000);
    // The install's navigation clears the stack, so the rest of the pass runs in the Alpha
    // thread again: back to the inbox, then reopen it.
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(1200);
    tapText("Alpha");
    waitFor("composer", ["thread-send"]);
  });

  step("routine schedules and installed management", () => {
    // Return to the market after the normal install-to-chat handoff. The installed listing now
    // exposes a real Routines destination instead of the old paused-only dead end.
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(1200);
    tapText("+", "添加");
    tapText("Get a bot");
    tapText(MARKET_BOT);
    for (
      let index = 0;
      index < 5 && !findNode("paused until you turn it on", "开启前保持暂停", "開啟前保持暫停");
      index += 1
    ) {
      sh("hdc shell uitest uiInput swipe 540 1450 540 900 350");
      sleep(400);
    }
    waitFor("routine schedule summary", [
      "paused until you turn it on",
      "开启前保持暂停",
      "開啟前保持暫停",
      "Every Monday",
      "每周一",
      "每週一",
    ]);
    shot("market-schedule");
    for (let index = 0; index < 4 && !findNode("Routines", "例行任务", "例行任務"); index += 1) {
      sh("hdc shell uitest uiInput swipe 540 800 540 1400 350");
      sleep(400);
    }
    tapText("Routines", "例行任务", "例行任務");
    waitFor("installed routine list", ["Weekly digest"]);
    tapRoutineSwitch("Weekly digest");
    waitForRoutine("market routine enabled", (state) =>
      state.routines.some((row) => row.botId === "market-topic-watch" && row.active === true),
    );
    const activeDeadline = Date.now() + 10_000;
    for (;;) {
      const summary = findNode("Every Monday", "每周一", "每週一");
      if (
        summary &&
        !["Paused", "已暂停", "已暫停"].some((label) => summary.text.includes(label))
      ) {
        break;
      }
      if (Date.now() > activeDeadline) throw new Error("Active switch left a stale Paused summary");
      sleep(200);
    }
    shot("routines-list");
    tapText("Weekly digest");
    waitFor("routine detail", [
      "Run history",
      "运行记录",
      "執行紀錄",
      "Next run",
      "下次运行",
      "下次執行",
    ]);
    shot("routine-detail");
  });

  step("routine editor menu", () => {
    tapText("Edit routine", "编辑例行任务", "編輯例行任務");
    waitFor("schedule editor", ["How often", "频率", "頻率"]);
    tapText("How often", "频率", "頻率");
    tapText("Advanced", "高级", "高級", "進階");
    waitFor("advanced cron field", ["Cron expression", "Cron 表达式", "Cron 表示式"]);
    shot("routine-advanced-cron");
    if (SHOT_DIR) {
      sh("hdc shell uitest uiInput swipe 540 1500 540 500 350");
      sleep(600);
      waitFor("routine computer switch", ["Use my computer", "使用我的电脑", "使用我的電腦"]);
      shot("routine-v041");
    }
    // Unsaved edit mode backs into the read view, not out of the routine.
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(900);
    waitFor("routine read view restored", ["Run history", "运行记录", "執行紀錄"]);
    if (SHOT_DIR) {
      routineUpdate({
        routineId: "market-routine-market-topic-watch-1",
        crons: [],
        subscriptions: [{ kind: "email", senders: "owner" }, { kind: "webhook" }, { kind: "git" }],
        watch: { type: "github", owner: "example", repo: "project" },
      });
      sh('hdc shell "uitest uiInput keyEvent Back"');
      sleep(700);
      waitFor("routine list for trigger capture", ["Weekly digest"]);
      tapText("Weekly digest");
      waitFor("web-only trigger", ["Git event", "Git 事件"]);
      tapText("Edit routine", "编辑例行任务", "編輯例行任務");
      waitFor("trigger editor", ["Webhook", "Email"]);
      sh("hdc shell uitest uiInput swipe 540 1300 540 650 350");
      sleep(500);
      shot("routine-triggers");
      sh('hdc shell "uitest uiInput keyEvent Back"');
      sleep(700);
      waitFor("routine read view after trigger capture", ["Run history", "运行记录", "執行紀錄"]);
    }
  });

  step("routine email claim and Run now", () => {
    routineUpdate({ routineId: "market-routine-market-topic-watch-1", subscriptions: [] });
    fixture("/__routineControl", { emailBotId: "market-topic-watch", emailAddress: null });
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
    waitFor("routine list before email claim", ["Weekly digest"]);
    tapText("Weekly digest");
    waitFor("routine detail before email claim", ["Run history", "运行记录", "執行紀錄"]);
    tapText("Edit routine", "编辑例行任务", "編輯例行任務");
    waitFor("routine editor for email claim", ["Edit routine", "编辑例行任务", "編輯例行任務"]);
    sh("hdc shell uitest uiInput swipe 540 1300 540 650 350");
    sleep(500);
    tapText("Add trigger", "添加触发器", "新增觸發器");
    tapText("Email", "邮件", "電子郵件", "邮箱", "電子信箱");
    sh("hdc shell uitest uiInput swipe 540 1400 540 600 350");
    sleep(500);
    waitFor("email claim form", [
      "Claim topic-watch@example.com",
      "认领 topic-watch@example.com",
      "認領 topic-watch@example.com",
    ]);
    shot("routine-email-claim");
    tapText(
      "Claim topic-watch@example.com",
      "认领 topic-watch@example.com",
      "認領 topic-watch@example.com",
    );
    waitFor("claimed email address", ["topic-watch@example.com"]);
    shot("routine-email-claimed");
    tapText("Save", "保存", "儲存");
    waitFor("routine read view after email claim", ["Run history", "运行记录", "執行紀錄"]);
    waitForRoutine("claimed email trigger saved", (state) => {
      // The claimed trigger is saved as a subscription row, never as a top-level emailSenders.
      const saved = state.routines.find((row) => row.id === "market-routine-market-topic-watch-1");
      return (
        state.emails["market-topic-watch"]?.address === "topic-watch@example.com" &&
        saved?.subscriptions.some((row) => row.kind === "email" && row.senders === "owner")
      );
    });
    tapText("Run now", "立即运行", "立即執行");
    waitForRoutine("successful manual run", (state) =>
      (state.runs["market-routine-market-topic-watch-1"] ?? []).some(
        (row) => row.id === "run-test-1",
      ),
    );
    fixture("/__routineControl", { nextTestStatus: "failed" });
    tapText("Run now", "立即运行", "立即執行");
    waitForRoutine("failed manual run", (state) =>
      (state.runs["market-routine-market-topic-watch-1"] ?? []).some(
        (row) => row.id === "run-test-2" && row.status === "failed",
      ),
    );
  });

  step("routine history and failure details", () => {
    tapText("Run history", "运行记录", "執行紀錄");
    waitFor("manual history", ["Failed", "失败", "失敗"]);
    shot("routine-history");
    tapText("Failed", "失败", "失敗");
    waitFor("failure details sheet", ["Fixture routine failure"]);
    shot("routine-failure-sheet");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(600);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
    waitFor("routine detail after history", ["Run history", "运行记录", "執行紀錄"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
    waitFor("routine list after detail", ["Weekly digest"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(700);
    waitFor("market after routines", ["Add bot", "添加机器人", "Open", "打开", "打開"]);
    for (let index = 0; index < 6 && !findNode("Configuration", "配置", "設定"); index += 1) {
      sh("hdc shell uitest uiInput swipe 540 1500 540 600 350");
      sleep(400);
    }
    tapExact("Watch");
    waitFor("market skill body", ["skill text"]);
    shot("market-configuration-light");
    for (let index = 0; index < 6 && !findNode("template-connected-check"); index += 1) {
      sh("hdc shell uitest uiInput swipe 540 1500 540 650 350");
      sleep(400);
    }
    waitFor("market connected app", ["template-connected-check"]);
    shot("market-works-with-light");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(900);
    waitFor("market list after detail", ["Engineering", MARKET_BOT]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(900);
    waitFor("inbox after market", ["Alpha", "Beta"]);
    tapText("Alpha");
    waitFor("composer", ["thread-send"]);
  });

  b06b.archive();

  step("send through the consent gate", () => {
    // The composer input, found by node so the layout can shift; thread-send anchors the row.
    waitFor("composer", ["thread-send"]);
    const composer = dumpNodes()
      .filter((e) => e.input)
      .sort((a, b) => b.bounds[1] - a.bounds[1])[0];
    if (!composer) throw new Error("no composer input");
    typeAt(...center(composer.bounds), MESSAGE);
    // Fold the keyboard first: while it is open the transcript's rows are not in the layout
    // tree, so the echo cannot be verified, and the send button sits at a moving position.
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(800);
    const { bounds } = waitFor("send button", ["thread-send"]);
    const [left, top, right, bottom] = bounds;
    const width = right - left;
    const height = bottom - top;
    if (!(height > 0 && Math.abs(width - height) <= 1)) {
      throw new Error(`send button is not square (${width} × ${height})`);
    }
    tap(...center(bounds));
    // First send in a fresh Space trips AI_CONSENT_REQUIRED; allow it and the send continues.
    // The dialog follows the failed RPC, so poll briefly for it (absent = consent already given).
    const deadline = Date.now() + 5000;
    let consent = null;
    while (Date.now() < deadline && !consent) {
      consent = findNode("允许", "Allow");
      if (!consent) sleep(300);
    }
    if (consent) {
      // The sheet swallows clicks during its opening takeover: tap, verify it took, retry.
      for (let attempt = 0; attempt < 6; attempt++) {
        const button = findNode("允许", "Allow");
        if (!button) break;
        const [x, y] = center(button.bounds);
        tap(x, y);
        sleep(1000);
      }
      if (findNode("暂不", "Not now")) throw new Error("consent dialog did not close");
    }
    waitFor("sent echo", [MESSAGE]);
  });

  step("receive the injected reply", () => {
    fixture("/__threadEvent", {
      botId: "bot-1",
      type: "thread.message.created",
      runId: "smoke-run",
      payload: {
        messageId: "smoke-reply",
        role: "bot",
        blocks: [{ kind: "text", text: REPLY }],
      },
    });
    // Close the run the fixture opened for the send, so the composer returns to idle.
    fixture("/__threadEvent", { botId: "bot-1", type: "run.completed", runId: "smoke-run" });
    waitFor("reply bubble", [REPLY], 15_000);
  });
  b08a.chatCard();
  step("managed app_connect OAuth in the system browser", () => {
    fixture("/__threadEvent", {
      botId: "bot-1",
      type: "thread.message.created",
      runId: "smoke-app-connect-run",
      payload: {
        messageId: "smoke-app-connect",
        role: "bot",
        blocks: [
          {
            kind: "app_connect",
            connectorId: "connector-managed",
            provider: "gmail",
            name: "Gmail",
            description: "Search and send email",
            logo: null,
            status: "pending",
          },
        ],
      },
    });
    waitFor("app_connect card", ["Search and send email"]);
    fixture("/__integrationControl", { holdNextCompletion: true });
    tapText("Connect", "连接", "連線");
    const started = waitForIntegration("managed connection begin", (state) =>
      state.connections.some((row) => row.provider === "gmail"),
    );
    const connection = started.connections.find((row) => row.provider === "gmail");
    // Fixture readiness models the provider; returning to the app drives the real completion.
    fixture("/__integrationControl", { readyConnection: connection.id });
    waitFor("OAuth browser callback", ["You can close this window."], 15_000);
    sh("hdc shell 'aa start -a EntryAbility -b com.botone.app' >/dev/null");
    waitFor("app_connect connected", ["Connected", "已连接", "已連線"], 20_000);
    const completed = waitForIntegration("app_connect onboarding notification", (state) =>
      state.writes.some(
        (row) => row.procedure === "/rpc/onboarding/appConnected" && row.input?.botId === "bot-1",
      ),
    );
    const notification = completed.writes.find(
      (row) => row.procedure === "/rpc/onboarding/appConnected" && row.input?.botId === "bot-1",
    );
    if (notification.input.provider !== "gmail") throw new Error("wrong appConnected provider");
    fixture("/__threadEvent", {
      botId: "bot-1",
      type: "run.completed",
      runId: "smoke-app-connect-run",
    });
  });

  step("disconnected parent signs in directly until Add another", () => {
    fixture("/__threadEvent", {
      botId: "bot-1",
      type: "thread.message.created",
      runId: "smoke-parent-run",
      payload: {
        messageId: "smoke-parent",
        role: "bot",
        blocks: [
          {
            kind: "app_connect",
            connectorId: "mcp_preset",
            provider: "fixture-oauth",
            accountParentId: "server-parent",
            name: "Fixture OAuth",
            description: "Browser sign-in",
            logo: null,
            status: "pending",
          },
        ],
      },
    });
    waitFor("disconnected parent card", ["Fixture OAuth"]);
    waitFor("direct parent sign-in", ["Sign in", "登录", "登入"]);
    if (findNode("Account name", "账户名称", "帳號名稱")) {
      throw new Error("disconnected parent unexpectedly requires a new account name");
    }
    tapText("Add another", "再添加一个", "再新增一個");
    waitFor("explicit account name", ["Account name", "账户名称", "帳號名稱"]);
    for (let attempt = 0; attempt < 3 && !findNode("Cancel", "取消"); attempt += 1) {
      sh("hdc shell uitest uiInput swipe 660 1750 660 950 300");
      sleep(400);
    }
    tapText("Cancel", "取消");
    waitFor("direct parent sign-in restored", ["Sign in", "登录", "登入"]);
    if (findNode("Account name", "账户名称", "帳號名稱")) {
      throw new Error("cancelling Add another left the account name visible");
    }
    fixture("/__threadEvent", { botId: "bot-1", type: "run.completed", runId: "smoke-parent-run" });
  });

  step("settings", () => {
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(1200);
    // The account avatar sits right of the Archived link in the inbox header.
    const archived = findNode("已归档", "Archived");
    if (!archived) throw new Error("inbox header missing");
    tap(archived.bounds[2] + 80, 205);
    waitFor("settings", ["Settings", "设置"]);
    const model = findNode("Fake Fast Model");
    if (!model) throw new Error("model row missing its server label");
  });
  b08b.computersSettings();
  step("integrations navigation", () => {
    tapText("Integrations", "集成", "整合");
    waitFor("integrations catalog", ["Add custom", "添加自定义", "新增自訂項目"]);
    waitFor("installed managed app", ["Notion"]);
    waitFor("installed MCP server", ["Shared Research"]);
    waitFor("custom source", ["Team API"]);
    const search = dumpNodes().find((entry) => entry.input);
    if (!search) throw new Error("integration search field missing");
    typeAt(...center(search.bounds), "gmail");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("local search result", ["Gmail"]);
    tapText("Search public MCP directory", "搜索公共 MCP 目录", "搜尋公共 MCP 目錄");
    waitForIntegration("manual public catalog search", (state) =>
      state.writes.some(
        (row) =>
          row.procedure === "/rpc/capabilities/catalogSearch" && row.input?.query === "gmail",
      ),
    );
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings after integrations", ["Settings", "设置"]);
  });

  b06b.templates();

  step("plugin navigation", () => {
    tapText("Integrations", "集成", "整合");
    waitFor("integrations catalog for plugins", ["Add custom", "添加自定义", "新增自訂項目"]);
    for (let index = 0; index < 4; index += 1) {
      const plugin = findNode("Research Tools");
      if (plugin && plugin.bounds[1] >= 0 && plugin.bounds[3] < 1700) break;
      sh("hdc shell uitest uiInput swipe 540 1500 540 700 350");
      sleep(500);
    }
    tapText("Research Tools");
    waitFor("plugin source", ["View source", "查看源代码", "檢視來源"]);
    waitFor("plugin app", ["research.example.com/mcp"]);
    waitFor("plugin skill", ["research-search"]);
    waitFor("plugin connector action", ["Connect", "连接", "連接"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("integrations after plugin", ["Add custom", "添加自定义", "新增自訂項目"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings after plugin", ["Settings", "设置"]);
  });

  b06b.skills();
  b06b.skillsTemplates();
  step("models navigation", () => {
    tapText("模型", "Model");
    waitFor("models page", ["主模型", "Main model", "连接模型", "Connect a model"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings after models", ["Settings", "设置"]);
  });
  createB07SmokeSteps(smokeTools).modelAccount();
  step("approvals navigation", () => {
    tapText("Approvals", "审批", "審批");
    waitFor("approvals page", [
      "Always allow",
      "始终允许",
      "始終允許",
      "Always ask",
      "总是询问",
      "總是詢問",
    ]);
    tapText("Add rule", "添加规则", "新增規則", "新增规则");
    waitFor("approval rule picker", ["Add mcp server"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("approvals after picker", ["Always allow", "始终允许", "始終允許"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings after approvals", ["Settings", "设置"]);
  });

  step("artifacts navigation", () => {
    tapText("Artifacts", "产物", "成品");
    waitFor("artifacts page", ["All files", "全部文件", "所有檔案"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings after artifacts", ["Settings", "设置"]);
  });

  if (SHOT_DIR) {
    step("routine light and dark captures", () => {
      for (const [theme, name] of [
        ["Light", "light"],
        ["Dark", "dark"],
      ]) {
        tapText("Appearance", "外观", "外觀");
        tapText(
          theme,
          theme === "Light" ? "浅色" : "深色",
          theme === "Light" ? "淺色" : "深色模式",
        );
        sleep(700);
        sh('hdc shell "uitest uiInput keyEvent Back"');
        waitFor(`inbox in ${name} theme`, ["Alpha", "Beta"]);
        tapText("+", "添加");
        tapText("Get a bot");
        tapText(MARKET_BOT);
        tapText("Routines", "例行任务", "例行任務");
        waitFor(`${name} routine list`, ["Weekly digest"]);
        shot(`routines-list-${name}`);
        tapText("Weekly digest");
        waitFor(`${name} routine detail`, ["Run history", "运行记录", "執行紀錄"]);
        shot(`routine-detail-${name}`);
        tapText("Edit routine", "编辑例行任务", "編輯例行任務");
        waitFor(`${name} routine editor`, ["Edit routine", "编辑例行任务", "編輯例行任務"]);
        shot(`routine-edit-${name}`);
        if (name === "dark") {
          sh("hdc shell uitest uiInput swipe 540 1300 540 650 350");
          sleep(500);
          waitFor("dark routine triggers", ["Webhook", "Email", "邮件", "電子郵件"]);
          shot("routine-triggers");
        }
        sh('hdc shell "uitest uiInput keyEvent Back"');
        sleep(700);
        waitFor(`${name} routine detail after edit`, ["Run history", "运行记录", "執行紀錄"]);
        for (let index = 0; index < 4; index += 1) {
          sh('hdc shell "uitest uiInput keyEvent Back"');
          sleep(700);
        }
        waitFor(`inbox after ${name} routine captures`, ["Alpha", "Beta"]);
        const archived = findNode("已归档", "Archived");
        if (!archived) throw new Error(`inbox header missing after ${name} captures`);
        tap(archived.bounds[2] + 80, 205);
        waitFor(`settings after ${name} routine captures`, ["Settings", "设置"]);
        if (name === "dark") {
          tapText("Integrations", "集成", "整合");
          for (let index = 0; index < 5 && !findNode("Templates", "模板", "範本"); index += 1) {
            sh("hdc shell uitest uiInput swipe 540 1450 540 750 350");
            sleep(400);
          }
          tapExact("Templates", "模板", "範本");
          waitFor("dark template list", ["Morning briefing", "晨间简报", "晨間簡報"]);
          shot("templates-dark");
          tapText("Morning briefing", "晨间简报", "晨間簡報");
          waitFor("dark template detail", ["Create bot", "创建 Bot", "建立機器人"]);
          shot("template-detail-dark");
          sh('hdc shell "uitest uiInput keyEvent Back"');
          sh('hdc shell "uitest uiInput keyEvent Back"');
          sh('hdc shell "uitest uiInput keyEvent Back"');
          waitFor("settings after dark templates", ["Settings", "设置"]);
          b08a.darkCaptures();
          b08b.darkCaptures();
        }
      }
    });
  }
  step("sign out", () => {
    b08b.prepareSignOut();
    scrollToSignOut();
    tapText("退出登录", "Sign out");
    waitFor("sign-in", ["登录 BotONE", "Sign in to BotONE", "注册 BotONE", "Sign up for BotONE"]);
    b08b.verifySignedOut();
  });

  console.log("SMOKE PASS");
} catch (err) {
  console.error(`SMOKE FAIL at [${failed}]: ${err.message}`);
  process.exit(1);
}
