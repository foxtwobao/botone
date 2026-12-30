// Offline computer fixture. Every RPC input/output crosses the real appContract schemas.
// The desktop is a real HTTP page so ArkWeb rendering and its keyboard bridge are exercised.

import { resetBotsFixture } from "../bots/fixture.mjs";
import { outputJson, pairedDevicesJson, validInput } from "../bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "../fixture-http.mjs";

const PNG =
  "iVBORw0KGgoAAAANSUhEUgAAABAAAAAKCAIAAAAy3EnLAAAAFElEQVR4nGPgL1tAEmIY1TA0NQAA8xy3IdpPz04AAAAASUVORK5CYII=";
const PROCEDURES = new Map([
  ["/rpc/computer/status", "computer.status"],
  ["/rpc/computer/boot", "computer.boot"],
  ["/rpc/computer/keepAwake", "computer.keepAwake"],
  ["/rpc/computer/takeover", "computer.takeover"],
  ["/rpc/computer/release", "computer.release"],
  ["/rpc/computer/screenUrl", "computer.screenUrl"],
  ["/rpc/computer/preview", "computer.preview"],
  ["/rpc/computer/heartbeat", "computer.heartbeat"],
  ["/rpc/computer/dismissDiskWarning", "computer.dismissDiskWarning"],
  ["/rpc/computer/updates", "computer.updates"],
  ["/rpc/computer/dismissUpdate", "computer.dismissUpdate"],
  ["/rpc/computer/reset", "computer.reset"],
  ["/rpc/computer/recover", "computer.recover"],
  ["/rpc/computer/update", "computer.update"],
  ["/rpc/computer/homeVersions", "computer.homeVersions"],
  ["/rpc/computer/restoreHomeVersion", "computer.restoreHomeVersion"],
  ["/rpc/executions/list", "executions.list"],
  ["/rpc/executions/get", "executions.get"],
  ["/rpc/executions/configure", "executions.configure"],
  ["/rpc/cloudComputers/size/get", "cloudComputers.size.get"],
  ["/rpc/cloudComputers/size/set", "cloudComputers.size.set"],
  ["/rpc/bots/setComputer", "bots.setComputer"],
]);

let bots = [];
let computers = new Map();
let writes = [];
let pendingBoots = new Set();
let updates = [];
let homeVersions = [];
let executionConnections = [];
let executionConfigurations = new Map();
let executionConflict = false;
let repairError = false;
let restoreError = false;
let homeReadError = false;
let cloudSize = null;
let devices = [];
let deviceListStatus = 200;
let removeStatus = 200;
let deviceDeletes = [];
let deviceRequests = [];

function initial(botId) {
  return {
    botId,
    state: "running",
    mode: "team",
    awakeUntil: null,
    awakeHours: 0,
    awakeSupported: true,
    control: "none",
    leaseSequence: 0,
    leaseId: null,
    takeoverRequested: false,
    busyBotName: null,
    diskFullPercent: null,
    diskDismissedPercent: 0,
    bootAttempts: 0,
    heartbeatCount: 0,
    releases: [],
    failNextBoot: "",
    bootDelayMs: 0,
    screenAvailable: true,
    screenEvent: "connected",
    screenLoads: 0,
    shared: true,
    previewEmpty: false,
    canUpdate: true,
    repairBlocked: false,
  };
}

export function resetComputersFixture(currentBots) {
  for (const timer of pendingBoots) clearTimeout(timer);
  pendingBoots = new Set();
  bots = currentBots;
  computers = new Map(bots.map((bot) => [bot.id, initial(bot.id)]));
  writes = [];
  updates = [];
  homeVersions = [
    { id: "home-version-2", savedAt: "2026-12-29T10:30:00.000Z" },
    { id: "home-version-1", savedAt: "2026-12-28T09:00:00.000Z" },
  ];
  executionConnections = [
    {
      id: "connection-fixture",
      computerId: "computer-bot-1",
      label: "Fixture computer",
      online: true,
      profiles: [
        {
          id: "fixture-agent",
          revision: 1,
          label: "Fixture Agent",
          engineVersion: "1.0.0",
          status: "ready",
          defaultModel: "fake-model",
          models: [
            { id: "fake-model", label: "Fake Fast Model" },
            { id: "fake-slow", label: "Fake Careful Model" },
          ],
        },
        {
          id: "missing-agent",
          revision: 1,
          label: "Missing Agent",
          engineVersion: "1.0.0",
          status: "missing",
        },
      ],
    },
  ];
  executionConfigurations = new Map();
  executionConflict = false;
  repairError = false;
  restoreError = false;
  homeReadError = false;
  cloudSize = {
    savedSize: "standard",
    size: "standard",
    available: ["standard", "large"],
    canManage: true,
  };
  devices = [
    { deviceId: "device-office", name: "Office Mac", platform: "darwin", connected: true },
    { deviceId: "device-offline", name: "Offline PC", platform: "linux", connected: false },
  ];
  deviceListStatus = 200;
  removeStatus = 200;
  deviceDeletes = [];
  deviceRequests = [];
}

