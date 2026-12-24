// Live-message block folding, ported from packages/core/src/messages/events.ts
// (reduceLiveMessageBlocks and its text/step helpers): a reset drops streamed text and keeps the
// steps, pending tools flush at a sentence boundary, otherwise the tail progress block grows.
// Blocks are raw JSON records; the render layer decodes them.

export function blockText(block: Record<string, Object>): string {
  const text = block['text'];
  return typeof text === 'string' ? text as string : '';
}

export function blockKind(block: Record<string, Object>): string {
  const kind = block['kind'];
  return typeof kind === 'string' ? kind as string : '';
}

// ---------------------------------------------------------------- live blocks (core events.ts)

const SENTENCE_END = /[.!?]["'”’)\]]*\s*$/;

/** True once text ends at a sentence boundary (or is empty) — safe to flush mid-clause never. */
export function endsSentence(text: string): boolean {
  return text.trim() === '' || SENTENCE_END.test(text);
}

export function progressMessageText(payload: Record<string, Object>, previousText: string): string {
  const delta = payload['delta'];
  if (typeof delta === 'string') {
    return previousText + (delta as string);
  }
  const text = payload['text'];
  return text === null || text === undefined ? '' : String(text);
}

export function humanizeToolName(name: string): string {
  const spaced = name.replace(/_/g, ' ').trim();
  if (!spaced) {
    return name;
  }
  const lower = spaced.toLowerCase();
  return lower.charAt(0).toUpperCase() + lower.slice(1);
}

/** The steps of a steps block as the records they are, so a fold keeps every field a step carries. */
function readSteps(block: Record<string, Object>): Record<string, Object>[] {
  const raw = block['steps'];
  if (!Array.isArray(raw)) {
    return [];
  }
  const steps: Record<string, Object>[] = [];
  for (const item of raw as Object[]) {
    if (item !== null && typeof item === 'object' && !Array.isArray(item)) {
      steps.push(item as Record<string, Object>);
    }
  }
  return steps;
}

function stepsBlock(steps: Record<string, Object>[]): Record<string, Object> {
  const block: Record<string, Object> = {};
  block['kind'] = 'steps';
  block['steps'] = steps;
  return block;
}

/** A tool call as a step on the list; the same tool again counts up on its last step (core pushStep). */
function appendToolStep(steps: Record<string, Object>[], toolName: string): Record<string, Object>[] {
  const label = humanizeToolName(toolName);
  const last = steps.length > 0 ? steps[steps.length - 1] : null;
  if (last !== null && last['label'] === label) {
    const merged: Record<string, Object> = {};
    for (const key of Object.keys(last)) {
      merged[key] = last[key];
    }
    const count = last['count'];
    merged['count'] = (typeof count === 'number' ? count as number : 0) + 1;
    return [...steps.slice(0, -1), merged];
  }
  const first: Record<string, Object> = {};
  first['label'] = label;
  first['count'] = 1;
  return [...steps, first];
}

function appendTextSegment(segments: Record<string, Object>[], text: string): Record<string, Object>[] {
  if (!text) {
    return [...segments];
  }
  const last = segments.length > 0 ? segments[segments.length - 1] : null;
  if (last !== null && blockKind(last) === 'text') {
    const merged: Record<string, Object> = {};
    merged['kind'] = 'text';
    merged['text'] = blockText(last) + text;
    return [...segments.slice(0, -1), merged];
  }
  const block: Record<string, Object> = {};
  block['kind'] = 'text';
  block['text'] = text;
  return [...segments, block];
}

function appendToolCallSegment(segments: Record<string, Object>[], toolName: string): Record<string, Object>[] {
  const last = segments.length > 0 ? segments[segments.length - 1] : null;
  const priorSteps = last !== null && blockKind(last) === 'steps' ? readSteps(last) : [];
  const steps = appendToolStep(priorSteps, toolName);
  if (last !== null && blockKind(last) === 'steps') {
    return [...segments.slice(0, -1), stepsBlock(steps)];
  }
  return [...segments, stepsBlock(steps)];
}

function pendingNames(block: Record<string, Object> | null): string[] {
  if (block === null || blockKind(block) !== 'progress') {
    return [];
  }
  const raw = block['pendingToolNames'];
  if (!Array.isArray(raw)) {
    return [];
  }
  const names: string[] = [];
  for (const item of raw as Object[]) {
    if (typeof item === 'string') {
      names.push(item as string);
    }
  }
  return names;
}

function lastOf(blocks: Record<string, Object>[]): Record<string, Object> | null {
  return blocks.length > 0 ? blocks[blocks.length - 1] : null;
}

/**
 * Fold one progress delta or tool call into the live message's blocks (core
 * reduceLiveMessageBlocks): thinking deltas grow a thinking block; an activity status is its own
 * line that never replaces the reply text under it; a reset drops streamed text and keeps the
 * steps; pending tools flush at a sentence boundary; otherwise the tail progress block grows.
 */
export function reduceLiveMessageBlocks(current: Record<string, Object>[],
  kind: 'progress' | 'tool', payload: Record<string, Object>, toolName: string): Record<string, Object>[] {
  let blocks = [...current];
  // A status may sit above a sentence still being written. Resume that sentence on
  // the next update, keeping its shown flag and any steps waiting for punctuation.
  const status = lastOf(blocks);
  const overlay = status !== null && blockKind(status) === 'progress' && status['activity'] === true
    ? blocks.pop() ?? null : null;
  const last = lastOf(blocks);
  const tail = last !== null && blockKind(last) === 'progress' ? blocks.pop() ?? null : null;
  if (kind === 'progress' && typeof payload['thinkingDelta'] === 'string') {
    const delta = payload['thinkingDelta'] as string;
    if (delta) {
      const prior = lastOf(blocks);
      const priorThinking = prior !== null && blockKind(prior) === 'thinking' ? prior : null;
      if (priorThinking !== null) {
        blocks.pop();
      }
      const thinking: Record<string, Object> = {};
      thinking['kind'] = 'thinking';
      thinking['text'] = (priorThinking !== null ? blockText(priorThinking) : '') + delta;
      blocks.push(thinking);
    }
    if (tail !== null) {
      blocks.push(tail);
    }
    if (overlay !== null) {
      blocks.push(overlay);
    }
    return blocks;
  }

  // A reset discards narration but releases any tools waiting on it.
  const reset = kind === 'progress' && payload['reset'] === true;
  if (reset) {
    blocks = blocks.filter((block: Record<string, Object>): boolean =>
      blockKind(block) !== 'text' && blockKind(block) !== 'progress');
    if (tail !== null) {
      for (const name of pendingNames(tail)) {
        blocks = appendToolCallSegment(blocks, name);
      }
    }
  }
  // A live status is a standalone line. It never includes or replaces earlier reply text.
  if (kind === 'progress' && payload['activity'] === true && !reset) {
    const waiting = tail !== null ? pendingNames(tail) : [];
    if (tail !== null && tail['activity'] !== true && (waiting.length === 0 || !endsSentence(blockText(tail)))) {
      blocks.push(tail);
    } else {
      if (tail !== null && tail['activity'] !== true) {
        blocks = appendTextSegment(blocks, blockText(tail));
      }
      for (const name of waiting) {
        blocks = appendToolCallSegment(blocks, name);
      }
    }
    const text = progressMessageText(payload, '');
    if (text) {
      const activity: Record<string, Object> = {};
      activity['kind'] = 'progress';
      activity['text'] = text;
      activity['activity'] = true;
      if (payload['modelRetry'] === true) {
        activity['modelRetry'] = true;
      }
      const quotaRetryAt = typeof payload['quotaRetryAt'] === 'number' ? payload['quotaRetryAt'] as number : 0;
      if (quotaRetryAt > 0 && Number.isSafeInteger(quotaRetryAt) && quotaRetryAt <= 8640000000000000) {
        activity['quotaRetryAt'] = quotaRetryAt;
      }
      blocks.push(activity);
    }
    return blocks;
  }
  const previous = reset ? null : tail;
  let tailText = previous !== null ? blockText(previous) : '';
  if (kind === 'progress') {
    if (typeof payload['delta'] === 'string') {
      tailText += payload['delta'] as string;
    } else {
      // Only full replacements include the text already flushed before tool steps.
      let flushed = 0;
      for (const block of blocks) {
        if (blockKind(block) === 'text' || blockKind(block) === 'progress') {
          flushed += blockText(block).length;
        }
      }
      tailText = progressMessageText(payload, '').slice(flushed);
    }
  }
  const pendingToolNames = previous !== null ? pendingNames(previous) : [];
  if (kind === 'tool') {
    pendingToolNames.push(toolName);
  }
  const flags = kind === 'progress' ? payload : previous;
  if (pendingToolNames.length > 0 && endsSentence(tailText)) {
    if (flags === null || flags['activity'] !== true) {
      blocks = appendTextSegment(blocks, tailText);
    }
    for (const name of pendingToolNames) {
      blocks = appendToolCallSegment(blocks, name);
    }
  } else if (tailText) {
    const progress: Record<string, Object> = {};
    progress['kind'] = 'progress';
    progress['text'] = tailText;
    if (flags !== null && flags['activity'] === true) {
      progress['activity'] = true;
    }
    if (flags !== null && flags['shown'] === true) {
      progress['shown'] = true;
    }
    if (pendingToolNames.length > 0) {
      progress['pendingToolNames'] = pendingToolNames;
    }
    blocks.push(progress);
  }
  if (overlay !== null && kind === 'tool') {
    blocks.push(overlay);
  }
  return blocks;
}
