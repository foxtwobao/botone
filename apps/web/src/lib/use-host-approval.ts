import { useEffect, useState } from "react";
import { desktopBridge } from "./platform/desktop";

// The desktop keeps the grant in its main process. Never infer ownership from a saved profile.
export function useHostApproval(runId?: string | null) {
  const [owned, setOwned] = useState<string>();
  const bridge = runId ? desktopBridge()?.harness : undefined;
  useEffect(() => {
    if (!runId || !bridge?.ownsRun) return;
    let active = true;
    void bridge.ownsRun({ runId }).then(
      (owns) => {
        if (active) setOwned(owns ? runId : undefined);
      },
      () => {
        if (active) setOwned(undefined);
      },
    );
    return () => {
      active = false;
    };
  }, [bridge, runId]);
  return Boolean(runId && bridge && owned === runId);
}