export function resetComputerBots(currentBots) {
  resetBotsFixture(currentBots);
  resetComputersFixture(currentBots);
}

function computerOf(botId) {
  if (!computers.has(botId)) computers.set(botId, initial(botId));
  return computers.get(botId);
}

function statusOf(computer) {
  const other = computer.control === "other";
  const own = computer.control === "user";
  return {
    botId: computer.botId,
    computerId: `computer-${computer.botId}`,
    ...(computer.awakeSupported ? { awakeUntil: computer.awakeUntil } : {}),
    mode: computer.mode,
    kind: "fake",
    state: computer.state,
    controlHolder: computer.control === "none" ? "none" : "user",
    controlBotId: computer.control === "none" ? null : computer.botId,
    takeoverRequested: computer.takeoverRequested,
    screenAvailable: computer.screenAvailable && ["running", "booting"].includes(computer.state),
    screenWidth: 1280,
    screenHeight: 800,
    homeRevision: "home-fake-1",
    busyBotName: computer.busyBotName,
    canUpdate: computer.canUpdate,
    terminalAvailable: true,
    ...(computer.repairBlocked ? { repairBlocked: true } : {}),
    shared: computer.shared,
    ...(other ? { controlledByOther: true } : {}),
    ...(own ? { controlLeaseId: computer.leaseId } : {}),
    ...(computer.diskFullPercent !== null &&
    computer.diskFullPercent > computer.diskDismissedPercent
      ? { diskFullPercent: computer.diskFullPercent }
      : {}),
  };
}

function bootError(res, kind) {
  if (kind === "allowance") {
    rpcError(res, 409, "COMPUTER_ALLOWANCE_USED", "No computer hours left.");
  } else if (kind === "busy") {
    rpcError(res, 409, "COMPUTER_BUSY", "Computer is busy");
  } else {
    rpcError(res, 500, "INTERNAL_SERVER_ERROR", "Internal server error");
  }
}

function updateOf(computer, action = "recover", status = "running") {
  const bot = bots.find((entry) => entry.id === computer.botId);
  return {
    id: `update-${computer.botId}-${action}`,
    botId: computer.botId,
    name: bot?.name ?? computer.botId,
    action,
    mode: computer.mode,
    status,
    stage: action === "recover" ? "restoring" : "preparing",
  };
}

export function handleComputerRequest(req, res, body, signal) {
  return handleComputerHttp(req, res, body) || handleComputerRpc(req, res, body, signal);
}

