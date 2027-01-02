// Attachment and Files RPC fixture used by the Harmony device suite and the walkthrough.
import { createHash } from "node:crypto";
import { outputJson, validInput } from "./bots/fixture-contract.mjs";
import { bearer, json, rpcError } from "./fixture-http.mjs";

const artifacts = new Map();
const families = new Map();
const nonces = new Map();
const inFlightUploads = new Set();
const artifactCalls = [];
let nextId = 0;
let uploadControl = {};

/** Keeps a cancelled body's socket from occupying the emulator's HTTP queue through later suites. */
export function trackArtifactUpload(req, res) {
  if (req.url !== "/rpc/artifacts/create") return;
  const entry = { req, res };
  inFlightUploads.add(entry);
  req.once("aborted", () => res.destroy());
  res.once("close", () => inFlightUploads.delete(entry));
}

const targetOf = (input) => input.groupId ?? input.botId;
const metadataOf = (artifact) => {
  const metadata = { ...artifact };
  delete metadata.contentBase64;
  // The shared ArtifactSchema uses this field for filtering but does not expose it on the wire.
  delete metadata.meetingSessionId;
  return metadata;
};

function putArtifact(artifact, familyId = artifact.id) {
  artifacts.set(artifact.id, artifact);
  families.set(artifact.id, familyId);
}

function seedArtifact(id, familyId, fields) {
  const content = Buffer.from(fields.content ?? "", "utf8");
  putArtifact(
    {
      id,
      botId: fields.botId ?? "bot-1",
      groupId: null,
      runId: fields.runId === undefined ? "run-fixture" : fields.runId,
      meetingSessionId: fields.meetingSessionId ?? null,
      name: fields.name,
      description: fields.description ?? null,
      mimeType: fields.mimeType,
      contentBase64: content.toString("base64"),
      size: content.length,
      version: fields.version ?? 1,
      createdAt: fields.createdAt ?? new Date(Date.now() - 60_000).toISOString(),
    },
    familyId,
  );
}

