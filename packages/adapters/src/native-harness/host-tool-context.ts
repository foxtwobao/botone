import { ModelLockedError, withReadCache } from "@rakazo/db";
import { screenLeaseIdForRun } from "../computers/computer-lifecycle.js";
import { isMeetingChat } from "../meetings/meeting-chat.js";
import { assemblyTiming } from "../runs/assembly/assembly-timing.js";
import {
  prepareRunComputer,
  resolveRunCapabilities,
  selectRunTools,
} from "../runs/assembly/run-assembly-capabilities.js";
import { createRunContext } from "../runs/assembly/run-assembly-context.js";
import { loadTurnContext, readThreadHistory } from "../runs/assembly/run-assembly-history.js";
import type { ConnectedRun } from "../runs/assembly/run-assembly-records.js";
import { loadRunRecords, loadSavedTurn } from "../runs/assembly/run-assembly-records.js";
import { loadComputerInstructions } from "../runs/assembly/run-computer-instructions.js";
import { loadDeviceAccess } from "../runs/assembly/run-device-access.js";
import type { RunExecutorServices, RunHold } from "../runs/lifecycle/run-attempt.js";
import { bindRunShutdown } from "../runs/lifecycle/run-attempt.js";

// A tool borrows the active desktop attempt. Only host sync starts it and settles its cards.
function hostConnection(hold: RunHold): ConnectedRun {
  const { run, runId } = hold;
  const runAbortController = new AbortController();
  const toolAbortController = new AbortController();
  hold.abort.controller = runAbortController;
  if (!hold.lease.valid) runAbortController.abort();
  bindRunShutdown(hold, hold.deps.shutdownSignal);
  return {
    runAbortController,
    toolAbortController,
    context: {
      operationId: runId,
      traceId: runId,
      spaceId: run.spaceId,
      userId: run.userId,
      botId: run.botId,
      runId,
      screenLeaseId: screenLeaseIdForRun(null, runId, hold.fence),
      signal: AbortSignal.any([runAbortController.signal, toolAbortController.signal]),
    },
    connectedPlugins: [],
    memoryScope: null,
    semanticMemory: null,
    discoveredPromise: Promise.resolve([]),
    cloudAgentPromise: Promise.resolve([]),
    deferredDiscovery: true,
  };
}

/** Authorize built-ins against current records without opening a model or a connector. */
export function hostToolContext(
  services: RunExecutorServices,
  hold: RunHold,
  identity: { provider: string; id: string },
) {
  return withReadCache(async () => {
    const timing = assemblyTiming();
    const saved = await loadSavedTurn(services, hold);
    const records = await loadRunRecords(services, hold, { saved, timing, toolsOnly: true });
    if (records.modelLocked) throw new ModelLockedError();
    // Access to a bound computer uses the separate, approved host computer protocol.
    records.computerOff = true;
    const connected = hostConnection(hold);
    const thread = await readThreadHistory(hold, { records });
    const turnContext = await loadTurnContext(hold, { records, connected, thread, timing });
    const model = {
      scripted: false,
      runModelProvider: identity.provider,
      runModelId: identity.id,
      credential: null,
      thinkingLevel: null,
      // The profile identifies a fixed, device-owned connection. No model credential crosses it.
      resolved: {
        fixedPersonalConnection: true,
        connectionId: undefined,
        apiKey: undefined,
        callObserver: undefined,
        redact: [],
      },
    };
    const computer = await prepareRunComputer(hold, { records, connected, turnContext, model });
    const capabilities = await resolveRunCapabilities(services, hold, {
      saved,
      records,
      thread,
      model,
      computer,
      deviceAccess: loadDeviceAccess(hold, records, connected),
    });
    const parts = { saved, records, connected, turnContext, capabilities, media: {} };
    const tools = await selectRunTools(services, hold, parts);
    return createRunContext(services, hold, {
      ...parts,
      thread,
      model,
      computer,
      tools,
      computerInstructions: await loadComputerInstructions(hold, {
        records,
        connected,
        computer,
        capabilities,
        tools,
      }),
      meetingChat: isMeetingChat(hold.run, records.thread, records.sourceMessage),
    });
  });
}
