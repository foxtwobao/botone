import { MAX_ENABLED_MODEL_IDS } from "@rakazo/contracts";
import { cancelResponseBody, deadlineSignal, readBoundedJsonResponse } from "@rakazo/core";
import { z } from "zod";

/** The endpoint is pinned by deployment configuration; never accept a client URL here. */
export async function probeModelAccountModels(
  baseUrl: string,
  apiKey: string,
  transport: typeof fetch = fetch,
  parent?: AbortSignal,
) {
  const signal = deadlineSignal(5_000, parent);
  let end = baseUrl.length;
  while (end > 0 && baseUrl[end - 1] === "/") end--;
  const response = await transport(`${baseUrl.slice(0, end)}/models`, {
    headers: { authorization: `Bearer ${apiKey}` },
    redirect: "error",
    signal,
  });
  if (!response.ok) {
    cancelResponseBody(response);
    return { status: response.status, models: [] as string[] };
  }
  const result = z
    .object({
      data: z.array(z.object({ id: z.string().trim().min(1).max(256) })).max(MAX_ENABLED_MODEL_IDS),
    })
    .parse(await readBoundedJsonResponse(response, 2 * 1024 * 1024, signal));
  return { status: response.status, models: [...new Set(result.data.map((model) => model.id))] };
}

export async function discoverModelAccountModels(
  baseUrl: string,
  apiKey: string,
  transport?: typeof fetch,
) {
  const { status, models } = await probeModelAccountModels(baseUrl, apiKey, transport);
  if (status < 200 || status >= 300) throw new Error("Model catalog unavailable");
  return models;
}