function seedFiles() {
  const html = `<!doctype html><html><head><meta name="viewport" content="width=device-width"></head><body style="font:16px system-ui;padding:24px"><h1>Sandbox security probe</h1><pre id="probe" style="white-space:pre-wrap">Script pending</pre><script>
const lines = [];
const paint = () => { document.getElementById('probe').textContent = lines.join('\\n'); };
const report = (label, value) => {
  const prefix = label + ':';
  const at = lines.findIndex((line) => line.startsWith(prefix));
  if (at >= 0) lines[at] = prefix + ' ' + value;
  else lines.push(prefix + ' ' + value);
  paint();
};
report('script', 'ran');
document.addEventListener('securitypolicyviolation', (event) => {
  if (event.blockedURI.includes('probe.css')) report('css-import', 'blocked');
  if (event.blockedURI.includes('__sandboxBeacon')) report('beacon', 'blocked');
});
const style = document.createElement('style');
style.textContent = "@import url('https://example.com/probe.css');";
document.head.appendChild(style);
try { localStorage.setItem('probe', 'no'); report('storage', 'available'); } catch { report('storage', 'blocked'); }
try {
  document.cookie = 'probe=no';
  report('cookie', document.cookie.includes('probe=no') ? 'available' : 'blocked');
} catch { report('cookie', 'blocked'); }
try {
  fetch('https://example.com/fetch').then(() => report('fetch', 'available')).catch(() => report('fetch', 'blocked'));
} catch { report('fetch', 'blocked'); }
try {
  const xhr = new XMLHttpRequest();
  xhr.open('GET', 'https://example.com/xhr');
  xhr.onload = () => report('xhr', 'available');
  xhr.onerror = () => report('xhr', 'blocked');
  xhr.send();
} catch { report('xhr', 'blocked'); }
try {
  const socket = new WebSocket('wss://example.com/socket');
  socket.onopen = () => report('websocket', 'available');
  socket.onerror = () => report('websocket', 'blocked');
} catch { report('websocket', 'blocked'); }
try {
  report(
    'beacon',
    navigator.sendBeacon('http://10.0.2.2:8787/__sandboxBeacon', 'probe') ? 'queued' : 'blocked',
  );
} catch { report('beacon', 'blocked'); }
window.openProbe = () => {
  const before = location.href;
  const opened = window.open('http://10.0.2.2:8787/__sandboxWindowOpen');
  if (!opened) { report('window.open', 'blocked'); return; }
  report('window.open', 'checking');
  setTimeout(() => {
    try {
      const after = opened.location.href;
      report('window.open', after === before || after === 'about:blank'
        ? 'blocked (no external navigation)' : 'url: ' + after.slice(0, 80));
      opened.close();
    } catch { report('window.open', 'cross-origin (check server log)'); }
  }, 500);
};
</script><p><a href="https://example.com/link">External navigation probe</a></p><p><a target="_blank" href="https://example.com/new-tab">New tab navigation probe</a></p><p><button onclick="window.openProbe()">window.open probe</button></p></body></html>`;
  seedArtifact("artifact-html", "artifact-html", {
    name: "Sandbox security probe.html",
    description: "Inline script with network, storage and navigation probes",
    mimeType: "text/html",
    content: html,
  });
  const attackPage = (label, head, action) =>
    `<!doctype html><html><head>${head}</head><body style="font:16px system-ui;padding:24px"><pre id="probe">Script pending</pre><script>document.getElementById('probe').textContent='script: ran\\nORIGINAL ${label}';${action}</script></body></html>`;
  seedArtifact("artifact-sandbox-replace", "artifact-sandbox-replace", {
    name: "Sandbox replace probe.html",
    mimeType: "text/html",
    content: attackPage(
      "replace",
      "",
      `setTimeout(() => { const page = "<script>document.body.textContent='ESCAPED-replace'<\\/script>"; location.replace("data:text/html," + encodeURIComponent(page)); }, 250);`,
    ),
  });
  seedArtifact("artifact-sandbox-href", "artifact-sandbox-href", {
    name: "Sandbox href probe.html",
    mimeType: "text/html",
    content: attackPage(
      "href",
      "",
      `setTimeout(() => { const page = "<script>document.body.textContent='ESCAPED-href'<\\/script>"; location.href = "data:text/html," + encodeURIComponent(page); }, 250);`,
    ),
  });
  seedArtifact("artifact-sandbox-meta", "artifact-sandbox-meta", {
    name: "Sandbox meta probe.html",
    mimeType: "text/html",
    content: attackPage(
      "meta",
      `<meta http-equiv="refresh" content="0;url=data:text/html,%3Cscript%3Edocument.body.textContent='ESCAPED-meta'%3C/script%3E">`,
      "",
    ),
  });
  seedArtifact("artifact-sandbox-sync", "artifact-sandbox-sync", {
    name: "Sandbox sync probe.html",
    mimeType: "text/html",
    content: `<!doctype html><html><body><script>try { location.replace("data:text/html," + encodeURIComponent("<script>document.body.textContent='ESCAPED-sync'<\\/script>")); } catch (e) {} try { location.href = "data:text/html," + encodeURIComponent("<script>document.body.textContent='ESCAPED-href'<\\/script>"); } catch (e) {} document.write("ORIGINAL sync survived");</script><p>ORIGINAL sync marker</p></body></html>`,
  });
  seedArtifact("artifact-sandbox-unicode", "artifact-sandbox-unicode", {
    name: "Sandbox unicode probe.html",
    mimeType: "text/html",
    content: `<!doctype html><html><body style="font:20px system-ui;padding:24px"><p id="txt">中文🙂日本語</p><pre id="probe"></pre><script>const s = document.getElementById('txt').textContent; const cps = [...s].map(c => c.codePointAt(0).toString(16)).join(','); document.getElementById('probe').textContent = cps === '4e2d,6587,1f642,65e5,672c,8a9e' ? 'UNICODE CODEPOINTS OK' : 'UNICODE MISMATCH ' + cps;</script></body></html>`,
  });
  seedArtifact("artifact-sandbox-large", "artifact-sandbox-large", {
    name: "Sandbox large probe.html",
    mimeType: "text/html",
    content:
      `<!doctype html><html><body style="font:24px system-ui;padding:24px"><div id="banner">PENDING</div>` +
      `<p style="color:#ddd">filler</p>`.repeat(150000) +
      `<div id="tail">LARGE TAIL MARKER</div><script>const t = document.getElementById('tail'); document.getElementById('banner').textContent = (t && t.textContent === 'LARGE TAIL MARKER') ? 'LARGE TAIL OK >2MiB' : 'LARGE TAIL MISSING';</script></body></html>`,
  });
  seedArtifact("artifact-notes-v2", "artifact-notes", {
    name: "Release notes.md",
    description: "A Markdown artifact with two versions",
    mimeType: "text/markdown",
    version: 2,
    content:
      "# Release notes\n\n- Sandboxed **HTML** preview\n- Selectable text\n\n```ts\nconst version = 2;\n```\n",
    createdAt: new Date(Date.now() - 120_000).toISOString(),
  });
  seedArtifact("artifact-notes-v1", "artifact-notes", {
    name: "Release notes.md",
    description: "A Markdown artifact with two versions",
    mimeType: "text/markdown",
    version: 1,
    content: "# Release notes\n\nVersion one.\n",
    createdAt: new Date(Date.now() - 3_600_000).toISOString(),
  });
  seedArtifact("artifact-long", "artifact-long", {
    name: "Long preview.txt",
    description: "More than one hundred thousand characters",
    mimeType: "text/plain",
    content: `Start\n${"0123456789".repeat(10_010)}`,
  });
  seedArtifact("artifact-long-markdown", "artifact-long-markdown", {
    name: "Long preview.md",
    mimeType: "text/markdown",
    content: `# Start\n${"m".repeat(100_010)}`,
  });
  seedArtifact("artifact-long-html", "artifact-long-html", {
    name: "Whole long preview.html",
    mimeType: "text/html",
    content: `<!doctype html><html><body><div>${"h".repeat(400_100)}</div><div id="tail">TAIL</div></body></html>`,
  });
  seedArtifact("artifact-image", "artifact-image", {
    name: "Pixel.png",
    description: "A one-pixel PNG",
    mimeType: "image/png",
    content: Buffer.from(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR4nGOI/w8AAcABX77TsnkAAAAASUVORK5CYII=",
      "base64",
    ),
  });
  seedArtifact("artifact-pdf", "artifact-pdf", {
    name: "Document.pdf",
    description: "PDF fixture",
    mimeType: "application/pdf",
    content: "%PDF-1.4\n1 0 obj<</Type/Catalog>>endobj\n%%EOF\n",
  });
  seedArtifact("artifact-empty", "artifact-empty", {
    name: "Empty.txt",
    mimeType: "text/plain",
    content: "",
  });
  seedArtifact("artifact-upload", "artifact-upload", {
    name: "My upload.txt",
    mimeType: "text/plain",
    content: "Uploaded by the current user",
    runId: null,
  });
  seedArtifact("artifact-meeting", "artifact-meeting", {
    name: "Meeting summary.txt",
    mimeType: "text/plain",
    content: "Created from a meeting session",
    runId: null,
    meetingSessionId: "meeting-fixture",
  });
  seedArtifact("artifact-other-bot", "artifact-other-bot", {
    name: "Beta notes.txt",
    botId: "bot-2",
    mimeType: "text/plain",
    content: "Made by Beta",
  });
}

