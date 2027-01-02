// Decoders for B09a RPC surfaces. Optional absent/null fields mirror the real wire schemas;
// a wrong type rejects the row instead of putting malformed data into an action or snapshot.
import { asRecord, readNumber, readOptionalText, readString } from '../../contract/decode';
import type { BotSectionView, InboxSpaceView } from './inbox-organization';
import type { SearchHitView } from '../search/search-rules';
import { decodeBotList, decodeRows } from '../../contract/decode';
import { decodeGroupWithMembers } from '../../contract/decode-groups';

export function decodeBotSections(value: Object | null): BotSectionView[] | null {
  if (!Array.isArray(value)) return null;
  const sections: BotSectionView[] = [];
  for (const item of value as Object[]) {
    const record = asRecord(item);
    const id = record === null ? null : readString(record, 'id');
    const name = record === null ? null : readString(record, 'name');
    if (!id || name === null) return null;
    sections.push({ id, name });
  }
  return sections;
}

export function decodeInboxSpaces(value: Object | null): InboxSpaceView[] | null {
  const root = asRecord(value);
  const rows = root?.['spaces'];
  if (!Array.isArray(rows)) return null;
  const spaces: InboxSpaceView[] = [];
  for (const item of rows as Object[]) {
    const record = asRecord(item);
    if (record === null) continue;
    const id = readString(record, 'id');
    const name = readString(record, 'name');
    const current = asRecord(root?.['current']);
    const source = current !== null && current['id'] === id ? current : record;
    const bots = decodeBotList(source['bots']);
    const groups = decodeRows(source['groups'], decodeGroupWithMembers);
    const botSections = decodeBotSections(source['botSections']);
    if (!id || name === null || bots === null || groups === null || botSections === null) return null;
    const organization = asRecord(record['inboxOrganization']);
    const organizationName = organization === null ? undefined : readOptionalText(organization, 'name') ?? undefined;
    spaces.push({ id, name, inboxOrganizationId: readOptionalText(record, 'inboxOrganizationId') ?? (organization === null ? undefined : readString(organization, 'id') ?? undefined),
      inboxOrganizationName: organizationName,
      isDefault: record['isDefault'] === true, hasContent: record['hasContent'] !== false,
      hasGuests: record['hasGuests'] === true, canDelete: record['canDelete'] === true,
      botCount: typeof record['botCount'] === 'number' ? record['botCount'] as number : 0,
      bots, groups, botSections });
  }
  return spaces;
}

export function decodeSearchHits(value: Object | null): SearchHitView[] | null {
  const root = asRecord(value);
  const rows = root?.['hits'];
  if (!Array.isArray(rows)) return null;
  const hits: SearchHitView[] = [];
  for (const item of rows as Object[]) {
    const record = asRecord(item);
    if (record === null) return null;
    const kind = readString(record, 'kind');
    const title = readString(record, 'title');
    const snippet = readString(record, 'snippet');
    const botId = readOptionalText(record, 'botId') ?? undefined;
    const groupId = readOptionalText(record, 'groupId') ?? undefined;
    if ((botId !== undefined) === (groupId !== undefined) || title === null || snippet === null
      || !['conversation', 'message', 'file', 'link', 'routine'].includes(kind ?? '')) return null;
    const hit: SearchHitView = { kind: kind!, title, snippet };
    if (botId) hit.botId = botId;
    if (groupId) hit.groupId = groupId;
    const optional: string[] = ['botName', 'groupName', 'messageId', 'artifactId', 'routineId', 'url'];
    for (const key of optional) {
      const raw = record[key];
      if (raw !== undefined && raw !== null && typeof raw !== 'string') return null;
      const value = readOptionalText(record, key);
      if (!value) continue;
      if (key === 'botName') hit.botName = value;
      else if (key === 'groupName') hit.groupName = value;
      else if (key === 'messageId') hit.messageId = value;
      else if (key === 'artifactId') hit.artifactId = value;
      else if (key === 'routineId') hit.routineId = value;
      else if (key === 'url') hit.url = value;
    }
    const seq = readNumber(record, 'seq');
    if (seq !== null && Number.isInteger(seq) && seq >= 0) hit.seq = seq;
    else if (record['seq'] !== undefined && record['seq'] !== null) return null;
    hits.push(hit);
  }
  return hits;
}

export function decodeCreatedSpaceId(value: Object | null): string | null {
  const record = asRecord(value);
  return record === null ? null : readString(record, 'id');
}

export interface ActivityRunView {
  runId: string;
  botId: string;
  botName: string;
  groupId: string | null;
  groupName: string | null;
  status: string;
  promptSnippet: string;
  updatedAt: string;
  waitingMessageId?: string;
}

export function decodeActivityRuns(value: Object | null): ActivityRunView[] | null {
  const root = asRecord(value);
  const rows = root?.['runs'];
  if (!Array.isArray(rows)) return null;
  const result: ActivityRunView[] = [];
  for (const item of rows as Object[]) {
    const record = asRecord(item);
    if (record === null) return null;
    const runId = readString(record, 'runId');
    const botId = readString(record, 'botId');
    const botName = readString(record, 'botName');
    const status = readString(record, 'status');
    const promptSnippet = readString(record, 'promptSnippet');
    const updatedAt = readString(record, 'updatedAt');
    if (!runId || !botId || botName === null || status === null || promptSnippet === null || updatedAt === null) return null;
    result.push({ runId, botId, botName, groupId: readOptionalText(record, 'groupId') ?? null,
      groupName: readOptionalText(record, 'groupName') ?? null, status, promptSnippet, updatedAt,
      waitingMessageId: readOptionalText(record, 'waitingMessageId') ?? undefined });
  }
  return result;
}
