import { tsImport } from "tsx/esm/api";

const { appContract } = await tsImport("@rakazo/contracts/app-contract", import.meta.url);

export function schemaFor(path, kind) {
  const procedure = path.split(".").reduce((current, key) => current?.[key], appContract);
  const schema = procedure?.["~orpc"]?.[`${kind}Schema`];
  if (!schema) throw new Error(`No real ${kind} schema for ${path}`);
  return schema;
}

export const b09aProcedures = [
  "botSections.create",
  "botSections.update",
  "botSections.remove",
  "bots.create",
  "bots.update",
  "bots.reorder",
  "bots.restore",
  "bots.archive",
  "bots.removePreview",
  "bots.remove",
  "groups.create",
  "groups.update",
  "groups.remove",
  "groups.restore",
  "groups.archive",
  "threads.markRead",
  "threads.markUnread",
  "threads.snooze",
  "threads.clear",
  "threads.exportMarkdown",
  "threads.get",
  "threads.send",
  "artifacts.get",
  "threads.messages",
  "search.query",
  "runs.list",
  "spaces.create",
  "spaces.list",
];

for (const path of b09aProcedures) schemaFor(path, "output");