export function resetArtifacts() {
  for (const { req, res } of inFlightUploads) {
    req.destroy();
    res.destroy();
  }
  inFlightUploads.clear();
  artifacts.clear();
  families.clear();
  nonces.clear();
  artifactCalls.length = 0;
  nextId = 0;
  uploadControl = {};
  seedFiles();
}

function validId(value) {
  return typeof value === "string" && value.length > 0 && !value.includes("\0");
}

function readArtifact(res, artifact, id, procedure = "artifacts.getById") {
  if (!artifact) return rpcError(res, 404, "NOT_FOUND", "Attachment unavailable");
  if (uploadControl.failReadId === id) {
    return rpcError(res, 503, "UNAVAILABLE", "Artifact read unavailable");
  }
  const delay = Math.min(2_000, Number(uploadControl.readDelays?.[id]) || 0);
  const answer = () => outputJson(res, procedure, artifact);
  if (delay <= 0) return answer();
  const timer = setTimeout(answer, delay);
  res.once("close", () => clearTimeout(timer));
}

function listSpace(res, input) {
  if (uploadControl.failNextList) {
    uploadControl.failNextList = false;
    return rpcError(res, 503, "UNAVAILABLE", "Artifact list unavailable");
  }
  if (input.botId !== undefined && !validId(input.botId)) {
    return rpcError(res, 400, "BAD_REQUEST", "Invalid bot filter");
  }
  if (input.madeByBots !== undefined && typeof input.madeByBots !== "boolean") {
    return rpcError(res, 400, "BAD_REQUEST", "Invalid source filter");
  }
  if (
    input.limit !== undefined &&
    (!Number.isInteger(input.limit) || input.limit < 1 || input.limit > 60)
  ) {
    return rpcError(res, 400, "BAD_REQUEST", "Invalid page size");
  }
  let offset = 0;
  if (input.cursor !== undefined) {
    if (typeof input.cursor !== "string" || !/^offset:[1-9][0-9]*$/.test(input.cursor)) {
      return rpcError(res, 400, "BAD_REQUEST", "Invalid cursor");
    }
    offset = Number(input.cursor.slice(7));
  }
  const latest = new Map();
  for (const artifact of artifacts.values()) {
    const familyId = families.get(artifact.id);
    const current = latest.get(familyId);
    if (!current || artifact.version > current.version) latest.set(familyId, artifact);
  }
  const rows = [...latest.values()]
    .filter((artifact) => !input.botId || artifact.botId === input.botId)
    .filter(
      (artifact) =>
        !input.madeByBots || artifact.runId !== null || artifact.meetingSessionId !== null,
    )
    .sort((a, b) => b.createdAt.localeCompare(a.createdAt) || b.id.localeCompare(a.id));
  const limit = input.limit ?? 30;
  const page = rows.slice(offset, offset + limit);
  const items = page.map((artifact) => ({
    ...metadataOf(artifact),
    versionCount: [...families.values()].filter((id) => id === families.get(artifact.id)).length,
  }));
  return json(res, 200, {
    json: { items, nextCursor: offset + limit < rows.length ? `offset:${offset + limit}` : null },
  });
}

