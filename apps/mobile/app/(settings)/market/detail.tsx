import { ph } from "@lingui/core/macro";
import { useLingui } from "@lingui/react/macro";
import { ChatMarkdown } from "@rakazo/chat-ui/native";
import type { MarketplaceBot } from "@rakazo/contracts";
import { isBotMarketplaceChanged } from "@rakazo/contracts";
import { formatCron, matchConnectedAppCatalog } from "@rakazo/core";
import { cronLabels } from "@rakazo/i18n/cron";
import { useQuery } from "@tanstack/react-query";
import { useLocalSearchParams, useNavigation, useRouter } from "expo-router";
import type { ReactNode } from "react";
import { useState } from "react";
import { ActivityIndicator, Alert, ScrollView, StyleSheet, Text, View } from "react-native";
import { BotMarketIcon } from "../../../components/bots/bot-market-icon";
import { ConnectorIcon } from "../../../components/integrations/connector-icon";
import { SkillSymbol } from "../../../components/integrations/skill-symbol";
import { NativeActionButton } from "../../../components/native/native-action-button";
import { NativeSymbol } from "../../../components/native/native-symbol";
import { SettingsGroup, SettingsRow } from "../../../components/settings/settings-group";
import { errorText } from "../../../lib/api/user-error";
import { marketplaceCategoryLabels } from "../../../lib/bots/bot-market-copy";
import { useUiLocale } from "../../../lib/i18n/i18n";
import { useSideInsets } from "../../../lib/layout/side-insets";
import {
  native,
  useMobileTokens,
  useResolvedAppearance,
  useThemedStyles,
} from "../../../lib/native/native";
import { queryClient, rpcQuery, useSave } from "../../../lib/query/query";
import { addToSearchInbox, searchInboxSession } from "../../../lib/search/search-inbox";
import { openFromSettingsSheet } from "../../../lib/settings/settings-sheet";

/** One market bot: what it does, what it adds, and the apps it works with. */
export default function BotMarketDetailScreen() {
  const { slug } = useLocalSearchParams<{ slug?: string }>();
  const sideInsets = useSideInsets();
  const styles = useThemedStyles(createStyles);
  const tokens = useMobileTokens();
  const { t } = useLingui();
  const listing = useQuery(rpcQuery("botMarketplace/get", { slug: slug ?? "" }), queryClient);

  return (
    <ScrollView
      style={[styles.screen, sideInsets]}
      contentContainerStyle={styles.content}
      contentInsetAdjustmentBehavior="automatic"
    >
      {listing.data?.listing ? (
        <ListingDetail
          listing={listing.data.listing}
          botId={listing.data.botId}
          installedVersion={listing.data.installedVersion}
          onChanged={() => void listing.refetch()}
        />
      ) : listing.isPending ? (
        <ActivityIndicator color={tokens.mutedForeground} accessibilityLabel={t`Loading…`} />
      ) : listing.isError ? (
        <>
          <Text style={styles.secondary}>
            {errorText(listing.error, t`Could not load the bot`)}
          </Text>
          <NativeActionButton
            fill={false}
            label={t`Retry`}
            onPress={() => void listing.refetch()}
            prominence="secondary"
          />
        </>
      ) : (
        <Text style={styles.secondary}>{t`This bot is no longer on the market.`}</Text>
      )}
    </ScrollView>
  );
}

