// Bot-template wire decoders. Templates contain configuration only: there are no chat, memory,
// file or credential fields in this contract. Every consumed field is checked on device.
import { asRecord, decodeRows, readBoolean, readNumber, readOptionalText, readString } from './decode';
import { decodeBotDetails } from './decode-bots';
import type { BotDetailsView } from './decode-bots';

export interface BotTemplateSkillView {
  name: string;
  description: string;
  body: string;
}

export interface BotTemplateRoutineView {
  name: string;
  prompt: string;
  crons: string[];
}

export interface BotTemplateContentView {
  name: string;
  summary: string;
  sample: string | null;
  description: string;
  instructions: string;
  skills: BotTemplateSkillView[];
  routines: BotTemplateRoutineView[];
  apps: string[];
}

export interface BotTemplateListingView {
  id: string;
  version: number;
  name: string;
  summary: string;
  sample: string | null;
  description: string;
  instructions: string;
  skills: BotTemplateSkillView[];
  routines: BotTemplateRoutineView[];
  apps: string[];
  botId: string | null;
  community: boolean;
}

function decodeSkills(value: Object | undefined): BotTemplateSkillView[] | null {
  if (!Array.isArray(value)) return null;
  const skills: BotTemplateSkillView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const name = row === null ? null : readString(row, 'name');
    const description = row === null ? null : readString(row, 'description');
    const body = row === null ? null : readString(row, 'body');
    if (name === null || description === null || body === null) return null;
    const skill: BotTemplateSkillView = { name: name, description: description, body: body };
    skills.push(skill);
  }
  return skills;
}

function decodeRoutines(value: Object | undefined): BotTemplateRoutineView[] | null {
  if (!Array.isArray(value)) return null;
  const routines: BotTemplateRoutineView[] = [];
  for (const item of value as Object[]) {
    const row = asRecord(item);
    const name = row === null ? null : readString(row, 'name');
    const prompt = row === null ? null : readString(row, 'prompt');
    const rawCrons = row === null ? undefined : row['crons'];
    if (name === null || prompt === null || !Array.isArray(rawCrons)) return null;
    const crons: string[] = [];
    for (const cron of rawCrons as Object[]) {
      if (typeof cron !== 'string') return null;
      crons.push(cron as string);
    }
    const routine: BotTemplateRoutineView = { name: name, prompt: prompt, crons: crons };
    routines.push(routine);
  }
  return routines;
}

function decodeStrings(value: Object | undefined): string[] | null {
  if (!Array.isArray(value)) return null;
  const strings: string[] = [];
  for (const item of value as Object[]) {
    if (typeof item !== 'string') return null;
    strings.push(item as string);
  }
  return strings;
}

function contentFields(record: Record<string, Object>): BotTemplateContentView | null {
  const name = readString(record, 'name');
  const summary = readString(record, 'summary');
  const sample = readOptionalText(record, 'sample');
  const description = readString(record, 'description');
  const instructions = readString(record, 'instructions');
  const skills = decodeSkills(record['skills']);
  const routines = decodeRoutines(record['routines']);
  const apps = decodeStrings(record['apps']);
  if (name === null || !name || summary === null || sample === undefined || description === null
    || instructions === null || skills === null || routines === null || apps === null) return null;
  return {
    name: name, summary: summary, sample: sample, description: description,
    instructions: instructions, skills: skills, routines: routines, apps: apps,
  };
}

export function decodeBotTemplateListing(json: Object | null): BotTemplateListingView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const content = contentFields(record);
  const id = readString(record, 'id');
  const version = readNumber(record, 'version');
  const botId = readOptionalText(record, 'botId');
  const community = record['community'];
  if (content === null || id === null || !id || version === null || botId === undefined
    || (community !== undefined && typeof community !== 'boolean')) return null;
  return {
    id: id, version: version, name: content.name, summary: content.summary, sample: content.sample,
    description: content.description, instructions: content.instructions, skills: content.skills,
    routines: content.routines, apps: content.apps, botId: botId, community: community === true,
  };
}

export function decodeBotTemplateList(json: Object | null): BotTemplateListingView[] | null {
  return decodeRows(json, decodeBotTemplateListing);
}

export interface BotTemplateShareView {
  id: string;
  status: string;
  reason: string | null;
  template: BotTemplateContentView;
  createdAt: string;
}

export function decodeBotTemplateShare(json: Object | null): BotTemplateShareView | null {
  const record = asRecord(json);
  const templateRecord = asRecord(record?.['template']);
  if (record === null || templateRecord === null) return null;
  const id = readString(record, 'id');
  const status = readString(record, 'status');
  const reason = readOptionalText(record, 'reason');
  const createdAt = readString(record, 'createdAt');
  const template = contentFields(templateRecord);
  if (id === null || (status !== 'pending' && status !== 'approved' && status !== 'rejected')
    || reason === undefined || createdAt === null || template === null) return null;
  return { id: id, status: status, reason: reason, template: template, createdAt: createdAt };
}

export interface BotTemplateSharingView {
  fingerprint: string;
  latest: BotTemplateShareView | null;
  listed: boolean;
}

export function decodeBotTemplateSharing(json: Object | null): BotTemplateSharingView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const fingerprint = readString(record, 'fingerprint');
  const listed = readBoolean(record, 'listed');
  const rawLatest = record['latest'];
  const latest = rawLatest === null ? null : decodeBotTemplateShare(rawLatest === undefined ? null : rawLatest);
  if (fingerprint === null || !fingerprint || listed === null
    || (rawLatest !== null && latest === null)) return null;
  return { fingerprint: fingerprint, latest: latest, listed: listed };
}

export interface CreatedTemplateBotView {
  bot: BotDetailsView;
  created: boolean;
}

export function decodeCreatedTemplateBot(json: Object | null): CreatedTemplateBotView | null {
  const record = asRecord(json);
  const bot = record === null ? null : decodeBotDetails(record['bot']);
  const created = record === null ? null : readBoolean(record, 'created');
  if (bot === null || created === null) return null;
  return { bot: bot, created: created };
}
