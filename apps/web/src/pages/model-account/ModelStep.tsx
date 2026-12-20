import type { ComponentProps } from "react";
import { ModelAccountOnboarding } from "../../components/ModelAccountOnboarding";
import { ModelStep as ProviderStep } from "../onboarding/model-step";
import { ModelAccountGate } from "./ModelAccountGate";

export function ModelStep({
  onReady,
  ...props
}: ComponentProps<typeof ProviderStep> & { onReady: () => void }) {
  return (
    <ModelAccountGate fallback={<ProviderStep {...props} />} retry>
      <ModelAccountOnboarding enabled onReady={onReady} />
    </ModelAccountGate>
  );
}
