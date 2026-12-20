/** Only substitute in display templates, before interpolating user names, URLs and other values. */
export function brandTemplate(text: string) {
  return text.replaceAll("Rakazo", "BotONE");
}

export function brandCatalog(messages: Readonly<Record<string, string>>) {
  return Object.fromEntries(
    Object.entries(messages).map(([id, text]) => [
      id,
      id.includes("Rakazo") ? brandTemplate(text) : text,
    ]),
  );
}