function listVersions(res, input) {
  if (!validId(input.familyId)) return rpcError(res, 400, "BAD_REQUEST", "Invalid family");
  const familyId = families.get(input.familyId);
  if (!familyId) return rpcError(res, 404, "NOT_FOUND", "Artifact unavailable");
  const versions = [...artifacts.values()]
    .filter(
      (artifact) =>
        families.get(artifact.id) === familyId && artifact.id !== uploadControl.hideVersionId,
    )
    .sort((a, b) => b.version - a.version)
    .map(metadataOf);
  return json(res, 200, { json: versions });
}

function removeFamily(res, input) {
  if (!validId(input.artifactId)) return rpcError(res, 400, "BAD_REQUEST", "Invalid artifact");
  const familyId = families.get(input.artifactId);
  if (!familyId) return rpcError(res, 404, "NOT_FOUND", "Artifact unavailable");
  if (uploadControl.failDeleteId === input.artifactId) {
    return rpcError(res, 503, "UNAVAILABLE", "Artifact delete unavailable");
  }
  for (const [id, family] of [...families]) {
    if (family !== familyId) continue;
    families.delete(id);
    artifacts.delete(id);
  }
  for (const [key, artifact] of [...nonces]) {
    if (!artifacts.has(artifact.id)) nonces.delete(key);
  }
  return json(res, 200, { json: { ok: true } });
}

function validMarks(marks) {
  if (!Array.isArray(marks) || marks.length < 1 || marks.length > 20) return false;
  const point = (value) =>
    Array.isArray(value) &&
    value.length === 2 &&
    value.every((n) => Number.isFinite(n) && n >= 0 && n <= 1);
  return marks.every((mark) => {
    if (!mark || typeof mark !== "object") return false;
    if (mark.kind === "pin") return point(mark.at);
    if (mark.kind === "box") return point(mark.from) && point(mark.to);
    return (
      mark.kind === "stroke" &&
      Array.isArray(mark.points) &&
      mark.points.length >= 2 &&
      mark.points.length <= 500 &&
      mark.points.every(point)
    );
  });
}

