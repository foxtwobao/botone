import type { ComponentProps, ReactNode } from "react";
import { ModelAccountGate } from "./ModelAccountGate";
import { ModelAccountSettings } from "./ModelAccountSettings";

export function ModelSettingsEntry({
  fallback,
  ...props
}: ComponentProps<typeof ModelAccountSettings> & { fallback: ReactNode }) {
  return (
    <ModelAccountGate fallback={fallback}>
      <ModelAccountSettings {...props} />
    </ModelAccountGate>
  );
}
