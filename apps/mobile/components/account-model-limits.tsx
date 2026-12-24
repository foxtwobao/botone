import { useAccountModelLimits } from "@rakazo/chat-ui/account-model-limits";
import type { ModelCredential, ThinkingLevel } from "@rakazo/contracts";
import {
  DEFAULT_MODEL_CONTEXT_WINDOW,
  DEFAULT_MODEL_MAX_TOKENS,
  MAX_MODEL_CONTEXT_WINDOW,
  MAX_MODEL_MAX_TOKENS,
} from "@rakazo/contracts";
import { thinkingLevelLabel } from "@rakazo/i18n/thinking-level";
import { modelAccountClient } from "../lib/model-account-client";
import { useI18n } from "../lib/model-account-i18n";
import { queryClient } from "../lib/query/query";
import { LimitField } from "./models/model-connection-fields";
import { NativeActionButton } from "./native/native-action-button";
import { SettingsGroup } from "./settings/settings-group";
import { MenuPicker } from "./ui/menu-picker";

export function AccountModelLimits({
  credential,
  refresh,
}: {
  credential: ModelCredential;
  refresh: () => Promise<void>;
}) {
  const { t } = useI18n();
  const { canReset, draft, limits, models, save, selectModel, selected, setDraft, thinkingLevels } =
    useAccountModelLimits({ client: modelAccountClient(), credential, queryClient, refresh });
  if (!models.length) return null;
  return (
    <SettingsGroup
      footer={
        draft && !limits
          ? t("Enter positive whole numbers. Output must be below the context limit.")
          : save.isError
            ? t("Could not save model settings")
            : undefined
      }
    >
      <MenuPicker
        label={t("Model options")}
        placeholder={t("Choose a model")}
        choices={models.map(({ id }) => ({ key: id, label: id }))}
        value={selected?.id ?? ""}
        disabled={save.isPending}
        onChange={selectModel}
      />
      {selected && draft ? (
        <>
          <LimitField
            label={t("Context limit")}
            placeholder={String(DEFAULT_MODEL_CONTEXT_WINDOW)}
            value={draft.context}
            onChangeText={(context) => setDraft({ ...draft, context })}
            busy={save.isPending}
            maxLength={String(MAX_MODEL_CONTEXT_WINDOW).length}
          />
          <LimitField
            label={t("Maximum output tokens")}
            placeholder={String(DEFAULT_MODEL_MAX_TOKENS)}
            value={draft.output}
            onChangeText={(output) => setDraft({ ...draft, output })}
            busy={save.isPending}
            maxLength={String(MAX_MODEL_MAX_TOKENS).length}
          />
          <MenuPicker
            label={t("Thinking")}
            choices={[
              { key: "", label: t("Default") },
              ...thinkingLevels.map((level) => ({
                key: level,
                label: thinkingLevelLabel(level),
              })),
            ]}
            value={draft.thinkingLevel ?? ""}
            disabled={save.isPending}
            onChange={(level) =>
              setDraft({ ...draft, thinkingLevel: (level || null) as ThinkingLevel | null })
            }
          />
          <NativeActionButton
            label={t("Save")}
            disabled={!limits}
            busy={save.isPending}
            onPress={() => save.mutate(false)}
          />
          {canReset ? (
            <NativeActionButton
              label={t("Restore defaults")}
              prominence="quiet"
              disabled={save.isPending}
              onPress={() => save.mutate(true)}
            />
          ) : null}
        </>
      ) : null}
    </SettingsGroup>
  );
}
