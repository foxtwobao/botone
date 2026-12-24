import type { ModelCredential, ThinkingLevel } from "@rakazo/contracts";
import type { createModelAccountClient } from "@rakazo/core";
import {
  accountModelThinkingLevel,
  connectionModels,
  credentialModelSettings,
  modelSettingsThinkingLevels,
  parseAccountModelLimits,
} from "@rakazo/core";
import type { QueryClient } from "@tanstack/react-query";
import { useMutation } from "@tanstack/react-query";
import { useState } from "react";

export function useAccountModelLimits({
  client,
  credential,
  refresh,
  queryClient,
}: {
  client: ReturnType<typeof createModelAccountClient>;
  credential: ModelCredential;
  refresh: () => Promise<void>;
  queryClient?: QueryClient;
}) {
  const models = connectionModels(credential, []);
  const [draft, setDraft] = useState<{
    id: string;
    context: string;
    output: string;
    /** The level the model thinks at when nobody picks one; null follows the connection. */
    thinkingLevel: ThinkingLevel | null;
    initialThinkingLevel: ThinkingLevel | null;
  }>();
  const limits =
    draft &&
    parseAccountModelLimits(
      draft.context,
      draft.output,
      draft.thinkingLevel === draft.initialThinkingLevel ? undefined : draft.thinkingLevel,
    );
  const save = useMutation(
    {
      mutationFn: async (reset: boolean) => {
        if (draft && (reset || limits))
          // Servers that predate the level refuse its key; a null switch clears the level on both.
          await client.saveLimits(
            credential.id,
            draft.id,
            limits && !reset ? limits : { reasoning: null },
          );
      },
      onSuccess: async () => {
        setDraft(undefined);
        await refresh();
      },
    },
    queryClient,
  );
  const selected = models.find((model) => model.id === draft?.id);
  const selectModel = (id: string | null) => {
    if (!id) return;
    const model = models.find((item) => item.id === id);
    if (!model) return;
    const settings = credentialModelSettings(credential, model.id);
    const thinkingLevel = accountModelThinkingLevel(model.settings, credential, model.id) ?? null;
    save.reset();
    setDraft({
      id,
      context: settings.contextWindow?.toString() ?? "",
      output: settings.maxTokens?.toString() ?? "",
      thinkingLevel,
      initialThinkingLevel: thinkingLevel,
    });
  };
  const canReset = Boolean(
    selected?.settings?.contextWindow ||
      selected?.settings?.maxTokens ||
      selected?.settings?.reasoning !== undefined ||
      selected?.settings?.thinkingLevel !== undefined,
  );
  return {
    canReset,
    draft,
    limits,
    models,
    save,
    selectModel,
    selected,
    setDraft,
    thinkingLevels: modelSettingsThinkingLevels(credential, undefined),
  };
}
