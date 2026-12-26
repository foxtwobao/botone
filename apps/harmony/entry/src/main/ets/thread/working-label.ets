// What a bot's working row says beside its avatar, ported from core's live-activity.ts
// (liveActivityLine, liveMessageComposing) and i18n's chat/working-label.ts (workingFallback) and
// run-error.ts (modelRetryLabel): the newest status line while one shows, else the last tool
// step, else that it is thinking. Pure: it returns the catalog msgid and its values, and the
// caller translates.
import type { LiveMessage } from './thread-snapshot';
import { blockKind, blockText } from './live-blocks';

/** The words of the working row: a catalog msgid and its values, or the server's own text. */
export interface WorkingLabel {
  /** The msgid to translate; '' when the words are the server's own. */
  msgid: string;
  /** The words as they stand, when there is no msgid. */
  text: string;
  values: Record<string, string | number>;
}

const NO_VALUES: Record<string, string | number> = {};

function catalog(msgid: string, values: Record<string, string | number>): WorkingLabel {
  const label: WorkingLabel = { msgid: msgid, text: '', values: values };
  return label;
}

function literal(text: string): WorkingLabel {
  const label: WorkingLabel = { msgid: '', text: text, values: NO_VALUES };
  return label;
}

function textOf(record: Record<string, Object>, key: string): string {
  const value = record[key];
  return typeof value === 'string' ? value as string : '';
}

/**
 * Whether a live message is writing reply text right now: its newest block is the bot's own
 * narration, with no tool waiting to run. Tool status lines don't count.
 */
export function liveMessageComposing(blocks: Record<string, Object>[]): boolean {
  if (blocks.length === 0) {
    return false;
  }
  const tail = blocks[blocks.length - 1];
  if (blockKind(tail) !== 'progress' || tail['activity'] === true) {
    return false;
  }
  const pending = tail['pendingToolNames'];
  if (Array.isArray(pending) && (pending as Object[]).length > 0) {
    return false;
  }
  return blockText(tail).trim().length > 0;
}

/** Whether a message is a row of the open run that is writing reply text (core isComposingProgress). */
export function isComposingProgress(message: LiveMessage): boolean {
  return message.id.startsWith('progress:') && liveMessageComposing(message.blocks);
}

/**
 * The status line to show, if any: the newest live row's own status line, or a retry any live
 * row announces (a retry stays visible across concurrent runs; otherwise only the newest run
 * supplies one).
 */
export function liveActivityLine(messages: LiveMessage[]): Record<string, Object> | null {
  let newest: Record<string, Object> | null = null;
  for (let i = messages.length - 1; i >= 0; i--) {
    const message = messages[i];
    if (!message.id.startsWith('progress:')) {
      continue;
    }
    const tail = message.blocks.length > 0 ? message.blocks[message.blocks.length - 1] : null;
    if (tail !== null && blockKind(tail) === 'progress' && tail['activity'] === true
      && (tail['modelRetry'] === true || tail['quotaRetryAt'] !== undefined)) {
      return tail;
    }
    if (newest === null) {
      newest = tail;
    }
  }
  return newest !== null && blockKind(newest) === 'progress' && newest['activity'] === true
    ? newest : null;
}

/** The retry a status line announces, when it announces one (i18n run-error modelRetryLabel). */
export function modelRetryLabel(activity: Record<string, Object> | null, now: number,
  locale: string): WorkingLabel | null {
  if (activity === null) {
    return null;
  }
  const retryAt = activity['quotaRetryAt'];
  if (typeof retryAt !== 'number') {
    return activity['modelRetry'] === true ? catalog('Retrying the model request…', NO_VALUES) : null;
  }
  const date = new Date(retryAt);
  const today = new Date(now);
  const sameDay = date.getFullYear() === today.getFullYear() && date.getMonth() === today.getMonth()
    && date.getDate() === today.getDate();
  const options: Intl.DateTimeFormatOptions = sameDay
    ? { timeStyle: 'short' } : { dateStyle: 'medium', timeStyle: 'short' };
  const values: Record<string, string | number> = {
    'time': new Intl.DateTimeFormat(locale, options).format(date),
  };
  return catalog('Usage limit reached. Retrying at {time}. Switch models to continue now.', values);
}

/** A tool step's name from its label (core toolNameFromLabel). */
function toolNameFromLabel(label: string): string {
  return label.trim().replace(/\s+/g, '_');
}

/**
 * What the bot is doing when no status line says it: running a routine, else the last tool step
 * it called, else thinking (i18n workingFallback).
 */
export function workingFallback(messages: LiveMessage[], routine: string): WorkingLabel {
  if (routine !== '') {
    const values: Record<string, string | number> = { 'routine': routine };
    return catalog('Running {routine}…', values);
  }
  let live: LiveMessage | null = null;
  for (let i = messages.length - 1; i >= 0 && live === null; i--) {
    if (messages[i].id.startsWith('progress:')) {
      live = messages[i];
    }
  }
  let block: Record<string, Object> | null = null;
  if (live !== null) {
    for (let i = live.blocks.length - 1; i >= 0 && block === null; i--) {
      if (blockKind(live.blocks[i]) !== 'thinking') {
        block = live.blocks[i];
      }
    }
  }
  let step: Record<string, Object> | null = null;
  if (block !== null && blockKind(block) === 'steps') {
    const steps = block['steps'];
    if (Array.isArray(steps) && (steps as Object[]).length > 0) {
      step = (steps as Object[])[(steps as Object[]).length - 1] as Record<string, Object>;
    }
  }
  if (step === null) {
    return catalog('Thinking…', NO_VALUES);
  }
  const name = toolNameFromLabel(textOf(step, 'label')).toLowerCase();
  const count = typeof step['count'] === 'number' ? step['count'] as number : 1;
  if (name === 'web_search') {
    if (count > 1) {
      const values: Record<string, string | number> = { 'count': count };
      return catalog('Web searches · {count}', values);
    }
    return catalog('Last step · Web search', NO_VALUES);
  }
  if (name === 'web_fetch') {
    if (count > 1) {
      const values: Record<string, string | number> = { 'count': count };
      return catalog('Page requests · {count}', values);
    }
    return catalog('Last step · Web page request', NO_VALUES);
  }
  if (name === 'browser_navigate' || name === 'browser_snapshot' || name === 'browser_act') {
    return catalog('Last step · Web browsing', NO_VALUES);
  }
  if (name === 'read_file' || name === 'write_file' || name === 'list_files') {
    return catalog('Last step · Files', NO_VALUES);
  }
  if (name === 'shell' || name === 'user_computer_shell') {
    return catalog('Last step · Command', NO_VALUES);
  }
  return catalog('Putting it together', NO_VALUES);
}

/** The working row's words: a retry or a status line when one shows, else the fallback. */
export function workingLabel(messages: LiveMessage[], routine: string, now: number,
  locale: string): WorkingLabel {
  const activity = liveActivityLine(messages);
  if (activity !== null) {
    const retry = modelRetryLabel(activity, now, locale);
    if (retry !== null) {
      return retry;
    }
    const text = blockText(activity).trim();
    if (text !== '') {
      return literal(text);
    }
  }
  return workingFallback(messages, routine);
}