function markUp(res, input) {
  const original = artifacts.get(input.artifactId);
  if (
    !validId(input.artifactId) ||
    typeof input.clientNonce !== "string" ||
    !input.clientNonce ||
    input.clientNonce.length > 200 ||
    input.clientNonce.includes("\0") ||
    !validMarks(input.marks)
  ) {
    return rpcError(res, 400, "BAD_REQUEST", "Invalid image markup");
  }
  if (!original || targetOf(original) !== targetOf(input)) {
    return rpcError(res, 404, "NOT_FOUND", "Attachment unavailable");
  }
  const key = JSON.stringify([targetOf(input), input.clientNonce]);
  const saved = nonces.get(key);
  if (saved) return json(res, 200, { json: metadataOf(saved) });
  const marked = {
    ...original,
    id: `attachment-${++nextId}`,
    name: `Marked ${original.name}`,
    version: 1,
    createdAt: new Date().toISOString(),
  };
  putArtifact(marked);
  nonces.set(key, marked);
  return json(res, 200, { json: metadataOf(marked) });
}

function createArtifact(res, input) {
  const { name, mimeType, contentBase64, clientNonce } = input;
  const bytes = typeof contentBase64 === "string" ? Buffer.from(contentBase64, "base64") : null;
  if (!name || !mimeType || !bytes?.length || bytes.toString("base64") !== contentBase64) {
    return rpcError(res, 400, "BAD_REQUEST", "Invalid attachment");
  }
  if (uploadControl.failName === name) {
    return rpcError(res, 503, "UNAVAILABLE", "Upload unavailable");
  }
  const key = JSON.stringify([targetOf(input), clientNonce]);
  const saved = clientNonce ? nonces.get(key) : undefined;
  const artifact = saved ?? {
    id: `attachment-${++nextId}`,
    botId: input.botId ?? null,
    groupId: input.groupId ?? null,
    runId: null,
    name,
    mimeType,
    contentBase64,
    size: bytes.length,
    description: null,
    version: 1,
    createdAt: new Date().toISOString(),
  };
  putArtifact(artifact);
  if (clientNonce) nonces.set(key, artifact);
  const delay = Math.min(30_000, Number(uploadControl.delay) || 0);
  if (delay <= 0) return json(res, 200, { json: metadataOf(artifact) });
  const timer = setTimeout(() => json(res, 200, { json: metadataOf(artifact) }), delay);
  res.once("close", () => {
    clearTimeout(timer);
    res.destroy();
  });
}

function handleArtifactRpc(req, res, body) {
  const input = JSON.parse(body).json;
  if (bearer(req) !== "fake-token") return rpcError(res, 401, "UNAUTHORIZED", "Session expired");
  const proc = req.url.slice("/rpc/artifacts/".length);
  if (proc === "get" && !validInput("artifacts.get", input)) {
    return rpcError(res, 400, "BAD_REQUEST", "Invalid request");
  }
  artifactCalls.push({
    proc,
    input: proc === "create" ? { ...input, contentBase64: undefined } : input,
  });
  if (proc === "listSpace") return listSpace(res, input);
  if (proc === "listVersions") return listVersions(res, input);
  if (proc === "getById") {
    if (!validId(input.artifactId)) return rpcError(res, 400, "BAD_REQUEST", "Invalid artifact");
    return readArtifact(res, artifacts.get(input.artifactId), input.artifactId);
  }
  if (proc === "remove") return removeFamily(res, input);
  if (!targetOf(input)) return rpcError(res, 401, "UNAUTHORIZED", "Session expired");
  if (proc === "get") {
    const artifact = artifacts.get(input.artifactId);
    return artifact && targetOf(artifact) === targetOf(input)
      ? readArtifact(res, artifact, input.artifactId, "artifacts.get")
      : rpcError(res, 404, "NOT_FOUND", "Attachment unavailable");
  }
  if (proc === "markUp") return markUp(res, input);
  if (proc === "create") return createArtifact(res, input);
  return rpcError(res, 404, "NOT_FOUND", "Unknown artifact procedure");
}

/** True while the cancel test wants the upload body read slowly (see the server's walker). */
function uploadSlowBody() {
  return uploadControl.slowBody === true;
}