export function handleComputerRpc(req, res, body, signal) {
  const procedure = PROCEDURES.get(req.url);
  if (!procedure) return false;
  if (bearer(req) !== "fake-token") {
    rpcError(res, 401, "UNAUTHORIZED", "Session expired");
    return true;
  }
  const input = JSON.parse(body || "{}").json ?? {};
  if (!validInput(procedure, input)) {
    rpcError(res, 400, "BAD_REQUEST", "Invalid computer input");
    return true;
  }
  const computer = input.botId ? computerOf(input.botId) : null;
  writes.push({ procedure, input });
  if (procedure === "computer.updates") {
    outputJson(res, procedure, updates);
  } else if (procedure === "computer.dismissUpdate") {
    updates = updates.filter((update) => update.id !== input.id);
    outputJson(res, procedure, { ok: true });
  } else if (procedure === "computer.recover") {
    const update = updateOf(computer, "recover");
    updates = [update, ...updates.filter((item) => item.id !== update.id)];
    computer.state = "booting";
    outputJson(res, procedure, update);
  } else if (procedure === "computer.update") {
    const update = updateOf(computer, "update");
    updates = [update, ...updates.filter((item) => item.id !== update.id)];
    outputJson(res, procedure, update);
  } else if (procedure === "computer.reset") {
    if (repairError) {
      repairError = false;
      rpcError(res, 500, "INTERNAL_SERVER_ERROR", "Could not update computer");
      return true;
    }
    computer.state = "stopped";
    computer.control = "none";
    computer.leaseId = null;
    outputJson(res, procedure, statusOf(computer));
  } else if (procedure === "computer.homeVersions") {
    if (homeReadError) {
      rpcError(res, 500, "INTERNAL_SERVER_ERROR", "Could not load earlier versions");
      return true;
    }
    outputJson(res, procedure, homeVersions);
  } else if (procedure === "computer.restoreHomeVersion") {
    if (restoreError) {
      restoreError = false;
      rpcError(res, 500, "INTERNAL_SERVER_ERROR", "Could not restore files");
      return true;
    }
    outputJson(res, procedure, { ok: true });
  } else if (procedure === "executions.list") {
    outputJson(res, procedure, executionConnections);
  } else if (procedure === "executions.get") {
    outputJson(res, procedure, executionConfigurations.get(input.botId) ?? null);
  } else if (procedure === "executions.configure") {
    if (executionConflict && !input.stopActiveRuns) {
      rpcError(res, 409, "CONFLICT", "Active tasks are running");
      return true;
    }
    executionConflict = false;
    executionConfigurations.set(input.botId, input.configuration);
    outputJson(res, procedure, { ok: true });
  } else if (procedure === "cloudComputers.size.get") {
    outputJson(res, procedure, cloudSize);
  } else if (procedure === "cloudComputers.size.set") {
    cloudSize = { ...cloudSize, savedSize: input.size, size: input.size };
    outputJson(res, procedure, { ok: true });
  } else if (procedure === "computer.status") {
    outputJson(res, procedure, statusOf(computer));
  } else if (procedure === "computer.boot") {
    computer.bootAttempts += 1;
    if (computer.failNextBoot) {
      const failure = computer.failNextBoot;
      computer.failNextBoot = "";
      bootError(res, failure);
      return true;
    }
    if (computer.bootDelayMs > 0) {
      const delay = computer.bootDelayMs;
      computer.bootDelayMs = 0;
      computer.state = "booting";
      const timer = setTimeout(() => {
        pendingBoots.delete(timer);
        computer.state = "running";
        if (!res.destroyed && !res.writableEnded) outputJson(res, procedure, statusOf(computer));
        signal("computerUpdates");
      }, delay);
      pendingBoots.add(timer);
      return true;
    }
    computer.state = "running";
    outputJson(res, procedure, statusOf(computer));
  } else if (procedure === "computer.keepAwake") {
    computer.awakeHours = input.hours;
    computer.awakeUntil = input.hours
      ? new Date(Date.now() + input.hours * 3_600_000).toISOString()
      : null;
    outputJson(res, procedure, statusOf(computer));
  } else if (procedure === "computer.takeover") {
    if (computer.control === "other") {
      rpcError(res, 409, "CONFLICT", "Someone else is using this computer");
      return true;
    }
    computer.leaseSequence += 1;
    computer.leaseId = `lease-${computer.botId}-${computer.leaseSequence}`;
    computer.control = "user";
    outputJson(res, procedure, {
      leaseId: computer.leaseId,
      expiresAt: new Date(Date.now() + 90_000).toISOString(),
    });
  } else if (procedure === "computer.release") {
    computer.releases.push(input);
    if (!input.leaseId || input.leaseId === computer.leaseId) {
      computer.control = "none";
      computer.leaseId = null;
      if (input.reason) computer.takeoverRequested = false;
    }
    outputJson(res, procedure, { ok: true });
  } else if (procedure === "computer.screenUrl") {
    const host = req.headers.host ?? "127.0.0.1:8787";
    outputJson(res, procedure, {
      url:
        computer.state === "running" && computer.screenAvailable
          ? `http://${host}/__computerScreen?botId=${encodeURIComponent(computer.botId)}&view_only=${computer.control === "user" ? "false" : "true"}`
          : null,
    });
  } else if (procedure === "computer.preview") {
    outputJson(res, procedure, {
      image:
        computer.state === "running" && !computer.previewEmpty
          ? `data:image/png;base64,${PNG}`
          : null,
    });
  } else if (procedure === "computer.heartbeat") {
    computer.heartbeatCount += 1;
    outputJson(res, procedure, { ok: true });
  } else if (procedure === "computer.dismissDiskWarning") {
    computer.diskDismissedPercent = computer.diskFullPercent ?? 0;
    outputJson(res, procedure, { ok: true });
  } else if (procedure === "bots.setComputer") {
    computer.mode = input.mode;
    computer.state = "stopped";
    computer.control = "none";
    computer.leaseId = null;
    const bot = bots.find((entry) => entry.id === input.botId);
    if (!bot) {
      rpcError(res, 404, "NOT_FOUND", "Bot not found");
      return true;
    }
    bot.computerMode = input.mode;
    outputJson(res, procedure, bot);
  }
  if (
    ![
      "computer.status",
      "computer.screenUrl",
      "computer.preview",
      "computer.heartbeat",
      "computer.updates",
      "computer.homeVersions",
      "executions.list",
      "executions.get",
      "cloudComputers.size.get",
    ].includes(procedure)
  ) {
    signal("computerUpdates");
  }
  return true;
}

