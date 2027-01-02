import type { HostFrame, HostGrant } from "@rakazo/contracts";
import type { ExecutorDeps } from "../runs/executor/executor-deps.js";
import type { RunExecutorServices } from "../runs/lifecycle/run-attempt.js";
import type { HostPlatformCaller, HostPlatformRequest } from "./host-platform.js";

export function hostExecutionHandlers(services: RunExecutorServices, deps: ExecutorDeps) {
  return {
    async sync(who: HostPlatformCaller, input: HostGrant & { frames: HostFrame[] }) {
      const { syncHostExecution } = await import("./host-execution.js");
      return syncHostExecution(deps, who, input);
    },
    async platformTool(who: HostPlatformCaller, input: HostPlatformRequest) {
      const { executeHostPlatformTool } = await import("./host-platform.js");
      return executeHostPlatformTool(services, who, input);
    },
  };
}
