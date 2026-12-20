import { expect, it } from "vitest";
import { serializeModelSecret } from "../../models/model-secret.js";
import { resolveRuntimeModel, thinkingLevelFor } from "../../runtime/pi/pi-runtime-models.js";
import type { ExecutorDeps } from "../executor/executor-deps.js";
import { resolvedModelRunFields, resolveModelKey } from "./run-model.js";

it("keeps a model switched off from thinking off, whatever level the run chose", async () => {
  const credential = {
    id: "connection-fixture",
    secretId: "secret-fixture",
    provider: "openai-compatible",
  };
  const secret = serializeModelSecret({
    kind: "openai_compatible",
    apiKey: "fixture-key",
    baseUrl: "https://models.example.com/v1",
    enabledModelIds: ["quiet"],
    models: { quiet: { reasoning: false } },
  });
  const deps = {
    billingEnabled: false,
    prisma: {
      secret: { findFirst: async () => ({ id: credential.secretId, ciphertext: "sealed" }) },
    },
    secretStore: { load: async () => secret },
  } as unknown as ExecutorDeps;
  const key = await resolveModelKey(
    deps,
    "user",
    "space",
    credential,
    credential.provider,
    "quiet",
  );
  const run = resolvedModelRunFields(key, "high");
  const { model } = resolveRuntimeModel({ provider: credential.provider, id: "quiet", ...run });
  expect(run.thinkingLevel).toBe("high");
  expect(thinkingLevelFor(model!, run.thinkingLevel)).toBe("off");
});
