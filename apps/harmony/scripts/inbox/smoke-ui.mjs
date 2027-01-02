// Shared UI and fixture primitives for the Harmony emulator smoke.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

const PORT = process.env.SMOKE_PORT ?? "8787";
const run = (file, args, opts = {}) =>
  execFileSync(file, args, {
    encoding: "utf8",
    timeout: 30_000,
    stdio: ["ignore", "pipe", "pipe"],
    ...opts,
  });
const sh = (cmd) => run("/bin/sh", ["-c", cmd]);
const sleep = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

/** The nodes on screen. `quick` skips the CLI for uitest's own dump: about half the time, and less
 *  still on a busy host. For a state that will not wait for the slower read. */
function dumpNodes(quick = false) {
  let raw = "";
  if (!quick) {
    try {
      raw = sh("devecocli ui layout --format json 2>/dev/null");
    } catch {}
  }
  const start = raw.indexOf("[");
  let parsed;
  try {
    // devecocli may print a "New cli version" notice after the JSON; cut at the last bracket.
    parsed = JSON.parse(raw.slice(start, raw.lastIndexOf("]") + 1));
  } catch {
    parsed = [];
  }
  if (parsed.length === 0) {
    try {
      sh("hdc shell uitest dumpLayout -p /data/local/tmp/rakazo-smoke-layout.json >/dev/null");
      sh("hdc file recv /data/local/tmp/rakazo-smoke-layout.json /tmp/rakazo-smoke-layout.json");
      parsed = JSON.parse(readFileSync("/tmp/rakazo-smoke-layout.json", "utf8"));
    } catch {}
  }
  const out = [];
  const walk = (node) => {
    if (Array.isArray(node)) {
      for (const child of node) walk(child);
      return;
    }
    const view = node.attributes ?? node;
    const text = view.text || view.accessibilityText || view.description || "";
    const input = view.type === "TextInput" || view.type === "TextArea";
    const toggle = view.type === "Toggle";
    const bounds = Array.isArray(view.bounds)
      ? view.bounds
      : (view.bounds?.match(/-?\d+/g) ?? []).map(Number);
    if ((text || view.id || input || toggle) && bounds[2] > bounds[0] && bounds[3] > bounds[1]) {
      out.push({ text, id: view.id, bounds, input, toggle, type: view.type });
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
  const deadline = Date.now() + 12_000;
  for (;;) {
    const matches = dumpNodes().filter((entry) => variants.includes(entry.text));
    if (matches.length) {
      const target = matches[0];
      tap(...center(target.bounds));
      return target;
    }
    if (Date.now() > deadline) throw new Error(`exact text missing: ${variants.join("/")}`);
    sleep(400);
  }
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
  return run("curl", [
    "-fsS",
    "-X",
    "POST",
    `http://127.0.0.1:${PORT}${path}`,
    ...(body === undefined ? [] : ["--data", JSON.stringify(body)]),
  ]);
}

export {
  center,
  dumpNodes,
  findNode,
  fixture,
  longPressText,
  run,
  sh,
  sleep,
  tap,
  tapExact,
  tapText,
  typeAt,
  waitFor,
};
