import { I18nProvider } from "@lingui/react";
import type { MessageBlock, ThinkingLevel } from "@rakazo/contracts";
import { QueryClientProvider } from "@tanstack/react-query";
import { useId, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { AskCard } from "../../src/components/messages/AskCard";
import { bootstrapI18n, i18n } from "../../src/lib/locale/i18n";
import { queryClient } from "../../src/lib/query/query";
import { ExecutionModelSection } from "../../src/pages/shell/bots/execution-model-section";
import "../../src/styles.css";

const parameters = new URLSearchParams(location.search);
const originalFetch = window.fetch.bind(window);
window.fetch = async (input, init) => {
  const url = new URL(input instanceof Request ? input.url : String(input), location.origin);
  if (url.pathname === "/rpc/me")
    return Response.json({ json: { userId: "fixture-user", spaceId: "fixture-space" } });
  return originalFetch(input, init);
};

function Approval() {
  const initial = parameters.get("state");
  const [delivery, setDelivery] = useState<"pending" | "submitted" | "delivered" | "expired">(
    initial === "submitted" || initial === "delivered" || initial === "expired"
      ? initial
      : "pending",
  );
  const block: Extract<MessageBlock, { kind: "ask" }> = {
    kind: "ask",
    text: "Attach file?",
    detail: "report.txt",
    input: "text",
    actions: [
      { id: "allow", label: "Allow once" },
      { id: "deny", label: "Deny" },
    ],
    nativeRequestId: "fixture-request",
    nativeKind: "permission",
    nativeDelivery: delivery,
    status: delivery === "delivered" || delivery === "expired" ? "answered" : "pending",
    ...(delivery !== "pending" ? { answer: "allow" } : {}),
  };
  return (
    <AskCard
      runId="fixture-run"
      block={block}
      canAnswer={delivery === "pending"}
      canDismiss={false}
      onAnswer={async () => setDelivery("submitted")}
      onDismiss={async () => undefined}
    />
  );
}

function Settings() {
  const ids = useId();
  const containerRef = useRef<HTMLDivElement>(null);
  const [value, setValue] = useState("");
  return (
    <ExecutionModelSection
      botId="fixture-bot"
      expanded
      ids={ids}
      containerRef={containerRef}
      choices={[{ key: "", label: "Space default" }]}
      value={value}
      onModelChange={setValue}
      thinkingOptions={[]}
      thinkingLevel={"medium" satisfies ThinkingLevel}
      onThinkingLevelChange={() => {}}
    />
  );
}

void bootstrapI18n("en").then(() =>
  createRoot(document.getElementById("root")!).render(
    <I18nProvider i18n={i18n}>
      <QueryClientProvider client={queryClient}>
        <main className="mx-auto max-w-xl space-y-5 p-6">
          {parameters.get("screen") === "settings" ? <Settings /> : <Approval />}
        </main>
      </QueryClientProvider>
    </I18nProvider>,
  ),
);
