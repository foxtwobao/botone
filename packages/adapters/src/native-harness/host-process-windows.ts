import type { NodeProcess } from "@rakazo/core/node/node-process";
import { forkNode } from "@rakazo/core/node/node-process";
import type { NativeProcessTree } from "../providers/computer/desktop/desktop-process-tree.js";
import { windowsProcessTree } from "../providers/computer/desktop/desktop-process-tree.js";

// Nothing launches until the parent owns the wrapper's Job. Under Electron utility processes,
// bootstrap and stdin frames arrive over process.parentPort; under plain Node, the first stdin
// line is bootstrap and subsequent bytes belong to the CLI protocol. It exits explicitly because
// an Electron utility process never exits on its own.
export const WINDOWS_HOST_WRAPPER = `
const { spawn } = require('node:child_process');
let child;
let started = false;
function start({ argv, env }, remaining) {
  started = true;
  child = spawn(argv[0], argv.slice(1), { env, shell: false, stdio: ['pipe', 'inherit', 'inherit'], windowsHide: true });
  child.stdin.on('error', () => {});
  if (remaining) child.stdin.write(remaining);
  child.on('error', (error) => { console.error(error.message); process.exit(1); });
  child.on('exit', (code) => { process.exit(code ?? 1); });
}
if (process.parentPort) {
  const queued = [];
  process.parentPort.on('message', (event) => {
    const message = event.data;
    if (!started) {
      if (message && typeof message === 'object' && Array.isArray(message.argv)) {
        start(message);
        for (const chunk of queued.splice(0)) child.stdin.write(chunk);
      }
      return;
    }
    if (typeof message === 'string') child.stdin.write(message);
    else if (message && typeof message === 'object' && typeof message.data === 'string') child.stdin.write(message.data);
  });
} else {
  let input = '';
  function receive(chunk) {
    input += chunk;
    const newline = input.indexOf('\\n');
    if (newline === -1) return;
    process.stdin.removeListener('data', receive);
    process.stdin.pause();
    const bootstrap = JSON.parse(input.slice(0, newline));
    const remaining = input.slice(newline + 1);
    input = '';
    start(bootstrap, remaining);
    process.stdin.pipe(child.stdin);
  }
  process.stdin.setEncoding('utf8');
  process.stdin.on('data', receive);
  process.stdin.on('end', () => { if (!started) process.exit(1); });
}
`;

export function spawnWindowsHostCommand(
  argv: string[],
  cwd: string,
  env: NodeJS.ProcessEnv,
): { child: NodeProcess; tree: NativeProcessTree } {
  const child = forkNode({ code: WINDOWS_HOST_WRAPPER, args: [], cwd, env });
  let owned: NativeProcessTree | undefined;
  let killed = false;
  const sendBootstrap = () => {
    if (child.postMessage) child.postMessage({ argv, env });
    else child.writeInput(`${JSON.stringify({ argv, env })}\n`);
  };
  if (child.pid !== undefined) {
    try {
      owned = windowsProcessTree(child.pid);
    } catch (error) {
      child.on("error", () => undefined);
      child.kill("SIGKILL");
      throw error;
    }
    sendBootstrap();
  } else {
    child.once("spawn", () => {
      try {
        owned = windowsProcessTree(child.pid!);
      } catch (error) {
        child.kill("SIGKILL");
        child.emit("error", error);
        return;
      }
      if (killed) owned.kill();
      else sendBootstrap();
    });
  }
  const tree: NativeProcessTree = {
    alive: () => (owned ? owned.alive() : !killed && child.exitCode === null),
    kill() {
      killed = true;
      if (owned) owned.kill();
      else child.kill("SIGKILL");
    },
    close: () => owned?.close(),
  };
  return { child, tree };
}