export function configureComputer(input) {
  const computer = computerOf(input.botId ?? "bot-1");
  for (const field of ["state", "mode", "control", "failNextBoot", "busyBotName", "screenEvent"]) {
    if (input[field] !== undefined) computer[field] = input[field];
  }
  for (const field of [
    "takeoverRequested",
    "screenAvailable",
    "shared",
    "previewEmpty",
    "awakeSupported",
    "canUpdate",
    "repairBlocked",
  ]) {
    if (typeof input[field] === "boolean") computer[field] = input[field];
  }
  if (Number.isInteger(input.bootDelayMs) && input.bootDelayMs >= 0) {
    computer.bootDelayMs = input.bootDelayMs;
  }
  if (input.awakeUntil === null || typeof input.awakeUntil === "string") {
    computer.awakeUntil = input.awakeUntil;
  }
  if (input.diskFullPercent === null || Number.isInteger(input.diskFullPercent)) {
    computer.diskFullPercent = input.diskFullPercent;
    computer.diskDismissedPercent = 0;
  }
  if (input.action === "reset") computers.set(computer.botId, initial(computer.botId));
  return computer;
}

export function configureComputerSettings(input) {
  if (Array.isArray(input.updates)) updates = input.updates;
  if (Array.isArray(input.homeVersions)) homeVersions = input.homeVersions;
  if (Array.isArray(input.executionConnections)) executionConnections = input.executionConnections;
  if (input.configuration !== undefined) {
    executionConfigurations.set(input.botId ?? "bot-1", input.configuration);
  }
  if (typeof input.executionConflict === "boolean") executionConflict = input.executionConflict;
  if (typeof input.repairError === "boolean") repairError = input.repairError;
  if (typeof input.restoreError === "boolean") restoreError = input.restoreError;
  if (typeof input.homeReadError === "boolean") homeReadError = input.homeReadError;
  if (input.cloud !== undefined) cloudSize = input.cloud;
  if (Array.isArray(input.devices)) devices = input.devices;
  if (Number.isInteger(input.deviceListStatus)) deviceListStatus = input.deviceListStatus;
  if (Number.isInteger(input.removeStatus)) removeStatus = input.removeStatus;
  if (input.resetDeletes === true) deviceDeletes = [];
  return settingsState();
}

function settingsState() {
  return {
    updates,
    homeVersions,
    executionConnections,
    executionConfigurations: Object.fromEntries(executionConfigurations),
    executionConflict,
    repairError,
    restoreError,
    homeReadError,
    cloud: cloudSize,
    devices,
    deviceListStatus,
    removeStatus,
    deviceDeletes,
    deviceRequests,
  };
}

