import type { RemovedGroupView } from '../../contract/decode-bots';
import { t } from '../../i18n/i18n';
import { currentSessionGeneration, currentSpaceSelectionGeneration } from '../../net/session';
import { botDeletionRevision, isBotDeletionPending, pendingBotDeletions } from '../../stores/bot-deletion-registry';
import { appearance } from '../../uikit/theme';
import { spacesMayShareGroups } from '../archived/archived-rules';
import type { BotManagementStore } from './bot-management-store';

function groupWarning(groups: RemovedGroupView[] | null): string {
  if (groups === null) {
    return t('Groups left with fewer than two active bots are deleted too, including their messages, files, and pages.');
  }
  if (groups.length === 0) return '';
  const names = groups.map((group: RemovedGroupView): string => group.name).join(', ');
  return groups.length === 1
    ? t('The group {names} will be deleted too, including its messages, files, and pages.', { 'names': names })
    : t('The groups {names} will be deleted too, including their messages, files, and pages.', { 'names': names });
}

type ShowConfirmation = (dialog: AlertDialogParamWithOptions) => void;

function chooseMemories(show: ShowConfirmation, name: string, groups: RemovedGroupView[] | null): Promise<boolean | null> {
  const warning = groupWarning(groups);
  const detail = t('Its conversation, files, and routines will be permanently deleted. What should happen to its memories?');
  return new Promise<boolean | null>((resolve: (choice: boolean | null) => void): void => {
    show({
      title: t('Delete {name}?', { 'name': name }),
      message: warning ? `${warning}\n\n${detail}` : detail,
      autoCancel: true,
      cancel: (): void => { resolve(null); },
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => { resolve(null); } },
        { value: t('Keep memories'), fontColor: appearance.tokens().destructive, action: (): void => { resolve(false); } },
        { value: t('Delete memories too'), fontColor: appearance.tokens().destructive, action: (): void => { resolve(true); } },
      ],
    });
  });
}

/** One preview/dialog per page. The account-wide registry owns the request once confirmed. */
export class BotDeleteConfirmation {
  private showing: string = '';

  async confirmDeleteBot(store: BotManagementStore, botId: string, name: string, current: () => boolean,
    show: ShowConfirmation): Promise<string[] | null> {
    const session = currentSessionGeneration();
    const selection = currentSpaceSelectionGeneration();
    const claim = `${session}:${selection}`;
    const active = (): boolean => current() && currentSessionGeneration() === session
      && currentSpaceSelectionGeneration() === selection && !store.pending && !isBotDeletionPending(botId);
    if (this.showing === claim || !active()) return null;
    this.showing = claim;
    // Another removal can change which groups survive while the alert is on screen.
    const revision = botDeletionRevision(store.spaceId);
    const overlap = pendingBotDeletions().some((entry): boolean => spacesMayShareGroups(entry.spaceId, store.spaceId));
    let choice: boolean | null = null;
    try {
      const groups = await store.removalPreview(botId);
      if (!active()) return null;
      const preview = overlap || revision !== botDeletionRevision(store.spaceId) ? null : groups;
      choice = await chooseMemories(show, name, preview);
      if (choice !== null && preview !== null && revision !== botDeletionRevision(store.spaceId) && active()) {
        choice = await chooseMemories(show, name, null);
      }
    } finally {
      // A stale preview may finish after the next Space has opened its own confirmation.
      if (this.showing === claim) this.showing = '';
    }
    if (choice === null || !active()) return null;
    return await store.removeBot(botId, choice);
  }
}
