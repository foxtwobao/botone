import { closeSync, fstatSync, openSync, readFileSync, readSync, truncateSync } from "node:fs";
import type {
  NativeExecutionEvent,
  NativeExecutionFrame,
  NativeExecutionScope,
  NativeExecutionSnapshot,
} from "./types.js";

export interface JournalHeader {
  generation: string;
  runId: string;
  scope: NativeExecutionScope;
  fingerprint: string;
  fence: number;
}

interface JournalIndex {
  // Byte positions relative to the first frame, one per page.
  pages: number[];
  sessions: string[];
  bytes: number;
}

export const pageSize = 128;

export function isTerminal(event: NativeExecutionEvent) {
  return event.type === "completed" || event.type === "failed" || event.type === "cancelled";
}

function read(fd: number, from: number, to: number) {
  const bytes = Buffer.alloc(to - from);
  for (let offset = 0; offset < bytes.length; ) {
    const length = readSync(fd, bytes, offset, bytes.length - offset, from + offset);
    if (!length) throw new Error("execution_journal_corrupt");
    offset += length;
  }
  return bytes;
}

function decode<T>(line: string): T {
  try {
    return JSON.parse(line);
  } catch {
    throw new Error("execution_journal_corrupt");
  }
}

function parse(line: string, sequence: number) {
  const { sequence: saved, event } = decode<NativeExecutionFrame>(line);
  if (saved !== sequence || !event) throw new Error("execution_journal_corrupt");
  return { sequence, event };
}

// A terminal frame and its index share one append and fsync. A torn final line cannot
// advertise success. Older journals and interrupted runs have no index and are scanned once.
export function openJournal(file: string) {
  const fd = openSync(file, "r");
  try {
    const size = fstatSync(fd).size;
    const head = read(fd, 0, Math.min(size, 4096));
    const begin = head.indexOf(10) + 1;
    let tail = size === head.length ? head : read(fd, Math.max(0, size - 4096), size);
    while (tail.length < size && tail.at(-1) === 10 && tail.lastIndexOf(10, tail.length - 2) < 0)
      tail = read(fd, Math.max(0, size - tail.length * 2), size);
    const last = tail.lastIndexOf(10, tail.length - 2);
    if (begin && last >= 0 && tail.at(-1) === 10) {
      const frame = decode<NativeExecutionFrame & { index?: JournalIndex }>(
        tail.subarray(last + 1).toString(),
      );
      if (frame.index && isTerminal(frame.event)) {
        const { pages, sessions } = frame.index;
        if (
          frame.index.bytes !== size - begin - (tail.length - last - 1) ||
          !Number.isSafeInteger(frame.sequence) ||
          frame.sequence < 1 ||
          pages.length !== Math.ceil(frame.sequence / pageSize) ||
          pages[0] !== 0 ||
          !pages.every(
            (offset, i) =>
              Number.isSafeInteger(offset) &&
              offset < size - begin &&
              (!i || offset > pages[i - 1]!),
          ) ||
          !sessions.every((id) => typeof id === "string")
        )
          throw new Error("execution_journal_corrupt");
        return {
          header: decode<JournalHeader>(head.subarray(0, begin).toString()),
          begin,
          pages,
          sessions,
          count: frame.sequence,
          size: size - begin,
          state: frame.event.type,
        };
      }
    }
  } finally {
    closeSync(fd);
  }
  // Count bytes before UTF-8 decoding: the partial line may end inside a character.
  const data = readFileSync(file);
  const begin = data.indexOf(10) + 1;
  // A torn first write never reached launch. Leave the exclusive file in place to fence replay.
  if (!begin) return;
  const end = data.lastIndexOf(10) + 1;
  const header = decode<JournalHeader>(data.subarray(0, begin).toString());
  const pages: number[] = [];
  const sessions = new Set<string>();
  let count = 0;
  let state: Exclude<NativeExecutionSnapshot["state"], "running"> | undefined;
  for (let start = begin; start < end; ) {
    if (state) throw new Error("execution_journal_corrupt");
    const next = data.indexOf(10, start) + 1;
    if (count % pageSize === 0) pages.push(start - begin);
    const { event } = parse(data.subarray(start, next).toString(), ++count);
    if (event.type === "session") sessions.add(event.session.id);
    if (isTerminal(event)) state = event.type;
    start = next;
  }
  if (end !== data.length) truncateSync(file, end);
  return { header, begin, pages, sessions: [...sessions], count, size: end - begin, state };
}

export interface JournalPosition {
  begin: number;
  pages: number[];
  count: number;
  size: number;
}

export function readPage(
  file: string,
  entry: JournalHeader & { history: JournalPosition },
  after: number,
) {
  const { begin, pages, size, count } = entry.history;
  if (after === count) return [];
  const page = Math.floor(after / pageSize);
  const end = Math.min(after + pageSize, count);
  const nextPage = Math.ceil(end / pageSize);
  const until = pages[nextPage] ?? size;
  const fd = openSync(file, "r");
  try {
    const header = decode<JournalHeader>(read(fd, 0, begin).toString());
    if (header.runId !== entry.runId || header.generation !== entry.generation)
      throw new Error("execution_journal_corrupt");
    const data = read(fd, begin + pages[page]!, begin + until);
    const lines = data.toString().split("\n");
    if (
      lines.pop() !== "" ||
      lines.length !== Math.min(count, nextPage * pageSize) - page * pageSize
    )
      throw new Error("execution_journal_corrupt");
    const frames: NativeExecutionFrame[] = [];
    for (let i = after; i < end; i++) frames.push(parse(lines[i - page * pageSize]!, i + 1));
    return frames;
  } finally {
    closeSync(fd);
  }
}
