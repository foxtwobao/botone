import type { Messages } from "@lingui/core";
import { setupI18n } from "@lingui/core";
import { msg } from "@lingui/core/macro";
import { expect, it } from "vitest";
import { productMessage, productMessages } from "./product-messages";

it("brands translated literals without changing catalog keys, substitutions or the source catalog", () => {
  const source: Messages = {
    welcome: ["Welcome to Rakazo, ", ["name"]],
    survey: "Rakazoを何で知りましたか？",
    technical: "rakazo-shared and bot- are reserved for Rakazo.",
  };
  const en = productMessages(source);
  const i18n = setupI18n({ locale: "en", messages: { en } });
  expect(i18n._("welcome", { name: "Rakazo Team" })).toBe("Welcome to BotONE, Rakazo Team");
  expect(en.survey).toBe("BotONEを何で知りましたか？");
  expect(en.technical).toBe("rakazo-shared and bot- are reserved for BotONE.");
  expect(source.welcome).toEqual(["Welcome to Rakazo, ", ["name"]]);
});

it("keeps the upstream store and support destinations identifiable in both catalog formats", () => {
  for (const link of [msg`Rate Rakazo`, msg`Support Rakazo`]) {
    for (const id of [link.id, link.message!]) {
      expect(productMessage(id, "Rakazo を応援")).toBe("Rakazo を応援");
    }
  }
  expect(productMessage("help", "Rakazo — support@rakazo.com")).toBe("Rakazo — support@rakazo.com");
});
