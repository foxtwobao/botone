import { resolveAccountNavigation } from "@rakazo/core";
import { ActivityIndicator, Alert, Linking, View } from "react-native";
import { useI18n } from "../lib/model-account-i18n";
import { useModelAccount } from "../lib/use-model-account";
import { SettingsGroup, SettingsRow } from "./settings/settings-group";
import { MenuPickerMenu } from "./ui/menu-picker";

export function ModelAccount({
  onChanged,
  required = false,
}: {
  onChanged?: () => void | Promise<void>;
  required?: boolean;
}) {
  const { t } = useI18n();
  const { config, status, balance, error, identityError, busy, act, retry } =
    useModelAccount(onChanged);
  if (!config?.enabled)
    return required && (config || error) ? (
      <SettingsGroup label={t("Model account")}>
        <SettingsRow title={t("Model account unavailable")} />
      </SettingsGroup>
    ) : null;
  const navigation = resolveAccountNavigation(config);
  const serviceName = config.serviceName ?? t("model service");
  const authorizationTitle = config.serviceName
    ? t("Authorize access to {serviceName} models", { serviceName })
    : t("Authorize model service");
  const disclosure = t(
    "After authorization, this app will use your {serviceName} account to call models. Model usage is charged to your {serviceName} account balance.",
    { serviceName },
  );
  const identityUnavailable = status?.linked === false || error === "link_required";
  const setup =
    !status?.connected ||
    Boolean(status.recovery) ||
    identityUnavailable ||
    error === "authorization_required";
  const message =
    identityError ??
    (status?.recovery === "revocation_unknown"
      ? t("Disconnection pending confirmation.")
      : error &&
          error !== "authorization_required" &&
          error !== "result_unknown" &&
          !identityUnavailable
        ? t("Model account unavailable")
        : error === "result_unknown" || status?.recovery === "authorization_unknown"
          ? t("Could not confirm authorization. Try again.")
          : error === "authorization_required" || status?.recovery === "authorization_required"
            ? t("Authorize the model account to continue.")
            : status?.recovery === "authorization_pending"
              ? t("Authorization incomplete.")
              : identityUnavailable
                ? t("Sign in with SSO to use the model account.")
                : error
                  ? t("Model account unavailable")
                  : undefined);

  if (!status)
    return (
      <SettingsGroup
        label={authorizationTitle}
        footer={error ? t("Model account unavailable") : undefined}
      >
        {error ? (
          <SettingsRow title={t("Retry")} onPress={retry} />
        ) : (
          <SettingsRow title={t("Checking authorization…")} trailing={<ActivityIndicator />} />
        )}
      </SettingsGroup>
    );
  return (
    <SettingsGroup
      label={setup ? authorizationTitle : t("Model account")}
      footer={
        setup
          ? [disclosure, message, t("You will return to the app after authorization.")]
              .filter(Boolean)
              .join("\n")
          : message
      }
    >
      {!setup && status?.connected && !message ? <SettingsRow title={t("Connected")} /> : null}
      {identityUnavailable ? (
        <SettingsRow
          title={t("Continue with {name}", { name: "SSO" })}
          disabled={busy}
          prominent
          trailing={busy ? <ActivityIndicator /> : undefined}
          onPress={() => void act("identity")}
        />
      ) : null}
      {!identityUnavailable &&
      status?.recovery !== "revocation_unknown" &&
      (!status?.connected ||
        error === "authorization_required" ||
        status?.recovery === "authorization_required" ||
        status?.recovery) ? (
        <SettingsRow
          title={
            busy
              ? t("Authorizing…")
              : error === "authorization_required" || status?.recovery === "authorization_required"
                ? t("Authorize again")
                : status?.recovery === "authorization_unknown" || error === "result_unknown"
                  ? t("Retry")
                  : status?.recovery === "authorization_pending"
                    ? t("Authorize again")
                    : t("Agree and authorize")
          }
          disabled={busy}
          prominent
          trailing={busy ? <ActivityIndicator /> : undefined}
          onPress={() =>
            void act(status?.recovery === "authorization_unknown" ? "refresh" : "connect")
          }
        />
      ) : null}
      {!setup && status?.connected ? (
        <SettingsRow
          title={t("Refresh models")}
          disabled={busy}
          onPress={() => void act("models")}
        />
      ) : null}
      {status?.recovery === "revocation_unknown" ? (
        <SettingsRow
          title={t("Retry disconnect")}
          destructive
          disabled={busy}
          onPress={() => void act("revoke")}
        />
      ) : null}
      {!setup && status?.connected ? (
        <MenuPickerMenu
          label={t("API protocol")}
          choices={[
            { key: "chat-completions", label: "Chat Completions" },
            { key: "responses", label: "Responses" },
          ]}
          value={status.apiProtocol ?? "chat-completions"}
          disabled={busy}
          onChange={(value) => {
            if (value === "responses" || value === "chat-completions") void act("protocol", value);
          }}
        >
          <View>
            <SettingsRow
              title={t("API protocol")}
              value={status.apiProtocol === "responses" ? "Responses" : "Chat Completions"}
              disabled={busy}
            />
          </View>
        </MenuPickerMenu>
      ) : null}
      {!setup ? (
        <SettingsRow
          title={t("Refresh balance")}
          value={balance}
          disabled={busy}
          onPress={() => void act("refresh")}
        />
      ) : null}
      {!setup && navigation ? (
        <>
          <SettingsRow
            title={t("Home")}
            onPress={() =>
              void Linking.openURL(navigation.homeUrl).catch(() =>
                Alert.alert(t("Could not continue")),
              )
            }
          />
          <SettingsRow
            title={t("Recharge")}
            onPress={() =>
              void Linking.openURL(navigation.rechargeUrl).catch(() =>
                Alert.alert(t("Could not continue")),
              )
            }
          />
        </>
      ) : null}
    </SettingsGroup>
  );
}
