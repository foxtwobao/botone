// The reducer-snapshot shapes and scenario builders shared by gen-thread-fixtures.ts and
// gen-thread-fixtures-run.ts. They live here so both files can import them without forming
// an import cycle between the fixture generator and its run-lifecycle scenarios.

import type { LiveThreadSnapshot } from "@rakazo/core";
import { reduceThreadSnapshot } from "@rakazo/core";

type Json = Record<string, unknown>;

/** The reducer's snapshot as the fixture pins it: activeRuns normalized, no computer. */
export interface FixtureSnapshot {
  threadId: string;
  botId?: string;
  groupId?: string;
  cursor?: number;
  olderCursor: number | null;
  messages: Json[];
  run: Json | null;
  activeRuns: Json[];
}

export function snapshotOf(value: LiveThreadSnapshot | null): FixtureSnapshot | null {
  if (!value) return null;
  return JSON.parse(
    JSON.stringify({
      threadId: value.threadId,
      ...(value.botId !== undefined ? { botId: value.botId } : {}),
      ...(value.groupId !== undefined ? { groupId: value.groupId } : {}),
      ...(value.cursor !== undefined ? { cursor: value.cursor } : {}),
      olderCursor: value.olderCursor,
      messages: value.messages,
      run: value.run,
      activeRuns: value.activeRuns ?? (value.run ? [value.run] : []),
      ...(value.members !== undefined ? { members: value.members } : {}),
    }),
  ) as FixtureSnapshot;
}

export const T0 = "2026-11-21T12:00:00.000Z";

export function baseSnapshot(over: Partial<LiveThreadSnapshot> = {}): LiveThreadSnapshot {
  return {
    threadId: "thread-1",
    botId: "bot-1",
    cursor: 0,
    olderCursor: null,
    messages: [],
    run: null,
    activeRuns: [],
    ...over,
  };
}

export interface EventSpec {
  type: string;
  id?: string;
  seq?: number;
  threadId?: string;
  botId?: string;
  runId?: string;
  createdAt?: string;
  payload?: Json;
}

export function event(spec: EventSpec): EventSpec {
  return { createdAt: T0, botId: "bot-1", threadId: "thread-1", ...spec };
}

export interface ReduceScenario {
  name: string;
  initial: FixtureSnapshot | null;
  events: EventSpec[];
  expected: (FixtureSnapshot | null)[];
}

export function reduceScenario(
  name: string,
  initial: LiveThreadSnapshot | null,
  events: EventSpec[],
): ReduceScenario {
  let current = initial;
  const expected: (FixtureSnapshot | null)[] = [];
  for (const spec of events) {
    current = reduceThreadSnapshot(current, spec);
    expected.push(snapshotOf(current));
  }
  return { name, initial: snapshotOf(initial), events, expected };
}
