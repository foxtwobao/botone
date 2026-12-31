import { asRecord, decodeRows, readNumber, readString } from './decode';

export interface PageSummaryView {
  id: string;
  title: string;
  botId: string | null;
  groupId: string | null;
  visibility: string;
  spaceWide: boolean;
  currentVersion: number;
  pinned: boolean;
  chatPinned: boolean;
  icon: string | null;
  iconColor: string | null;
  createdAt: string;
  updatedAt: string;
}

export interface PageSharingView {
  spaceAccess: string | null;
  hasSpaceMembers: boolean;
  lists: string[];
  editable: boolean;
}

export interface PageDetailView extends PageSummaryView {
  viewerSpaceId?: string;
  version: number;
  code: string;
  images: Record<string, string>;
  abilities: string[];
  ownerName: string;
  ownerImage: string | null;
  shareUrl: string | null;
  sharing: PageSharingView | null;
  readerState: Record<string, Object> | null;
}

export interface PageListView {
  items: PageSummaryView[];
  nextCursor: string | null;
}

export interface PageGrantView {
  id: string;
  email: string;
  access: string;
}

export interface PageCommentView {
  id: string;
  version: number;
  section: string;
  sectionOccurrence?: number;
  body: string;
  author: string | null;
  mine: boolean;
  createdAt: string;
  resolvedAt: string | null;
  revisionId: string | null;
  revisionStatus: string | null;
  resultVersion: number | null;
}

export interface PageReviewView {
  id: string;
  title: string;
  code: string;
  images: Record<string, string>;
  currentVersion: number;
  version: number;
  owner: boolean;
  canRequestRevision: boolean;
  readerState: Record<string, Object> | null;
}

export interface SidebarPinView {
  pinId: string;
  pageId: string;
  pageTitle: string;
  collectionId: string;
  collectionTitle: string;
}

function nullableString(record: Record<string, Object>, key: string): string | null | undefined {
  const value = record[key];
  if (value === null) return null;
  return typeof value === 'string' ? value as string : undefined;
}

function readBool(record: Record<string, Object>, key: string): boolean | null {
  const value = record[key];
  return typeof value === 'boolean' ? value as boolean : null;
}

export function decodePageSummary(value: Object | null): PageSummaryView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const title = readString(record, 'title');
  const botId = nullableString(record, 'botId');
  const groupId = nullableString(record, 'groupId');
  const visibility = readString(record, 'visibility');
  const currentVersion = readNumber(record, 'currentVersion');
  const pinnedValue = readBool(record, 'pinned');
  const createdAt = readString(record, 'createdAt');
  const updatedAt = readString(record, 'updatedAt');
  const icon = nullableString(record, 'icon');
  const iconColor = nullableString(record, 'iconColor');
  if (id === null || !id || title === null || botId === undefined || groupId === undefined
    || visibility === null || currentVersion === null || pinnedValue === null
    || createdAt === null || updatedAt === null || icon === undefined || iconColor === undefined) {
    return null;
  }
  const chatPinned = readBool(record, 'chatPinned') ?? false;
  const spaceWide = readBool(record, 'spaceWide') ?? false;
  return {
    id: id, title: title, botId: botId, groupId: groupId, visibility: visibility,
    spaceWide: spaceWide, currentVersion: currentVersion, pinned: pinnedValue,
    chatPinned: chatPinned, icon: icon, iconColor: iconColor,
    createdAt: createdAt, updatedAt: updatedAt,
  };
}

export function decodePageList(value: Object | null): PageListView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const items = decodeRows(record['items'], decodePageSummary);
  const cursor = record['nextCursor'];
  if (items === null || (cursor !== null && typeof cursor !== 'string')) return null;
  return { items: items, nextCursor: cursor as string | null };
}

export function decodeImages(value: Object): Record<string, string> | null {
  const record = asRecord(value);
  if (record === null) return null;
  const images: Record<string, string> = {};
  const keys = Object.keys(record);
  if (keys.length > 24) return null;
  for (const key of keys) {
    if (!/^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$/.test(key)) return null;
    const id = record[key];
    if (typeof id === 'string') images[key] = id;
  }
  return images;
}

function decodeSharing(value: Object): PageSharingView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const listsValue = record['lists'];
  if (!Array.isArray(listsValue)) return null;
  const lists: string[] = [];
  for (const entry of listsValue as Object[]) {
    if (typeof entry === 'string') lists.push(entry as string);
  }
  const spaceAccess = nullableString(record, 'spaceAccess');
  const hasSpaceMembers = readBool(record, 'hasSpaceMembers');
  const editable = readBool(record, 'editable');
  if (spaceAccess === undefined || hasSpaceMembers === null || editable === null) return null;
  return {
    spaceAccess: spaceAccess, hasSpaceMembers: hasSpaceMembers, lists: lists, editable: editable,
  };
}

