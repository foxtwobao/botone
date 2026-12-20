import type {
  ModelAccountConfig,
  ModelAccountErrorCode,
  ModelAccountStatus,
} from "@rakazo/contracts";
import { modelAccountErrorCodeSchema } from "@rakazo/contracts";
import { ModelAccountClientError, modelAccountSetupStatus } from "@rakazo/core";
import { bestEffort } from "@rakazo/logging/best-effort";
import { useFocusEffect, useLocalSearchParams } from "expo-router";
import { useCallback, useRef, useState } from "react";
import { errorText } from "./api/user-error";
import { continueWithSso } from "./auth/sso";
import { modelAccountClient as client } from "./model-account-client";
import { useI18n } from "./model-account-i18n";
import { subscribeAppState } from "./platform/app-foreground";

/** The model account's live state and actions, without the native rows that present them. */
export function useModelAccount(onChanged?: () => void | Promise<void>) {
  const { t } = useI18n();
  const { modelAccountError } = useLocalSearchParams<{ modelAccountError?: string }>();
  const [rejected, setRejected] = useState(modelAccountError === "authorization_required");
  const [config, setConfig] = useState<ModelAccountConfig>();
  const [status, setStatus] = useState<ModelAccountStatus>();
  const [balance, setBalance] = useState<string>();
  const [error, setError] = useState<ModelAccountErrorCode>();
  const [identityError, setIdentityError] = useState<string>();
  const [busy, setBusy] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const actionAbort = useRef<AbortController | null>(null);
  const refresh = useCallback(
    async (api: ReturnType<typeof client>, signal?: AbortSignal, includeBalance = true) => {
      const latest = await api.status(signal);
      if (signal?.aborted) return;
      setStatus(latest);
      if (latest.linked) setIdentityError(undefined);
      if (latest.recovery !== "authorization_unknown" && latest.recovery !== "revocation_unknown")
        setError((previous) => (previous === "result_unknown" ? undefined : previous));
      if (latest.linked === false || !latest.connected || latest.recovery) {
        setBalance(undefined);
        return;
      }
      if (!includeBalance) return;
      try {
        const funds = await api.balance(signal);
        if (!signal?.aborted) setBalance(`${funds.amount} ${funds.unit}`);
      } catch {
        if (!signal?.aborted) setBalance(t("Balance unavailable"));
      }
    },
    [t],
  );
  useFocusEffect(
    useCallback(() => {
      const abort = new AbortController();
      setBusy(false);
      setConfig(undefined);
      setStatus(undefined);
      setBalance(undefined);
      setIdentityError(undefined);
      setError(undefined);
      const api = client();
      const update = () => {
        void api
          .config(abort.signal)
          .then(async (value) => {
            if (abort.signal.aborted) return;
            setConfig(value);
            if (value.enabled) await refresh(api, abort.signal);
          })
          .catch((cause) => {
            if (!abort.signal.aborted)
              setError(cause instanceof ModelAccountClientError ? cause.code : "unavailable");
          });
      };
      update();
      const unsubscribe = subscribeAppState((state) => {
        if (state === "active") update();
      });
      return () => {
        abort.abort();
        actionAbort.current?.abort();
        unsubscribe();
      };
    }, [refresh, attempt]),
  );
  const act = async (
    kind: "connect" | "revoke" | "refresh" | "models" | "protocol" | "identity",
    protocol?: "chat-completions" | "responses",
  ) => {
    const abort = new AbortController();
    actionAbort.current = abort;
    setBusy(true);
    if (kind === "connect") setRejected(true);
    setError(undefined);
    setIdentityError(undefined);
    const api = client();
    try {
      if (kind === "identity") {
        if (!(await continueWithSso("link"))) return;
      } else if (kind === "protocol" && protocol) await api.settings(protocol, abort.signal);
      else if (kind === "models") await api.refreshModels(abort.signal);
      else if (kind === "revoke") await api.revoke(abort.signal);
      else if (kind !== "refresh") {
        const result = await api.connect(undefined, abort.signal);
        abort.signal.throwIfAborted();
        if (result.url) {
          const { openAuthSessionAsync } = await import("expo-web-browser");
          abort.signal.throwIfAborted();
          const authorization = await openAuthSessionAsync(
            result.url,
            "rakazo://model-authorization",
          );
          if (authorization.type !== "success") {
            setError("authorization_required");
            return;
          }
          const code = modelAccountErrorCodeSchema.safeParse(
            new URL(authorization.url).searchParams.get("error"),
          );
          if (code.success) throw new ModelAccountClientError(code.data);
        }
      }
      abort.signal.throwIfAborted();
      await refresh(api, abort.signal, kind === "refresh");
      if (kind === "connect" || kind === "refresh") setRejected(false);
      await onChanged?.();
    } catch (cause) {
      if (abort.signal.aborted) return;
      if (kind === "identity") setIdentityError(errorText(cause, t("Could not continue")));
      setError(cause instanceof ModelAccountClientError ? cause.code : "unavailable");
      await bestEffort(
        "refresh the model account after a failed action",
        refresh(api, abort.signal),
      );
    } finally {
      if (!abort.signal.aborted) setBusy(false);
      if (actionAbort.current === abort) actionAbort.current = null;
    }
  };
  return {
    config,
    status: modelAccountSetupStatus(status, rejected),
    balance,
    error,
    identityError,
    busy,
    act,
    retry: () => setAttempt((value) => value + 1),
  };
}
