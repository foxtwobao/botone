import { useQuery } from "@tanstack/react-query";
import { useLocalSearchParams, useSegments } from "expo-router";
import { errorText } from "./api/user-error";
import { modelAccountConfigQuery } from "./model-account-client";
import { useI18n } from "./model-account-i18n";
import { modelConnectionRequest } from "./models/model-connection-request";
import { queryClient } from "./query/query";

export type ModelAccountRouteGuard =
  | { kind: "children" }
  | { kind: "loading" }
  | { kind: "failed"; message: string; retry: () => void }
  | { kind: "redirect"; href: { pathname: string; params: { spaceId?: string } } };

/** The old model routes stay blocked until the account policy is known; account-only deployments
 * open the account screen in the Space the old route was opened for. */
export function useModelAccountRouteGuard(): ModelAccountRouteGuard {
  const segments = useSegments();
  const params = useLocalSearchParams<{ spaceId?: string; requestId?: string }>();
  const request = params.requestId ? modelConnectionRequest(params.requestId) : undefined;
  const spaceId =
    params.spaceId ?? (request?.target.scope === "space" ? request.target.spaceId : undefined);
  const guarded = ["models", "model-connection"].includes(segments[segments.length - 1] ?? "");
  const policy = useQuery({ ...modelAccountConfigQuery(), enabled: guarded }, queryClient);
  const { t } = useI18n();
  if (!guarded) return { kind: "children" };
  if (policy.error && !policy.data)
    return {
      kind: "failed",
      message: errorText(policy.error, t("Could not load model settings")),
      retry: () => void policy.refetch(),
    };
  if (!policy.data) return { kind: "loading" };
  if (policy.data.modelAccountOnly)
    return {
      kind: "redirect",
      href: { pathname: "/model-account", params: spaceId ? { spaceId } : {} },
    };
  return { kind: "children" };
}
