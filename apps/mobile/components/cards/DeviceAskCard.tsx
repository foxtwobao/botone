import { useLingui } from "@lingui/react/macro";
import { typeScale } from "@rakazo/ui-tokens";
import { Text } from "react-native";
import type { MobileMessage } from "../../lib/api/mobile-types";
import { useMobileTokens } from "../../lib/native/native";
import type { MessageActionProps } from "../thread/message-bubble";
import { ThreadCard } from "./ThreadCard";

export function DeviceAskCard({
  ask,
  actionProps,
}: {
  ask: Extract<MobileMessage["blocks"][number], { kind: "ask" }>;
  actionProps: MessageActionProps;
}) {
  const { t } = useLingui();
  const tokens = useMobileTokens();
  return (
    <ThreadCard surface="card" gap={10}>
      <Text {...actionProps} style={{ color: tokens.foreground, ...typeScale.cardTitle }}>
        {ask.text}
      </Text>
      {ask.detail ? (
        <Text style={{ color: tokens.mutedForeground, ...typeScale.secondary }}>{ask.detail}</Text>
      ) : null}
      <Text style={{ color: tokens.mutedForeground, ...typeScale.caption }}>
        {ask.nativeDelivery === "pending"
          ? t`Reply on the desktop that started this task.`
          : ask.nativeDelivery === "submitted"
            ? t`Sending…`
            : t`No longer active`}
      </Text>
    </ThreadCard>
  );
}