function ListingDetail({
  listing,
  botId,
  installedVersion,
  onChanged,
}: {
  listing: MarketplaceBot;
  botId: string | null;
  installedVersion: number | null;
  onChanged: () => void;
}) {
  const router = useRouter();
  const navigation = useNavigation();
  const styles = useThemedStyles(createStyles);
  const tokens = useMobileTokens();
  const colorScheme = useResolvedAppearance();
  const { t } = useLingui();
  const locale = useUiLocale();
  const outdated =
    Boolean(botId) && installedVersion !== null && installedVersion < listing.version;
  const catalog = useQuery(
    { ...rpcQuery("connections/catalog", {}), enabled: listing.apps.length > 0 },
    queryClient,
  );
  // An app the catalog does not know still shows, as its slug, so "Works with" never hides
  // a connection the bot asks for; a failed catalog read shows the slugs instead of nothing.
  // A connected entry wins when the catalog aggregates several providers for one app.
  const apps = listing.apps.map((app) => {
    const entry = matchConnectedAppCatalog(catalog.data ?? [], app);
    return entry ?? { slug: app, name: app, logo: null, connected: false, noAuth: false };
  });
  const labels = cronLabels(locale);
  const categoryLabels = marketplaceCategoryLabels();
  // The configuration web previews in a Disclosure: what installs, folded away until asked.
  const [expanded, setExpanded] = useState<string | null>(null);
  const configRows: {
    key: string;
    title: string;
    detail: string;
    body: string;
    icon: ReactNode;
  }[] = [
    {
      key: "instructions",
      title: t`Instructions`,
      detail: listing.name,
      body: listing.instructions,
      icon: <NativeSymbol ios="text.alignleft" android="reader-outline" size={16} />,
    },
    ...listing.skills.map((skill) => ({
      key: `skill:${skill.name}`,
      title: skill.name,
      detail: skill.description,
      body: skill.body,
      icon: <SkillSymbol size={16} />,
    })),
    ...listing.routines.map((routine, index) => ({
      key: `routine:${index}`,
      title: routine.name,
      detail: t`${ph({ schedule: routine.crons.map((cron) => formatCron(cron, labels)).join(", ") })}, paused until you turn it on`,
      body: routine.prompt,
      icon: <NativeSymbol ios="clock" android="time-outline" size={16} />,
    })),
  ];

  function openBot(bot: Pick<MarketplaceBot, "id" | "name">) {
    // The chat is not a settings page, so it opens on the root stack once the sheet closes.
    openFromSettingsSheet(router, {
      pathname: "/thread",
      params: { botId: bot.id, name: bot.name },
    });
  }

  const add = useSave({
    save: async ({ existingId }: { existingId: string | null }, send) =>
      existingId
        ? queryClient.fetchQuery({ ...rpcQuery("bots/get", { botId: existingId }), staleTime: 0 })
        : (
            await send("botMarketplace/install", {
              slug: listing.id,
              version: listing.version,
              name: listing.name,
            })
          ).bot,
    onSaved: (bot) => {
      // An answer that lands once the screen is covered doesn't open its bot from elsewhere.
      if (!navigation.isFocused()) return;
      addToSearchInbox({ kind: "bot", bot }, searchInboxSession());
      openBot(bot);
    },
    onFailed: (cause, { existingId }) => {
      if (!navigation.isFocused()) return;
      if (existingId) Alert.alert(t`Could not load bot`, errorText(cause, t`Try again.`));
      else if (isBotMarketplaceChanged(cause)) {
        Alert.alert(t`This bot was just updated. Check it again.`);
        onChanged();
      } else Alert.alert(t`Could not add the bot`, errorText(cause, t`Try again.`));
    },
  });

  return (
    <>
      <View style={styles.header}>
        <BotMarketIcon size={56} />
        <View style={styles.grow}>
          <Text accessibilityRole="header" style={styles.name}>
            {listing.name}
          </Text>
          <Text style={styles.secondary}>{categoryLabels[listing.category]}</Text>
          <Text style={styles.secondary}>{t`${listing.author.name}, ${listing.license}`}</Text>
        </View>
      </View>
      {outdated ? (
        <View accessible style={styles.outdated}>
          <Text style={styles.name}>{t`A newer version of this bot is available.`}</Text>
          {listing.versionNote ? <Text style={styles.secondary}>{listing.versionNote}</Text> : null}
        </View>
      ) : null}
      <Text style={styles.body}>{listing.description}</Text>
      <SettingsGroup label={t`What you get`}>
        {listing.outcomes.map((outcome) => (
          <SettingsRow key={outcome} title={outcome} />
        ))}
      </SettingsGroup>
      <NativeActionButton
        label={botId ? t`Open` : t`Add bot`}
        busy={add.pending}
        onPress={() => add.run({ existingId: botId })}
      />
      <View style={styles.sample}>
        <ChatMarkdown palette={tokens} colorScheme={colorScheme}>
          {listing.sample}
        </ChatMarkdown>
      </View>
      <Text style={styles.caption}>{t`Demo data, not your real content.`}</Text>
      <SettingsGroup label={t`Configuration`}>
        {configRows.flatMap((row) => {
          const open = expanded === row.key;
          return [
            <SettingsRow
              key={row.key}
              accessibilityRole="button"
              accessibilityState={{ expanded: open }}
              title={row.title}
              detail={row.detail}
              leading={row.icon}
              chevron={open ? "down" : "right"}
              onPress={() => setExpanded(open ? null : row.key)}
            />,
            ...(open
              ? [
                  <View key={`${row.key}:body`} style={styles.expandedBody}>
                    <ChatMarkdown palette={tokens} colorScheme={colorScheme}>
                      {row.body}
                    </ChatMarkdown>
                  </View>,
                ]
              : []),
          ];
        })}
      </SettingsGroup>
      {apps.length ? (
        <SettingsGroup label={t`Works with`}>
          {apps.map((app) => (
            <SettingsRow
              key={app.slug}
              title={app.name}
              leading={<ConnectorIcon name={app.name} logo={app.logo} size={28} />}
              trailing={
                app.connected ? (
                  <View accessible accessibilityLabel={t`Connected`}>
                    <NativeSymbol
                      ios="checkmark.circle.fill"
                      android="checkmark-circle"
                      size={18}
                      color={tokens.success}
                    />
                  </View>
                ) : null
              }
            />
          ))}
        </SettingsGroup>
      ) : null}
    </>
  );
}

function createStyles() {
  return StyleSheet.create({
    screen: { flex: 1, backgroundColor: native.groupedPage },
    content: { padding: 20, gap: 20 },
    header: { flexDirection: "row", alignItems: "center", gap: 14 },
    grow: { flex: 1, gap: 2, minWidth: 0 },
    name: { color: native.label, fontSize: 22, fontWeight: "600" },
    secondary: { color: native.secondaryLabel, fontSize: 15 },
    body: { color: native.label, fontSize: 15 },
    caption: { color: native.secondaryLabel, fontSize: 13, marginTop: -12 },
    outdated: {
      paddingHorizontal: 16,
      paddingVertical: 12,
      borderRadius: 16,
      borderCurve: "continuous",
      backgroundColor: native.groupedCell,
      gap: 4,
    },
    sample: {
      paddingHorizontal: 16,
      paddingVertical: 12,
      borderRadius: 16,
      borderCurve: "continuous",
      backgroundColor: native.groupedCell,
    },
    expandedBody: { paddingHorizontal: 16, paddingBottom: 14, paddingTop: 10 },
  });
}
