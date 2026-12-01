import { View } from "react-native";
import { native } from "../../lib/native/native";
import { NativeSymbol } from "../native/native-symbol";

/** The bot market's mark in a rounded tile, as web's market icon is. */
export function BotMarketIcon({ size = 32 }: { size?: number }) {
  return (
    <View
      accessibilityElementsHidden
      importantForAccessibility="no-hide-descendants"
      style={{
        width: size,
        height: size,
        borderRadius: size * 0.3,
        borderCurve: "continuous",
        backgroundColor: native.fillPressed,
        alignItems: "center",
        justifyContent: "center",
      }}
    >
      <NativeSymbol
        ios="square.grid.3x1.folder.badge.plus"
        android={{ material: "storefront-outline" }}
        size={Math.round(size * 0.5)}
        color={native.label}
      />
    </View>
  );
}
