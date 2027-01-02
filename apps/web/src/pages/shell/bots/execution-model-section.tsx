import type { ComponentProps } from "react";
import { ExecutionSettings } from "../../../components/ExecutionSettings";
import { desktopBridge } from "../../../lib/platform/desktop";
import { ChatModelPicker } from "../chat/chat-model-picker";
import { ModelRow } from "./bot-settings-sections";

export function ExecutionModelSection({
  botId,
  ownerId,
  expanded,
  ...props
}: ComponentProps<typeof ModelRow> & { botId: string; ownerId?: string; expanded: boolean }) {
  if (!desktopBridge()?.harness) return <ModelRow {...props} />;
  return (
    <ExecutionSettings
      key={botId}
      botId={botId}
      ownerId={ownerId}
      expanded={expanded}
      locked={props.locked !== undefined}
    >
      {(model, resolved) =>
        model && props.locked === undefined ? (
          <div ref={props.containerRef}>
            <ChatModelPicker
              id={`${props.ids}-model`}
              choices={model.choices}
              value={model.value}
              selectedLabel={model.label}
              onChange={model.onChange}
              disabled={props.disabled || model.disabled}
            />
          </div>
        ) : (
          <ModelRow
            {...props}
            {...(resolved ? {} : { choices: [], thinkingOptions: [], connectProviders: [] })}
          />
        )
      }
    </ExecutionSettings>
  );
}
