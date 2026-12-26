export type ImageMarkTool = 'stroke' | 'box' | 'pin';
export type ImageMarkPoint = number[];

/** Optional fields keep ArkTS concrete while the RPC encoder emits each discriminated variant. */
export interface ImageMark {
  kind: ImageMarkTool;
  points?: ImageMarkPoint[];
  from?: ImageMarkPoint;
  to?: ImageMarkPoint;
  at?: ImageMarkPoint;
}

export const IMAGE_MARKS_MAX = 20;
export const IMAGE_MARK_NOTE_MAX_LENGTH = 500;
const STROKE_STEP = 0.004;
const BOX_MIN = 0.01;
const STROKE_POINTS_MAX = 500;

export function imageMarkPointAt(x: number, y: number, width: number, height: number): ImageMarkPoint {
  const share = (value: number, size: number): number => Math.min(1, Math.max(0, value / (size || 1)));
  return [share(x, width), share(y, height)];
}

export function imageMarkAnchor(mark: ImageMark): ImageMarkPoint {
  if (mark.kind === 'stroke') return mark.points?.[0] ?? [0, 0];
  if (mark.kind === 'box') {
    const from = mark.from ?? [0, 0];
    const to = mark.to ?? from;
    return [Math.min(from[0], to[0]), Math.min(from[1], to[1])];
  }
  return mark.at ?? [0, 0];
}

export function extendImageMark(mark: ImageMark, at: ImageMarkPoint): ImageMark {
  if (mark.kind === 'box') return { kind: 'box', from: mark.from ?? [0, 0], to: at };
  if (mark.kind === 'pin') return mark;
  const points = mark.points ?? [];
  const last = points[points.length - 1];
  if (points.length >= STROKE_POINTS_MAX || (last !== undefined
    && Math.hypot(at[0] - last[0], at[1] - last[1]) < STROKE_STEP)) return mark;
  return { kind: 'stroke', points: points.concat([at]) };
}

function finishedImageMark(mark: ImageMark): ImageMark | null {
  if (mark.kind === 'stroke') return (mark.points?.length ?? 0) < 2 ? null : mark;
  if (mark.kind === 'box') {
    const from = mark.from ?? [0, 0];
    const to = mark.to ?? from;
    if (Math.abs(to[0] - from[0]) < BOX_MIN || Math.abs(to[1] - from[1]) < BOX_MIN) return null;
  }
  return mark;
}

export function imageMarkupMessage(notes: string[]): string {
  return notes.map((note: string, index: number): string =>
    note.trim() ? `${index + 1}. ${note.trim()}` : '').filter((line: string): boolean => !!line).join('\n');
}

/** Pointer-independent markup state, matching contracts/image-markup.ts and useImageMarkup. */
export class ImageMarkupModel {
  tool: ImageMarkTool = 'stroke';
  marks: ImageMark[] = [];
  notes: string[] = [];
  drawing: ImageMark | null = null;

  get full(): boolean {
    return this.marks.length >= IMAGE_MARKS_MAX;
  }

  get message(): string {
    return imageMarkupMessage(this.notes);
  }

  get shown(): ImageMark[] {
    return this.drawing === null ? this.marks : this.marks.concat([this.drawing]);
  }

  setTool(tool: ImageMarkTool): void {
    this.tool = tool;
  }

  start(at: ImageMarkPoint): boolean {
    if (this.full) return false;
    if (this.tool === 'pin') this.drawing = { kind: 'pin', at: at };
    else if (this.tool === 'box') this.drawing = { kind: 'box', from: at, to: at };
    else this.drawing = { kind: 'stroke', points: [at] };
    return true;
  }

  extend(at: ImageMarkPoint): void {
    if (this.drawing !== null) this.drawing = extendImageMark(this.drawing, at);
  }

  finish(keep: boolean): boolean {
    const current = this.drawing;
    this.drawing = null;
    if (!keep || current === null) return false;
    const finished = finishedImageMark(current);
    if (finished === null) return false;
    this.marks = this.marks.concat([finished]);
    this.notes = this.notes.concat(['']);
    return true;
  }

  undo(): void {
    this.marks = this.marks.slice(0, -1);
    this.notes = this.notes.slice(0, -1);
  }

  clear(): void {
    this.marks = [];
    this.notes = [];
    this.drawing = null;
  }

  setNote(index: number, value: string): void {
    this.notes = this.notes.map((note: string, at: number): string => at === index ? value : note);
  }

  /** Exact JSON variants: no absent optional arrays or raw pointer coordinates leak onto the wire. */
  rpcMarks(): Record<string, Object>[] {
    const result: Record<string, Object>[] = [];
    for (const mark of this.marks) {
      const row: Record<string, Object> = {};
      row['kind'] = mark.kind;
      if (mark.kind === 'stroke') row['points'] = mark.points ?? [];
      else if (mark.kind === 'box') {
        row['from'] = mark.from ?? [0, 0];
        row['to'] = mark.to ?? [0, 0];
      } else row['at'] = mark.at ?? [0, 0];
      result.push(row);
    }
    return result;
  }
}
