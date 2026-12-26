import { asRecord, decodeRows, readNumber, readString } from './decode';

/** Artifact and ArtifactSchema's fields consumed by the Files screens. */
export interface ArtifactView {
  id: string;
  botId: string | null;
  groupId: string | null;
  runId: string | null;
  name: string;
  description: string | null;
  mimeType: string;
  size: number;
  version: number;
  createdAt: string;
  /** listSpace adds this; a version row is its own one visible version. */
  versionCount: number;
}

export interface ArtifactPageView {
  items: ArtifactView[];
  nextCursor: string | null;
}

function nullableString(record: Record<string, Object>, key: string): string | null | undefined {
  const value = record[key];
  if (value === null) return null;
  return typeof value === 'string' ? value as string : undefined;
}

export function decodeArtifact(value: Object | null): ArtifactView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const botId = nullableString(record, 'botId');
  const groupId = nullableString(record, 'groupId');
  const runId = nullableString(record, 'runId');
  const name = readString(record, 'name');
  const description = nullableString(record, 'description');
  const mimeType = readString(record, 'mimeType');
  const size = readNumber(record, 'size');
  const version = readNumber(record, 'version');
  const createdAt = readString(record, 'createdAt');
  const versionCountValue = record['versionCount'];
  const versionCount = versionCountValue === undefined ? 1 : readNumber(record, 'versionCount');
  if (id === null || !id || botId === undefined || groupId === undefined || runId === undefined
    || name === null || description === undefined || mimeType === null || size === null
    || !Number.isInteger(size) || size < 0 || version === null || !Number.isInteger(version)
    || version < 1 || createdAt === null || versionCount === null || !Number.isInteger(versionCount)
    || versionCount < 1) return null;
  return {
    id: id, botId: botId, groupId: groupId, runId: runId, name: name, description: description,
    mimeType: mimeType, size: size, version: version, createdAt: createdAt, versionCount: versionCount,
  };
}

export function decodeArtifactPage(value: Object | null): ArtifactPageView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const items = decodeRows(record['items'], decodeArtifact);
  const cursor = record['nextCursor'];
  if (items === null || (cursor !== null && typeof cursor !== 'string')) return null;
  return { items: items, nextCursor: cursor as string | null };
}

export function decodeArtifactVersions(value: Object | null): ArtifactView[] | null {
  return decodeRows(value, decodeArtifact);
}
