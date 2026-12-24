import { Trans, useLingui } from "@lingui/react/macro";
import { useAccountModelLimits } from "@rakazo/chat-ui/account-model-limits";
import type { ModelCredential } from "@rakazo/contracts";
import { DEFAULT_MODEL_CONTEXT_WINDOW, DEFAULT_MODEL_MAX_TOKENS } from "@rakazo/contracts";
import { createModelAccountClient } from "@rakazo/core";
import { thinkingLevelLabel } from "@rakazo/i18n/thinking-level";
import {
  Button,
  ModelSettingsFields,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@rakazo/ui-web";

export function AccountModelLimits({
  credential,
  refresh,
}: {
  credential: ModelCredential;
  refresh: () => Promise<void>;
}) {
  const { t } = useLingui();
  const { canReset, draft, limits, models, save, selectModel, selected, setDraft, thinkingLevels } =
    useAccountModelLimits({ client: createModelAccountClient(), credential, refresh });
  if (!models.length) return null;
  return (
    <div className="grid gap-3">
      <Select value={selected?.id ?? null} disabled={save.isPending} onValueChange={selectModel}>
        <SelectTrigger aria-label={t`Model options`}>
          <SelectValue placeholder={t`Model options`} />
        </SelectTrigger>
        <SelectContent>
          {models.map(({ id }) => (
            <SelectItem key={id} value={id}>
              {id}
            </SelectItem>
          ))}
        </SelectContent>
      </Select>
      {selected && draft ? (
        <>
          <ModelSettingsFields
            disabled={save.isPending}
            contextWindow={draft.context}
            contextWindowLabel={t`Context limit`}
            contextWindowPlaceholder={String(DEFAULT_MODEL_CONTEXT_WINDOW)}
            onContextWindowChange={(context) => setDraft({ ...draft, context })}
            maxTokens={draft.output}
            maxTokensLabel={t`Maximum output tokens`}
            maxTokensPlaceholder={String(DEFAULT_MODEL_MAX_TOKENS)}
            onMaxTokensChange={(output) => setDraft({ ...draft, output })}
            capabilities
            thinkingLevel={draft.thinkingLevel ?? "default"}
            thinkingLevels={[
              { value: "default", label: t`Default` },
              ...thinkingLevels.map((level) => ({
                value: level,
                label: thinkingLevelLabel(level),
              })),
            ]}
            onThinkingLevelChange={(thinkingLevel) =>
              setDraft({
                ...draft,
                thinkingLevel: thinkingLevel === "default" ? null : thinkingLevel,
              })
            }
            thinkingLabel={t`Thinking`}
          />
          {!limits ? (
            <p role="alert">
              <Trans>Enter positive whole numbers. Output must be below the context limit.</Trans>
            </p>
          ) : null}
          {save.isError ? (
            <p role="alert">
              <Trans>Could not save model settings</Trans>
            </p>
          ) : null}
          <div className="flex gap-2">
            <Button disabled={!limits || save.isPending} onClick={() => save.mutate(false)}>
              <Trans>Save</Trans>
            </Button>
            {canReset ? (
              <Button variant="ghost" disabled={save.isPending} onClick={() => save.mutate(true)}>
                <Trans>Restore defaults</Trans>
              </Button>
            ) : null}
          </div>
        </>
      ) : null}
    </div>
  );
}