/** Accumulates a request body, pacing the upload's chunks when the cancel test asks for it. */
export function collectBody(req, add) {
  const slow = req.url === "/rpc/artifacts/create" && uploadSlowBody();
  req.on("data", (chunk) => {
    add(chunk);
    if (slow) {
      req.pause();
      setTimeout(() => req.resume(), 1500);
    }
  });
}

function controlArtifactFixture(res, body) {
  uploadControl = JSON.parse(body || "{}");
  const extraCount = Math.max(0, Math.min(100, Number(uploadControl.extraCount) || 0));
  for (let index = 0; index < extraCount; index++) {
    seedArtifact(`artifact-bulk-${index}`, `artifact-bulk-${index}`, {
      name: `Bulk ${String(index + 1).padStart(2, "0")}.txt`,
      mimeType: "text/plain",
      content: `Bulk artifact ${index + 1}`,
      createdAt: new Date(Date.now() - 86_400_000 - index * 1_000).toISOString(),
    });
  }
  return json(res, 200, { json: { ok: true } });
}

/** The fixture's attachment routes; false when the request is none of them. */
export function handleArtifactRoute(req, res, body) {
  if (req.url === "/__artifactControl") controlArtifactFixture(res, body);
  else if (req.url === "/__artifactState") {
    json(res, 200, {
      json: {
        calls: artifactCalls,
        items: [...artifacts.values()].map(metadataOf),
      },
    });
  } else if (req.url.startsWith("/rpc/artifacts/")) handleArtifactRpc(req, res, body);
  else return false;
  return true;
}

/** The request log keeps an upload's metadata, not its bytes: their length and digest stand in,
 *  so a test comparing logged bodies still proves the bytes themselves were identical. */
export function loggedBody(path, body) {
  if (path !== "/rpc/artifacts/create") return body;
  const input = JSON.parse(body).json;
  const bytes =
    typeof input.contentBase64 === "string" ? Buffer.from(input.contentBase64, "base64") : null;
  const digest = bytes === null ? "" : createHash("sha256").update(bytes).digest("hex");
  return JSON.stringify({
    json: {
      ...input,
      contentBase64: undefined,
      contentBytes: bytes?.length ?? 0,
      contentSha256: digest,
    },
  });
}

/** The blocks a send carries, or null when it names an artifact this target does not own. */
export function attachmentSendPayload(input, messages) {
  const artifactsForMessage = (input.artifactIds ?? []).map((id) => artifacts.get(id));
  if (artifactsForMessage.some((artifact) => !artifact || targetOf(artifact) !== targetOf(input))) {
    return null;
  }
  const blocks = input.text ? [{ kind: "text", text: input.text }] : [];
  for (const { id, name, mimeType, size } of artifactsForMessage) {
    const kind = ["image/jpeg", "image/png", "image/webp", "image/gif"].includes(mimeType)
      ? "image"
      : "file";
    blocks.push({ kind, artifactId: id, name, mimeType, ...(kind === "file" ? { size } : {}) });
  }
  const parent = input.replyToMessageId
    ? messages.find((msg) => msg.id === input.replyToMessageId)
    : undefined;
  const replyToMessageId = parent?.id;
  const attachment =
    parent?.blocks.find((block) => block.kind === "image") ??
    parent?.blocks.find((block) => block.kind === "file");
  return {
    blocks,
    ...(input.replyQuote && { replyQuote: input.replyQuote }),
    ...(parent && {
      replyToMessageId,
      replyPreview: {
        role: parent.role,
        author: parent.author,
        botId: parent.botId,
        text: parent.blocks
          .filter((block) => block.kind === "text")
          .map((block) => block.text)
          .join(" "),
        ...(attachment && { attachment }),
      },
    }),
  };
}

export function refuseImages(res, input) {
  if (
    uploadControl.confirmImages &&
    input.imageHandling !== "file" &&
    input.artifactIds?.some((id) => artifacts.get(id)?.mimeType.startsWith("image/"))
  ) {
    json(res, 409, {
      json: {
        code: "CONFLICT",
        status: 409,
        message: "This model cannot read images.",
        data: { reason: "model_image_input_unsupported" },
      },
    });
    return true;
  }
  return false;
}
