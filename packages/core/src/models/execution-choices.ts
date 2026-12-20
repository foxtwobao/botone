import type { BotExecutionConfiguration, ExecutionConnectionView } from "@rakazo/contracts";

function profileKey({ connectionId, profileId, revision }: BotExecutionConfiguration) {
  return JSON.stringify([connectionId, profileId, revision]);
}

/** A saved revision stays unavailable until the user selects a replacement. */
export function executionProfileChoices(
  connections: readonly ExecutionConnectionView[],
  saved: BotExecutionConfiguration | null | undefined,
) {
  const counts = new Map<string, number>();
  const ready = connections.flatMap((connection) =>
    connection.profiles
      .filter((profile) => profile.status === "ready")
      .map((profile) => {
        counts.set(profile.label, (counts.get(profile.label) ?? 0) + 1);
        return { connection, profile };
      }),
  );
  const options = ready.map(({ connection, profile }) => {
    const configuration = {
      connectionId: connection.id,
      profileId: profile.id,
      revision: profile.revision,
      model: null,
    };
    return {
      key: profileKey(configuration),
      label:
        counts.get(profile.label)! > 1 ? `${connection.label} / ${profile.label}` : profile.label,
      profile,
      configuration,
    };
  });
  const value = saved ? profileKey(saved) : "";
  return {
    options,
    value,
    profile: options.find((option) => option.key === value)?.profile,
    needsRetry: connections.some(
      (connection) =>
        !connection.online || connection.profiles.some((profile) => profile.status !== "ready"),
    ),
  };
}

export function executionModelChoices(
  profile: Pick<ExecutionConnectionView["profiles"][number], "models" | "defaultModel"> | undefined,
  selected: string | null | undefined,
  defaultLabel: string,
  unavailableLabel?: string,
) {
  const defaultModel = profile?.defaultModel;
  const models = new Map((profile?.models ?? []).map((model) => [model.id, model.label]));
  for (const model of [defaultModel, selected]) {
    if (model && !models.has(model)) models.set(model, unavailableLabel ?? model);
  }
  return [
    {
      key: "",
      label: defaultModel ? `${defaultLabel} (${models.get(defaultModel)})` : defaultLabel,
    },
    ...[...models].map(([key, label]) => ({ key, label })),
  ];
}