export function decodePageDetail(value: Object | null): PageDetailView | null {
  const summary = decodePageSummary(value);
  const record = asRecord(value);
  if (summary === null || record === null) return null;
  const version = readNumber(record, 'version');
  const code = readString(record, 'code');
  const images = decodeImages(record['images'] as Object);
  const ownerRecord = asRecord(record['owner']);
  if (version === null || code === null || images === null || ownerRecord === null) return null;
  const ownerName = readString(ownerRecord, 'name');
  const ownerImage = nullableString(ownerRecord, 'image');
  if (ownerName === null || ownerImage === undefined) return null;
  const shareUrl = nullableString(record, 'shareUrl');
  if (shareUrl === undefined) return null;
  const abilitiesValue = record['abilities'];
  const abilities: string[] = [];
  if (Array.isArray(abilitiesValue)) {
    for (const entry of abilitiesValue as Object[]) {
      if (typeof entry === 'string') abilities.push(entry as string);
    }
  }
  const sharingRaw = record['sharing'];
  const sharing = sharingRaw === undefined ? null : decodeSharing(sharingRaw as Object);
  const stateRaw = record['readerState'];
  const readerState = stateRaw === undefined || stateRaw === null
    ? null : asRecord(stateRaw as Object);
  return {
    id: summary.id, title: summary.title, botId: summary.botId, groupId: summary.groupId,
    visibility: summary.visibility, spaceWide: summary.spaceWide, currentVersion: summary.currentVersion,
    pinned: summary.pinned, chatPinned: summary.chatPinned, icon: summary.icon, iconColor: summary.iconColor,
    createdAt: summary.createdAt, updatedAt: summary.updatedAt,
    viewerSpaceId: readString(record, 'viewerSpaceId') ?? undefined,
    version: version, code: code, images: images, abilities: abilities,
    ownerName: ownerName, ownerImage: ownerImage, shareUrl: shareUrl,
    sharing: sharing, readerState: readerState,
  };
}

export function decodePageGrant(value: Object | null): PageGrantView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const email = readString(record, 'email');
  const access = readString(record, 'access') ?? 'view';
  if (id === null || email === null) return null;
  return { id: id, email: email, access: access };
}

export function decodePageReview(value: Object | null): PageReviewView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const title = readString(record, 'title');
  const code = readString(record, 'code');
  const images = decodeImages(record['images'] as Object);
  const currentVersion = readNumber(record, 'currentVersion');
  const version = readNumber(record, 'version');
  const owner = readBool(record, 'owner');
  const canRequestRevision = readBool(record, 'canRequestRevision');
  if (id === null || title === null || code === null || images === null
    || currentVersion === null || version === null || owner === null || canRequestRevision === null) {
    return null;
  }
  const stateRaw = record['readerState'];
  const readerState = stateRaw === undefined || stateRaw === null
    ? null : asRecord(stateRaw as Object);
  return {
    id: id, title: title, code: code, images: images, currentVersion: currentVersion,
    version: version, owner: owner, canRequestRevision: canRequestRevision, readerState: readerState,
  };
}

export function decodePageComment(value: Object | null): PageCommentView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const version = readNumber(record, 'version');
  const section = readString(record, 'section');
  const body = readString(record, 'body');
  const author = nullableString(record, 'author');
  const mine = readBool(record, 'mine');
  const createdAt = readString(record, 'createdAt');
  const resolvedAt = nullableString(record, 'resolvedAt');
  const occurrenceValue = record['sectionOccurrence'];
  if (id === null || version === null || section === null || body === null
    || author === undefined || mine === null || createdAt === null || resolvedAt === undefined) {
    return null;
  }
  const sectionOccurrence = typeof occurrenceValue === 'number' ? occurrenceValue : undefined;
  const revisionRecord = asRecord(record['revision']);
  let revisionId: string | null = null;
  let revisionStatus: string | null = null;
  let resultVersion: number | null = null;
  if (revisionRecord !== null) {
    revisionId = readString(revisionRecord, 'id');
    revisionStatus = readString(revisionRecord, 'status');
    resultVersion = readNumber(revisionRecord, 'resultVersion');
  }
  return {
    id: id, version: version, section: section, sectionOccurrence: sectionOccurrence,
    body: body, author: author, mine: mine, createdAt: createdAt, resolvedAt: resolvedAt,
    revisionId: revisionId, revisionStatus: revisionStatus, resultVersion: resultVersion,
  };
}

export function decodeSidebarPin(value: Object | null): SidebarPinView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const pinId = readString(record, 'id');
  const pageId = readString(record, 'pageId');
  const pageRecord = asRecord(record['page']);
  const collectionId = readString(record, 'collectionId');
  const collectionRecord = asRecord(record['collection']);
  if (pinId === null) return null;
  let pageTitle = '';
  if (pageRecord !== null) pageTitle = readString(pageRecord, 'title') ?? '';
  let collectionTitle = '';
  if (collectionRecord !== null) collectionTitle = readString(collectionRecord, 'title') ?? '';
  return {
    pinId: pinId,
    pageId: pageId ?? '',
    pageTitle: pageTitle,
    collectionId: collectionId ?? '',
    collectionTitle: collectionTitle,
  };
}

export interface SharedPageRow {
  id: string;
  title: string;
}

export function decodeSharedPage(value: Object | null): SharedPageRow | null {
  const record = asRecord(value);
  if (record === null) return null;
  const id = readString(record, 'id');
  const title = readString(record, 'title');
  if (id === null || !id || title === null) return null;
  return { id: id, title: title };
}
