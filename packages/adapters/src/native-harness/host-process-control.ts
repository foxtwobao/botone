import type { ChildProcess, ChildProcessWithoutNullStreams } from "node:child_process";
import type { Readable, Writable } from "node:stream";
import type { NativeProcessTree } from "../providers/computer/desktop/desktop-process-tree.js";

/** Both supervisors read the launch request on fd 3 and confirm cleanup on fd 4. */
export function controlHostProcess(
  child: ChildProcess,
  request: object,
): {
  child: ChildProcessWithoutNullStreams;
  tree: NativeProcessTree;
} {
  const control = child.stdio[3] as Writable;
  const status = child.stdio[4] as Readable;
  let clean = false;
  child.once("error", () => {
    // A failed OS spawn never ran the supervisor or any CLI descendants.
    if (!child.pid) clean = true;
  });
  let acknowledgement = "";
  status.setEncoding("utf8");
  status.on("data", (chunk: string) => {
    acknowledgement += chunk;
    clean = acknowledgement === "clean\n";
  });
  control.on("error", () => {});
  status.on("error", () => {});
  control.write(`${JSON.stringify(request)}\n`);
  return {
    child: child as ChildProcessWithoutNullStreams,
    tree: {
      alive: () => !clean,
      kill: () => control.end(),
      close() {
        if (clean) {
          control.destroy();
          status.destroy();
        }
      },
    },
  };
}