function screenPage(botId, viewOnly, screenEvent) {
  return `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>
html,body{margin:0;width:100%;height:100%;background:#102a43;color:white;font-family:sans-serif}main{height:100%;box-sizing:border-box;padding:8%;background:linear-gradient(135deg,#0b7285,#1864ab)}h1{font-size:9vw;margin:0 0 5vw}.badge{display:inline-block;padding:3vw;background:#ffd43b;color:#102a43;font-weight:700;border-radius:2vw}#keys{margin-top:6vw;font-size:5vw;word-break:break-word}
</style></head><body><main><h1>FAKE REMOTE DESKTOP</h1><div class="badge">${viewOnly ? "VIEW ONLY" : "CONTROL ENABLED"}</div><div id="keys">Keyboard bridge ready</div></main><script>
const botId=decodeURIComponent("${encodeURIComponent(botId)}");
const viewOnly=${JSON.stringify(viewOnly === true)};
const screenEvent=decodeURIComponent("${encodeURIComponent(String(screenEvent))}");
const post=(value)=>window.ReactNativeWebView&&window.ReactNativeWebView.postMessage(value);
if(window.__rakazoNativeKeys){window.rakazoComputerKeyboard={run(command){fetch('/__computerKeys',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({botId,command})});document.getElementById('keys').textContent='Key: '+JSON.stringify(command);}};}
if(!viewOnly)document.addEventListener('pointerdown',()=>post('{"rakazoScreen":"input"}'));
if(screenEvent==='dropOnce'){post(JSON.stringify({rakazoScreen:'connected'}));setTimeout(()=>post(JSON.stringify({rakazoScreen:'disconnected'})),50);}else if(screenEvent!=='silent'){post(JSON.stringify({rakazoScreen:screenEvent}));}
</script></body></html>`;
}

export function handleComputerHttp(req, res, body) {
  if (req.url === "/api/devices" && req.method === "GET") {
    if (bearer(req) !== "fake-token") {
      json(res, 401, { message: "Session expired" });
      return true;
    }
    deviceRequests.push({
      method: "GET",
      path: req.url,
      space: req.headers["x-rakazo-space-id"] ?? "",
    });
    if (deviceListStatus !== 200) {
      json(res, deviceListStatus, { message: "Could not load" });
      return true;
    }
    pairedDevicesJson(res, { devices, phones: [] });
    return true;
  }
  if (req.url?.startsWith("/api/devices/") && req.method === "DELETE") {
    if (bearer(req) !== "fake-token") {
      json(res, 401, { message: "Session expired" });
      return true;
    }
    deviceRequests.push({
      method: "DELETE",
      path: req.url,
      space: req.headers["x-rakazo-space-id"] ?? "",
    });
    const deviceId = decodeURIComponent(req.url.slice("/api/devices/".length));
    deviceDeletes.push(deviceId);
    if (removeStatus === 200 || removeStatus === 404) {
      devices = devices.filter((device) => device.deviceId !== deviceId);
    }
    json(res, removeStatus, removeStatus === 200 ? { ok: true } : { message: "Could not remove" });
    return true;
  }
  if (req.url === "/__computerSettings") {
    json(res, 200, configureComputerSettings(body ? JSON.parse(body) : {}));
    return true;
  }
  if (req.url === "/__computerSettingsState") {
    json(res, 200, settingsState());
    return true;
  }
  if (req.url.startsWith("/__computerScreen")) {
    const target = new URL(req.url, "http://fixture.example");
    const botId = target.searchParams.get("botId") ?? "bot-1";
    const computer = computerOf(botId);
    computer.screenLoads += 1;
    const screenEvent = computer.screenEvent;
    if (screenEvent === "dropOnce") computer.screenEvent = "connected";
    const html = screenPage(botId, target.searchParams.get("view_only") !== "false", screenEvent);
    res.writeHead(200, {
      "content-type": "text/html; charset=utf-8",
      "cache-control": "no-store",
      "content-security-policy":
        "default-src 'self'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'",
    });
    res.end(html);
    return true;
  }
  if (req.url === "/__computerKeys" && req.method === "POST") {
    const input = JSON.parse(body || "{}");
    writes.push({ procedure: "screen.keyboard", input });
    json(res, 200, { ok: true });
    return true;
  }
  if (req.url === "/__computerControl") {
    const computer = configureComputer(body ? JSON.parse(body) : {});
    json(res, 200, { ok: true, computer });
    return true;
  }
  if (req.url === "/__computerState") {
    json(res, 200, { computers: Object.fromEntries(computers), writes, settings: settingsState() });
    return true;
  }
  return false;
}
