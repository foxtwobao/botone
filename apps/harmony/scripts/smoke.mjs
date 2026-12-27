// Emulator smoke (design §7.2 M4): one scripted pass over the whole Phase-1 flow with
// loud-failure verification at every step — launch, server page, sign-in, inbox, open chat,
// send (through the AI-consent gate), receive an injected reply, settings, sign-out. Run it
// twice back to back on an unchanged build to prove repeatability:
//
//   node apps/harmony/scripts/smoke.mjs            # one pass
//   node apps/harmony/scripts/smoke.mjs && node apps/harmony/scripts/smoke.mjs
//
// Preconditions: the fixture server on port 8787 (scripts/spike-sse-server.mjs), a connected
// emulator (hdc list targets), devecocli on PATH, and the app installed. The app follows the
// system language, so every assertion accepts the zh-CN and en strings of the same msgid.
import { execFileSync } from "node:child_process";
import process from "node:process";

const PORT = process.env.SMOKE_PORT ?? "8787";
const EMAIL = "ada@example.com";
const PASSWORD = "good";
const MESSAGE = "smoke hello";
const REPLY = "smoke reply";
const MARKET_BOT = "Topic Watch";

const run = (file, args, opts = {}) =>
  execFileSync(file, args, {
    encoding: "utf8",
    timeout: 30_000,
    stdio: ["ignore", "pipe", "pipe"],
    ...opts,
  });
const sh = (cmd) => run("/bin/sh", ["-c", cmd]);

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
    if (text || node.id || input) {
      out.push({ text, id: node.id, bounds: node.bounds ?? [], input });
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

function typeAt(x, y, text) {
  tap(x, y);
  // devecocli ui text cuts at the first space; uitest keeps the whole string.
  sh(`hdc shell "uitest uiInput text '${text}'"`);
  sleep(300);
}

function fixture(path, body) {
  const payload = body === undefined ? "" : ` -d '${JSON.stringify(body)}'`;
  sh(`curl -s -X POST http://127.0.0.1:${PORT}${path}${payload}`);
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
    sh('hdc shell "uitest uiInput keyEvent Back"');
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
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(500);
    // The form's submit button: the lowest matching text on screen.
    const submit = dumpNodes()
      .filter(
        (e) =>
          e.text === "继续" || e.text === "Continue" || e.text === "登录" || e.text === "Sign in",
      )
      .sort((a, b) => a.bounds[1] - b.bounds[1])
      .pop();
    if (!submit) throw new Error("no submit button");
    const [x, y] = center(submit.bounds);
    tap(x, y);
    waitFor("inbox", ["Alpha", "Beta"]);
  });

  step("open chat", () => {
    tapText("Alpha");
    waitFor("composer", ["thread-send"]);
  });
  step("market via the + menu", () => {
    // Back to the inbox first: the + button lives there.
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(1200);
    tapText("+", "添加");
    tapText("Get a bot");
    waitFor("market list", [MARKET_BOT, "Added", "已添加", "暂无机器人"]);
    tapText(MARKET_BOT);
    waitFor("listing", ["Add bot", "添加机器人", "Open", "打开"]);
    tapText("Add bot", "添加机器人");
    // The install lands the chat: the composer proves the bot thread opened.
    waitFor("chat after install", ["thread-send"], 15_000);
    // The install's navigation clears the stack, so the rest of the pass runs in the Alpha
    // thread again: back to the inbox, then reopen it.
    sh('hdc shell "uitest uiInput keyEvent Back"');
    sleep(1200);
    tapText("Alpha");
    waitFor("composer", ["thread-send"]);
  });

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
    // The provider normally marks this while the system browser is open. Doing it through the
    // fixture keeps the emulator pass deterministic; returning to the app drives the real poll.
    fixture("/__integrationControl", { readyConnection: connection.id });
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

  step("skills navigation and directory search", () => {
    tapText("Skills", "技能");
    waitFor("your skills", ["Your skills", "你的技能"]);
    tapText("Meeting notes");
    waitFor("skill editor", ["List decisions and actions."]);
    waitFor("skill save", ["Save", "保存", "儲存"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("skills after editor", ["Your skills", "你的技能"]);
    tapText("New skill", "新建技能", "新增技能");
    waitFor("new skill organization choice", [
      "Share with organization",
      "与组织共享",
      "與組織共用",
    ]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("skills after new editor", ["Your skills", "你的技能"]);
    const search = dumpNodes().find((entry) => entry.input);
    if (!search) throw new Error("skill search field missing");
    typeAt(...center(search.bounds), "gmail");
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("skills.sh directory result", ["Gmail Helper"]);
    waitForIntegration("skill directory RPC", (state) =>
      state.writes.some(
        (row) =>
          row.procedure === "/rpc/marketplace/skillDirectorySearch" && row.input?.query === "gmail",
      ),
    );
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings after skills", ["Settings", "设置"]);
  });

  step("models navigation", () => {
    tapText("模型", "Model");
    waitFor("models page", ["主模型", "Main model", "连接模型", "Connect a model"]);
    sh('hdc shell "uitest uiInput keyEvent Back"');
    waitFor("settings after models", ["Settings", "设置"]);
  });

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

  step("sign out", () => {
    scrollToSignOut();
    tapText("退出登录", "Sign out");
    waitFor("sign-in", ["登录 BotONE", "Sign in to BotONE", "注册 BotONE", "Sign up for BotONE"]);
  });

  console.log("SMOKE PASS");
} catch (err) {
  console.error(`SMOKE FAIL at [${failed}]: ${err.message}`);
  process.exit(1);
}
