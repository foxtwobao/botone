import type { Messages } from "@lingui/core";
import { brandTemplate } from "@rakazo/core/product-messages";

// These links lead to Rakazo's own store listing and paid support. Harmony uses the
// English source as the key, while Lingui uses its compiled message ID.
const upstreamLinks = new Set(["Rate Rakazo", "TkbS3b", "Support Rakazo", "h3_MpU"]);

export function productMessage(id: string, text: string) {
  return upstreamLinks.has(id) || text.includes("support@rakazo.com") ? text : brandTemplate(text);
}

// Lingui stores literal text and argument instructions separately. Only copy messages
// that change, leaving shared imports and values supplied at render time untouched.
export function productMessages(messages: Messages): Messages {
  const result = { ...messages };
  for (const [id, message] of Object.entries(messages)) {
    if (typeof message === "string") {
      result[id] = productMessage(id, message);
    } else if (message.some((token) => typeof token === "string" && token.includes("Rakazo"))) {
      result[id] = message.map((token) =>
        typeof token === "string" ? productMessage(id, token) : token,
      );
    }
  }
  return result;
}
