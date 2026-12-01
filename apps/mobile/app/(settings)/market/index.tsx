import { useLingui } from "@lingui/react/macro";
import { useRouter } from "expo-router";
import { ActivityIndicator, ScrollView, StyleSheet, Text } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";
import { BotMarketIcon } from "../../../components/bots/bot-market-icon";
import { NativeActionButton } from "../../../components/native/native-action-button";
import { SettingsGroup, SettingsRow } from "../../../components/settings/settings-group";
import { errorText } from "../../../lib/api/user-error";
import { marketplaceCategoryLabels } from "../../../lib/bots/bot-market-copy";
import { useSideInsets } from "../../../lib/layout/side-insets";
import { native, useThemedStyles } from "../../../lib/native/native";
import { rpcQuery } from "../../../lib/query/query";
import { useScreenQuery } from "../../../lib/query/screen-query";

const CATEGORIES = ["personal", "engineering", "sales", "operations"] as const;

/** The bot market: browse the published bots and open one to add it. */
export default function BotMarketScreen() {
  const router = useRouter();
  const sideInsets = useSideInsets();
  const styles = useThemedStyles(createStyles);
  const { t } = useLingui();
  const catalog = useScreenQuery(rpcQuery("botMarketplace/catalog", { query: "" }));

  const labels = marketplaceCategoryLabels();
  const entries = catalog.data?.entries ?? [];

  return (
    <SafeAreaView edges={["bottom"]} style={styles.screen}>
      <ScrollView
        style={sideInsets}
        contentContainerStyle={styles.content}
        contentInsetAdjustmentBehavior="automatic"
      >
        {catalog.error && !catalog.data ? (
          <>
            <Text style={styles.secondary}>
              {errorText(catalog.error, t`Could not load the market`)}
            </Text>
            <NativeActionButton
              fill={false}
              label={t`Retry`}
              onPress={() => void catalog.refetch()}
              prominence="secondary"
            />
          </>
        ) : null}
        {catalog.isPending ? (
          <ActivityIndicator color={native.secondaryLabel} accessibilityLabel={t`Loading…`} />
        ) : null}
        {catalog.data && entries.length === 0 ? (
          <Text style={styles.secondary}>{t`No bots on the market yet.`}</Text>
        ) : null}
        {CATEGORIES.filter((category) => entries.some((entry) => entry.category === category)).map(
          (category) => (
            <SettingsGroup key={category} label={labels[category]}>
              {entries
                .filter((entry) => entry.category === category)
                .map((entry) => (
                  <SettingsRow
                    key={entry.slug}
                    accessibilityRole="button"
                    title={entry.name}
                    detail={entry.tagline}
                    value={entry.botId ? t`Added` : undefined}
                    leading={<BotMarketIcon size={36} />}
                    chevron="right"
                    onPress={() =>
                      router.push({ pathname: "/market/detail", params: { slug: entry.slug } })
                    }
                  />
                ))}
            </SettingsGroup>
          ),
        )}
      </ScrollView>
    </SafeAreaView>
  );
}

function createStyles() {
  return StyleSheet.create({
    screen: { flex: 1, backgroundColor: native.groupedPage },
    content: { padding: 16, gap: 14 },
    secondary: { color: native.secondaryLabel, fontSize: 15 },
  });
}
