import type { ArtifactView } from '../../contract/decode-artifacts';
import { artifactPreviewKind } from '../../thread/attachments';

export const ARTIFACT_PAGE_SIZE = 30;
export const TEXT_PREVIEW_LIMIT = 100_000;
/** A character occupies at most three UTF-8 bytes in the server's artifacts. */
export const TEXT_PREVIEW_MAX_BYTES = 4 * TEXT_PREVIEW_LIMIT;

function textBoundary(text: string, offset: number): number {
  const before = text.charCodeAt(offset - 1);
  const after = text.charCodeAt(offset);
  return before >= 0xd800 && before <= 0xdbff && after >= 0xdc00 && after <= 0xdfff
    ? offset - 1 : offset;
}

/** The same prefix and visible truncation marker as mobile's artifact-preview.ts. */
export function artifactTextPreview(text: string): string {
  if (text.length <= TEXT_PREVIEW_LIMIT) return text;
  return `${text.slice(0, textBoundary(text, TEXT_PREVIEW_LIMIT))}\n…`;
}

function searchKey(value: string): string {
  return value.normalize('NFC').toLowerCase().normalize('NFC');
}

export function matchesArtifactQuery(item: ArtifactView, query: string): boolean {
  const needle = searchKey(query.trim());
  if (!needle) return true;
  return searchKey(item.name).includes(needle) || searchKey(item.description ?? '').includes(needle);
}

/** Server filters are repeated locally so a stale or malformed page cannot break the active filter. */
export function filterArtifacts(items: ArtifactView[], query: string, botId: string,
  madeByBots: boolean): ArtifactView[] {
  return items.filter((item: ArtifactView): boolean =>
    (!botId || item.botId === botId) && (!madeByBots || item.runId !== null)
    && matchesArtifactQuery(item, query));
}

/** Image and video families in list order, without duplicate versions. */
export function mediaArtifactGallery(items: ArtifactView[]): ArtifactView[] {
  const seen = new Set<string>();
  const gallery: ArtifactView[] = [];
  for (const item of items) {
    const kind = artifactPreviewKind(item.mimeType);
    if (seen.has(item.id) || (kind !== 'image' && kind !== 'video')) continue;
    seen.add(item.id);
    gallery.push(item);
  }
  return gallery;
}

export interface ArtifactGalleryTarget {
  id: string;
  name: string;
  mimeType: string;
}

/** Route data is untrusted: retain only well-formed image/video entries in their original order. */
export function parseArtifactGallery(raw: string): ArtifactGalleryTarget[] {
  if (!raw) return [];
  try {
    const value = JSON.parse(raw) as Object;
    if (!Array.isArray(value)) return [];
    const result: ArtifactGalleryTarget[] = [];
    const seen = new Set<string>();
    for (const entry of value as Object[]) {
      if (entry === null || typeof entry !== 'object' || Array.isArray(entry)) continue;
      const record = entry as Record<string, Object>;
      const id = record['id'];
      const name = record['name'];
      const mimeType = record['mimeType'];
      const kind = typeof mimeType === 'string' ? artifactPreviewKind(mimeType as string) : '';
      if (typeof id !== 'string' || !id || typeof name !== 'string' || (kind !== 'image' && kind !== 'video')
        || seen.has(id as string)) continue;
      seen.add(id as string);
      result.push({ id: id as string, name: name as string, mimeType: mimeType as string });
    }
    return result;
  } catch (err) {
    return [];
  }
}

/** Exact version id wins, then a deep link's version number, then the newest listed version. */
export function selectedArtifactVersion(versions: ArtifactView[], requestedId: string,
  requestedVersion: number): ArtifactView | null {
  if (requestedId) {
    const exact = versions.find((item: ArtifactView): boolean => item.id === requestedId);
    if (exact !== undefined) return exact;
  }
  if (requestedVersion > 0) {
    const numbered = versions.find((item: ArtifactView): boolean => item.version === requestedVersion);
    if (numbered !== undefined) return numbered;
  }
  return versions.length > 0 ? versions[0] : null;
}

/** Monotonic request token shared by list filters and fast version switching. */
export class LatestGeneration {
  private value: number = 0;

  next(): number {
    this.value += 1;
    return this.value;
  }

  current(): number {
    return this.value;
  }

  isCurrent(token: number): boolean {
    return token === this.value;
  }
}

export function shouldDismissImage(offsetY: number, velocityY: number): boolean {
  return Math.abs(offsetY) >= 120 || Math.abs(velocityY) >= 1000;
}
