import { toast } from "@rakazo/ui-web";
import type { ComponentProps } from "react";
import { useEffect, useState } from "react";
import { useHostExecutionSettings } from "../../../components/use-host-execution-settings";
import { desktopBridge } from "../../../lib/platform/desktop";
import { useSave } from "../../../lib/query/query";
import { errorText } from "../../../lib/query/user-error";
import { ChatModelPicker } from "../chat/chat-model-picker";
import { isApplePlatform } from "../shell-shortcuts";
import {
  ModelFallbackButton as BuiltInFallback,
  ComposerModelPicker as BuiltInPicker,
} from "./composer-model-picker";

type Props = ComponentProps<typeof BuiltInPicker>;

export function ComposerModelPicker(props: Props) {
  return desktopBridge()?.harness ? (
    <DeviceModelPicker key={props.bot.id} {...props} />
  ) : (
    <BuiltInPicker {...props} />
  );
}

function DeviceModelPicker(props: Props) {
  const { bot, disabled, onKeysChange } = props;
  const [expanded, setExpanded] = useState(false);
  const open = props.open ?? expanded;
  const local = useHostExecutionSettings(bot.id, open ? "selected" : "none", bot.ownerId);
  const { selected, model } = local;
  const change = useSave({
    save: async (key: string) => {
      if (selected) await local.select(selected.profileId, undefined, key || null);
    },
    onFailed: (error) => toast.error(errorText(error)),
  });
  const busy = disabled || !local.own || change.pending;
  useEffect(() => {
    if (!selected || !local.resolved || busy) return;
    onKeysChange?.({ canOpen: () => true, stepThinking: () => false });
    return () => onKeysChange?.(null);
  }, [selected, local.resolved, busy, onKeysChange]);
  if (!local.resolved) return null;
  if (!model) return <BuiltInPicker {...props} />;
  return (
    <ChatModelPicker
      compact
      choices={model.choices}
      value={model.value}
      selectedLabel={model.label}
      disabled={busy}
      open={open && !local.loading}
      onOpenChange={(next) => {
        setExpanded(next);
        props.onOpenChange?.(next);
      }}
      keyShortcuts={isApplePlatform() ? "Meta+Shift+M" : "Control+Shift+M"}
      onChange={(key) => {
        if (!busy && key !== model.value && model.choices.some((choice) => choice.key === key))
          change.run(key);
      }}
    />
  );
}

export function ModelFallbackButton(props: ComponentProps<typeof BuiltInFallback>) {
  const target = useHostExecutionSettings(props.bot.id, "none", props.bot.ownerId);
  return target.resolved && !target.selected ? (
    <BuiltInFallback {...props} />
  ) : (
    (props.fallback ?? null)
  );
}
