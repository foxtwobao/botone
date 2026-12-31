import { formatFileSize } from '../../../thread/attachments';
import { currentLocale, t } from '../../../i18n/i18n';
import type { PlanItem, ResolvedGroup, SkippedItem } from './grok-core.generated';
import { disabledItem } from './agent-import-selection';

export function skipReason(item: SkippedItem, source: string): string {
  switch (item.reason) {
    case 'runtime': return t('Not used by Rakazo');
    case 'invalid_skill': return t('Not a valid skill');
    case 'builtin': return t('Built-in');
    case 'unsupported': return item.blockedByOrganization ? t('Blocked by your organization') : t('Not supported in Rakazo');
    case 'connected': return t('Already connected');
    case 'invalid_file': return t('Could not read these files');
    case 'reconnect': return t('Connect it again');
    case 'contains_key': return t('Looks like it contains a key');
    case 'default': return source === 'hermes' ? t('Default from Hermes') : t('Default from OpenClaw');
    default: return t('Excluded');
  }
}

export function importFailure(reason: string, fallback: string): string {
  switch (reason) {
    case 'selection_mismatch': return t('These files or choices no longer match. Choose the files again.');
    case 'cannot_run_here': return t('Something you chose cannot work here. Untick it and try again.');
    case 'model_needs_key': return t('Connect this model\'s provider first.');
    case 'instructions_too_long': return t('Instructions are too long. Untick some files.');
    case 'import_reused': return t('This import was already used. Choose the files again.');
    case 'name_just_taken': return t('Something with the same name was just added. Try again.');
    case 'key_unverified': return t('An imported API key could not be checked. Try again.');
    case 'key_check_failed': return t('An imported API key could not be used. Untick it and try again.');
    case 'name_required': return t('This bot has no name. Review it to give it one.');
    case 'workspace_file_blocked': return t('A selected workspace file cannot be imported. Untick it and try again.');
    case 'group_too_few_members': return t('Needs at least 2 imported bots.');
    case 'group_too_many_members': return t('Groups can have at most 10 bots.');
    case 'not_export': return t('That isn\'t a Grok Bot export. Choose the .zip or paste the Bot\'s whole reply.');
    case 'cut_off': return t('The reply looks cut off. Ask the Bot for the rest, then paste both.');
    case 'too_large': return t('This export is too large to import.');
    case 'newer_version': return t('This export is newer than Rakazo can read. Update Rakazo and try again.');
    case 'archive_large': return t('These files are too large to import.');
    case 'unreadable': return t('This backup could not be read.');
    default: return fallback;
  }
}

export function itemTitle(item: PlanItem): string {
  if (!item.name || item.name === item.title) return item.title;
  return t('{title}, saved as {savedAs}', { 'title': item.title, 'savedAs': item.name });
}

export function itemDetail(item: PlanItem, routine: boolean): string {
  if (disabledItem(item)) return t('Not supported in Rakazo');
  if (item.containsKey) return t('Looks like it contains a key');
  if (routine) return t('Paused until you turn it on');
  if (item.size === undefined) return item.description ?? '';
  return formatFileSize(item.size, currentLocale());
}

export function groupNote(group: ResolvedGroup): string {
  const notes: string[] = [];
  if (group.status === 'too_few_members') notes.push(t('Needs at least 2 imported bots.'));
  if (group.status === 'too_many_members') notes.push(t('Groups can have at most 10 bots.'));
  const omitted = group.notImportedNames.concat(group.missingMembers, group.ambiguousMembers);
  if (omitted.length > 0) {
    const names = omitted.map((name: string): string =>
      /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(name) ? t('Grok Bot') : name);
    notes.push(t('Without {names}', { 'names': names.join(', ') }));
  }
  return notes.join('\n');
}
