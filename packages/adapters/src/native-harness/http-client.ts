import type {
  AdapterContext,
  ComputerExecutionProvider,
  ComputerRef,
  NativeExecutionControl,
  NativeExecutionStart,
} from "@rakazo/adapter-kit";
import { ExecutionServiceProfileSchema } from "@rakazo/contracts";
import { cancelResponseBody, deadlineSignal, readBoundedJsonResponse } from "@rakazo/core";
import { executionSnapshotSchema } from "@rakazo/native-runtime/wire";
import { z } from "zod";

const executionServiceDescriptionSchema = z.object({
  id: z.string().uuid(),
  profiles: z.array(ExecutionServiceProfileSchema).max(1000),
});

export class SupervisorExecution implements ComputerExecutionProvider {
  private readonly endpoint: string;
  private readonly headers: Record<string, string>;

  constructor(
    url: string,
    headers: Record<string, string>,
    { id: computerId, providerRef }: ComputerRef,
    { spaceId, userId }: AdapterContext,
    private identity?: string,
  ) {
    const base = new URL(url);
    if (base.username || base.password || base.search || base.hash || base.pathname !== "/")
      throw new Error("Invalid execution service address");
    if (base.protocol !== "https:" && base.protocol !== "http:")
      throw new Error("Invalid execution service protocol");
    this.endpoint = `${base.origin}/computers/${encodeURIComponent(providerRef)}/execution`;
    this.headers = {
      ...headers,
      "content-type": "application/json",
      "x-execution-scope": Buffer.from(JSON.stringify({ spaceId, userId, computerId })).toString(
        "base64url",
      ),
    };
  }

  private async call(route: string, body?: unknown, signal?: AbortSignal) {
    const deadline = deadlineSignal(15_000, signal);
    const result = await fetch(this.endpoint + route, {
      method: body === undefined ? "GET" : "POST",
      headers: { ...this.headers, "x-execution-service-id": this.identity ?? "" },
      body: JSON.stringify(body),
      redirect: "error",
      signal: deadline,
    });
    if (!result.ok) {
      cancelResponseBody(result);
      throw new Error("execution_service_rejected");
    }
    return readBoundedJsonResponse(result, 5 * 1024 * 1024, deadline);
  }

  async describe(signal?: AbortSignal) {
    const description = executionServiceDescriptionSchema.parse(
      await this.call("/describe", undefined, signal),
    );
    if (this.identity && description.id !== this.identity)
      throw new Error("execution_identity_changed");
    this.identity ??= description.id;
    return description;
  }
  async toolResult(
    request: NativeExecutionControl & { requestId: string; result: string },
    signal?: AbortSignal,
  ) {
    return z.enum(["delivered", "expired"]).parse(await this.call("/tool-result", request, signal));
  }
  async stop(
    request: { runId: string; scope: NativeExecutionStart["scope"]; fence: number },
    signal?: AbortSignal,
  ) {
    z.object({ stopped: z.literal(true) }).parse(await this.call("/stop", request, signal));
  }
  async start(request: NativeExecutionStart, signal?: AbortSignal) {
    return executionSnapshotSchema.parse(await this.call("/start", request, signal));
  }
  async attach(
    request: NativeExecutionControl & { after: number; leaseExpiresAt: string },
    signal?: AbortSignal,
  ) {
    return executionSnapshotSchema.parse(await this.call("/attach", request, signal));
  }
  async respond(
    request: NativeExecutionControl & { requestId: string; answer: string },
    signal?: AbortSignal,
  ) {
    return z.enum(["delivered", "expired"]).parse(await this.call("/respond", request, signal));
  }
  async cancel(request: NativeExecutionControl, signal?: AbortSignal) {
    z.object({ stopped: z.literal(true) }).parse(await this.call("/cancel", request, signal));
  }
  async steer(
    request: NativeExecutionControl & { id: string; text: string },
    signal?: AbortSignal,
  ) {
    return z.enum(["accepted", "unsupported"]).parse(await this.call("/steer", request, signal));
  }
}
