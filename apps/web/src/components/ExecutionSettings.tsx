import { Trans, useLingui } from "@lingui/react/macro";
import type { DesktopHostProfile } from "@rakazo/contracts";
import { Button, Field, NativeSelect, NativeSelectOption } from "@rakazo/ui-web";
import type { ReactNode } from "react";
import { useId } from "react";
import { useSave } from "../lib/query/query";
import { errorText } from "../lib/query/user-error";
import { HostExecutionTarget } from "./HostExecutionTarget";
import { Notice } from "./Notice";
import { useHostExecutionSettings } from "./use-host-execution-settings";

type AgentModel = {
  choices: { key: string; label: string }[];
  value: string;
  label?: string;
  disabled: boolean;
  onChange: (key: string) => void;
};

export function ExecutionSettings({
  botId,
  ownerId,
  locked = false,
  expanded = true,
  children,
}: {
  botId: string;
  ownerId?: string;
  locked?: boolean;
  expanded?: boolean;
  children: (model: AgentModel | null, resolved: boolean) => ReactNode;
}) {
  const { t } = useLingui();
  const ids = useId();
  const discover = expanded && !locked;
  const local = useHostExecutionSettings(botId, discover ? "all" : "none", ownerId);
  const profiles = locked ? [] : local.profiles;
  const { selected: device, model } = local;
  const needsRetry =
    local.error ||
    model?.unavailable ||
    profiles.some((profile) => profile.status !== "ready" || profile.modelsUnavailable);
  const profileStatus = (status: DesktopHostProfile["status"]) =>
    status === "missing"
      ? t`Not installed`
      : status === "unsupported"
        ? t`Unsupported version`
        : t`Sign in required`;
  const change = useSave({
    save: (input: {
      profileId: string | null;
      target?: "workspace" | "computer";
      model?: string | null;
    }) => local.select(input.profileId, input.target, input.model),
  });
  const busy = change.pending || local.loading;
  const error = change.error ? errorText(change.error) : undefined;
  if (!local.own && device) {
    return (
      <div className="space-y-2">
        <Field orientation="horizontal" className="min-h-12 justify-between gap-3">
          <span id={ids}>
            <Trans>Agent</Trans>
            <span className="block text-label text-muted-foreground">
              <Trans>This device</Trans>
            </span>
          </span>
          <Button
            variant="outline"
            size="sm"
            aria-describedby={ids}
            disabled={busy}
            onClick={() => change.run({ profileId: null })}
          >
            <Trans>Reset</Trans>
          </Button>
        </Field>
        {error ? <Notice tone="error">{error}</Notice> : null}
      </div>
    );
  }
  return (
    <>
      {local.own && (profiles.length || device || local.error) ? (
        <div className="space-y-2">
          <div className="flex items-center justify-between">
            <label className="text-label font-medium text-muted-foreground" htmlFor={ids}>
              <Trans>Agent</Trans>
            </label>
            {!locked && needsRetry ? (
              <Button
                variant="ghost"
                size="sm"
                disabled={local.loading && local.resolved}
                onClick={() => void local.retry()}
              >
                <Trans>Retry</Trans>
              </Button>
            ) : null}
          </div>
          <NativeSelect
            className="w-full"
            id={ids}
            value={device?.profileId ?? ""}
            disabled={busy}
            onChange={(event) => change.run({ profileId: event.target.value || null })}
          >
            <NativeSelectOption value="">
              <Trans>Built-in</Trans>
            </NativeSelectOption>
            {device && !profiles.some(({ id }) => id === device.profileId) ? (
              <NativeSelectOption value={device.profileId} disabled>
                <Trans>Unavailable</Trans>
              </NativeSelectOption>
            ) : null}
            {profiles.map((profile) => (
              <NativeSelectOption
                key={profile.id}
                value={profile.id}
                disabled={profile.status !== "ready"}
              >
                {profile.label}
                {profile.status !== "ready" ? ` · ${profileStatus(profile.status)}` : ""}
              </NativeSelectOption>
            ))}
          </NativeSelect>
          {device && !locked ? (
            <HostExecutionTarget
              selection={device}
              busy={busy}
              onChange={(target) => change.run({ profileId: device.profileId, target })}
            />
          ) : null}
          {error || local.error ? (
            <Notice tone="error">{error ?? errorText(local.error)}</Notice>
          ) : null}
        </div>
      ) : null}
      <fieldset disabled={busy} className="min-w-0">
        {children(
          device && model
            ? {
                ...model,
                disabled: busy || !model.choices.length,
                onChange: (key) => {
                  if (
                    busy ||
                    key === model.value ||
                    !model.choices.some((choice) => choice.key === key)
                  )
                    return;
                  change.run({ profileId: device.profileId, model: key || null });
                },
              }
            : null,
          local.resolved,
        )}
      </fieldset>
    </>
  );
}
