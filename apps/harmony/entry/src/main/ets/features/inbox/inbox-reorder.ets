import type { BotView } from '../../contract/decode';
import type { InboxSpaceView, ReorderMove } from './inbox-organization';

function snoozed(bot: BotView, now: number): boolean {
  return bot.snoozedUntil !== null && Date.parse(bot.snoozedUntil) > now;
}

/** Adjacent Reorder-mode move: visible slots change, hidden/snoozed bots keep their slots. */
export function moveBotWithinSpace(space: InboxSpaceView, botId: string, direction: number, now: number): ReorderMove | null {
  const bot = space.bots.find((entry: BotView): boolean => entry.id === botId);
  if (!bot || direction === 0 || snoozed(bot, now)) return null;
  const active = space.bots.filter((entry: BotView): boolean => !snoozed(entry, now));
  const known = new Set<string>(space.botSections.map((section): string => section.id));
  const ordered: BotView[] = active.filter((entry: BotView): boolean => entry.pinned);
  for (const section of space.botSections) {
    ordered.push(...active.filter((entry: BotView): boolean => !entry.pinned && entry.sectionId === section.id));
  }
  ordered.push(...active.filter((entry: BotView): boolean =>
    !entry.pinned && (entry.sectionId === null || entry.sectionId === undefined || !known.has(entry.sectionId))));
  const from = ordered.findIndex((entry: BotView): boolean => entry.id === botId);
  const to = from + direction;
  if (from < 0 || to < 0 || to >= ordered.length) return null;
  const target = ordered[to];
  if (bot.pinned !== target.pinned) return null;
  const targetSection = target.sectionId ?? null;
  if (bot.canEdit === false && !bot.pinned && targetSection !== (bot.sectionId ?? null)) return null;
  const next = [...ordered];
  next.splice(from, 1);
  next.splice(to, 0, bot);
  const sectionId = bot.pinned ? (bot.sectionId ?? null) : targetSection;
  const sectionChanged = !bot.pinned && sectionId !== (bot.sectionId ?? null);
  let visible = 0;
  const botIds = space.bots.map((entry: BotView): string => {
    if (snoozed(entry, now)) return entry.id;
    const replacement = next[visible];
    visible += 1;
    return replacement.id;
  });
  const expectedBotIds = space.bots.map((entry: BotView): string => entry.id);
  if (!sectionChanged && botIds.every((id: string, index: number): boolean => id === expectedBotIds[index])) return null;
  return { botIds, expectedBotIds, sectionId, sectionChanged };
}
