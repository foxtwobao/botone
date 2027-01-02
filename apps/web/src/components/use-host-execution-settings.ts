import { useLingui } from "@lingui/react/macro";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { desktopBridge } from "../lib/platform/desktop";
import { useQueryUserId, useSpaceQueries } from "../lib/query/query";

/** A chat reads only its saved target. Opening the model picker discovers that target's models. */
export function useHostExecutionSettings(
  botId: string,
  discover: "all" | "selected" | "none",
  ownerId?: string,
) {
  const { t } = useLingui();
  const bridge = desktopBridge()?.harness;
  const cache = useQueryClient();
  const queries = useSpaceQueries();
  const userId = useQueryUserId();
  const own = !ownerId || ownerId === userId;
  const me = useQuery({ ...queries.me.queryOptions({}), enabled: Boolean(bridge) });
  const spaceId = me.data?.spaceId;
  const selection = useQuery({
    queryKey: ["device-agent", userId, spaceId, botId],
    queryFn: () => bridge!.selection({ spaceId: spaceId!, botId }),
    enabled: Boolean(bridge && spaceId),
    retry: false,
  });
  const device = bridge ? selection.data : null;
  const profiles = useQuery({
    queryKey: ["device-agents", userId, spaceId],
    queryFn: () => bridge!.profiles({ spaceId: spaceId! }),
    enabled: Boolean(
      bridge && spaceId && own && (discover === "all" || (discover === "selected" && device)),
    ),
    retry: false,
  });
  const resolved = !bridge || (device !== undefined && !selection.error);
  const available = own && bridge && !profiles.error ? profiles.data : undefined;
  const profile = available?.find(
    ({ id, status }) => id === device?.profileId && status === "ready",
  );
  const value = device?.model ?? "";
  const choices = profile
    ? [
        { key: "", label: t`Default` },
        ...(profile.models ?? []).map(({ id, label }) => ({ key: id, label })),
      ]
    : [];
  const label = choices.find((choice) => choice.key === value)?.label;
  return {
    own,
    resolved,
    profiles: available ?? [],
    selected: device,
    model: device && {
      value,
      choices,
      unavailable: !!available && !label,
      label: profiles.isLoading
        ? t`Loading…`
        : !available && own && !profiles.error
          ? value
            ? t`Agent`
            : t`Default`
          : (label ?? t`Unavailable`),
    },
    loading: (own && profiles.isLoading) || !resolved,
    error: bridge && (me.error ?? selection.error ?? (own && profiles.error)),
    async retry() {
      if (!spaceId || me.error) await me.refetch();
      else if (bridge) await Promise.all([profiles.refetch(), selection.refetch()]);
    },
    async select(
      profileId: string | null,
      target?: "workspace" | "computer",
      model?: string | null,
    ) {
      if (!bridge || !spaceId) return;
      const next = await bridge.configure({
        botId,
        spaceId,
        profileId,
        ...(target ? { target } : {}),
        ...(model !== undefined ? { model } : {}),
      });
      cache.setQueryData(["device-agent", userId, spaceId, botId], next);
    },
  };
}
