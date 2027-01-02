import { MAX_ENABLED_MODEL_IDS } from "@rakazo/contracts";
import { cancelResponseBody, deadlineSignal, readBoundedJsonResponse } from "@rakazo/core";
import { z } from "zod";

/** The endpoint is pinned by deployment configuration; never accept a client URL here. */
export async function discoverModelAccountModels(
  baseUrl: string,
  apiKey: string,
  transport: typeof fetch = fetch,
) {
  const signal = deadlineSignal(5_000);
  let end = baseUrl.length;
  while (end > 0 && baseUrl[end - 1] === "/") end--;
  const response = await transport(`${baseUrl.slice(0, end)}/models`, {
    headers: { authorization: `Bearer ${apiKey}` },
    redirect: "error",
    signal,
  });
  if (!response.ok) {
    cancelResponseBody(response);
    throw new Error("Model catalog unavailable");
  }
  const result = z
    .object({
      data: z.array(z.object({ id: z.string().trim().min(1).max(256) })).max(MAX_ENABLED_MODEL_IDS),
    })
    .parse(await readBoundedJsonResponse(response, 2 * 1024 * 1024, signal));
  return [...new Set(result.data.map((model) => model.id))];
}
