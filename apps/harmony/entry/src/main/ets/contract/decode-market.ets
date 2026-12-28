// M14 market decoders: the bot market's catalog read, listing read and install write. One field
// at a time with runtime guards; a decoder answers null when a consumed field is missing or
// mistyped, the rest of the row is ignored (forward compatible). The layer-1 snapshots pin these
// views to the real contract schemas (marketplace-catalog, marketplace-listing,
// marketplace-install-output).
import { asRecord, decodeRows, readNumber, readOptionalText, readString } from './decode';

/** One catalog row: what the market list shows. botId is null while no install exists. */
export interface MarketCatalogEntryView {
  slug: string;
  name: string;
  tagline: string;
  category: string;
  version: number;
  botId: string | null;
}

export function decodeMarketCatalogEntry(json: Object | null): MarketCatalogEntryView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const slug = readString(record, 'slug');
  const name = readString(record, 'name');
  const tagline = readString(record, 'tagline');
  const category = readString(record, 'category');
  const version = readNumber(record, 'version');
  const botId = readOptionalText(record, 'botId');
  if (slug === null || !slug || name === null || !name || tagline === null || category === null
    || version === null || botId === undefined) {
    return null;
  }
  const result: MarketCatalogEntryView = {
    slug: slug, name: name, tagline: tagline, category: category, version: version, botId: botId,
  };
  return result;
}

/** botMarketplace/catalog: a non-array fails; a row that cannot decode is dropped, not fatal. */
export function decodeMarketCatalog(json: Object | null): MarketCatalogEntryView[] | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  return decodeRows(record['entries'], decodeMarketCatalogEntry);
}

/** A skill line as the listing's Adds section renders it. */
export interface MarketSkillView {
  name: string;
  description: string;
  body: string;
}

/** One routine line: its name, prompt and cron schedules, paused until enabled after install. */
export interface MarketRoutineView {
  name: string;
  prompt: string;
  crons: string[];
}

/** A listing as the detail page renders it, including readable configuration and required apps. */
export interface MarketListingView {
  id: string;
  version: number;
  name: string;
  category: string;
  tagline: string;
  description: string;
  instructions: string;
  sample: string;
  outcomes: string[];
  versionNote: string | null;
  skills: MarketSkillView[];
  routines: MarketRoutineView[];
  apps: string[];
  authorName: string;
  license: string;
}

export function decodeMarketListing(json: Object | null): MarketListingView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const id = readString(record, 'id');
  const version = readNumber(record, 'version');
  const name = readString(record, 'name');
  const category = readString(record, 'category');
  const tagline = readString(record, 'tagline');
  const description = readString(record, 'description');
  const instructions = readString(record, 'instructions');
  const sample = readString(record, 'sample');
  const author = asRecord(record['author']);
  const authorName = author === null ? null : readString(author, 'name');
  const license = readString(record, 'license');
  const outcomesRaw = record['outcomes'];
  const outcomes: string[] = [];
  if (Array.isArray(outcomesRaw)) {
    for (const item of outcomesRaw as Object[]) {
      if (typeof item !== 'string') {
        return null;
      }
      outcomes.push(item as string);
    }
  } else {
    return null;
  }
  const versionNote = readOptionalText(record, 'versionNote');
  const skillsRaw = record['skills'];
  const skills: MarketSkillView[] = [];
  if (Array.isArray(skillsRaw)) {
    for (const item of skillsRaw as Object[]) {
      const row = asRecord(item);
      const skillName = row === null ? null : readString(row, 'name');
      const skillDescription = row === null ? null : readString(row, 'description');
      const skillBody = row === null ? null : readString(row, 'body');
      if (skillName === null || skillDescription === null || skillBody === null) {
        return null;
      }
      const skill: MarketSkillView = { name: skillName, description: skillDescription, body: skillBody };
      skills.push(skill);
    }
  } else {
    return null;
  }
  const routinesRaw = record['routines'];
  const routines: MarketRoutineView[] = [];
  if (Array.isArray(routinesRaw)) {
    for (const item of routinesRaw as Object[]) {
      const row = asRecord(item);
      const routineName = row === null ? null : readString(row, 'name');
      const routinePrompt = row === null ? null : readString(row, 'prompt');
      const cronsRaw = row === null ? undefined : row['crons'];
      const crons: string[] = [];
      if (!Array.isArray(cronsRaw)) {
        return null;
      }
      for (const cron of cronsRaw as Object[]) {
        if (typeof cron !== 'string') return null;
        crons.push(cron as string);
      }
      if (routineName === null || routinePrompt === null) {
        return null;
      }
      const routine: MarketRoutineView = { name: routineName, prompt: routinePrompt, crons: crons };
      routines.push(routine);
    }
  } else {
    return null;
  }
  const appsRaw = record['apps'];
  const apps: string[] = [];
  if (!Array.isArray(appsRaw)) return null;
  for (const app of appsRaw as Object[]) {
    if (typeof app !== 'string') return null;
    apps.push(app as string);
  }
  if (id === null || !id || version === null || name === null || !name || category === null
    || tagline === null || description === null || instructions === null || sample === null || authorName === null
    || !authorName || license === null || versionNote === undefined) {
    return null;
  }
  const result: MarketListingView = {
    id: id, version: version, name: name, category: category, tagline: tagline,
    description: description, instructions: instructions, sample: sample, outcomes: outcomes, versionNote: versionNote,
    skills: skills, routines: routines, apps: apps, authorName: authorName, license: license,
  };
  return result;
}

/** botMarketplace/get: the listing plus the user's install, when one exists. */
export interface MarketListingResultView {
  listing: MarketListingView;
  botId: string | null;
  /** The version the user's bot was made from; null when unknown or before any install. */
  installedVersion: number | null;
}

export function decodeMarketListingResult(json: Object | null): MarketListingResultView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const listing = decodeMarketListing(record['listing']);
  const botId = readOptionalText(record, 'botId');
  // installedVersion is nullable-optional: absent or null reads as none; another type fails.
  const rawInstalled = record['installedVersion'];
  const installedVersion: number | null | undefined =
    rawInstalled === undefined || rawInstalled === null
      ? null
      : typeof rawInstalled === 'number' ? rawInstalled as number : undefined;
  if (listing === null || botId === undefined || installedVersion === undefined) {
    return null;
  }
  const result: MarketListingResultView = {
    listing: listing, botId: botId, installedVersion: installedVersion,
  };
  return result;
}

/** botMarketplace/install: the bot made (or returned), and whether this call created it. */
export interface MarketInstallOutputView {
  botId: string;
  botName: string;
  created: boolean;
}

export function decodeMarketInstallOutput(json: Object | null): MarketInstallOutputView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const bot = asRecord(record['bot']);
  const botId = bot === null ? null : readString(bot, 'id');
  const botName = bot === null ? null : readString(bot, 'name');
  const created = record['created'];
  if (botId === null || !botId || botName === null || typeof created !== 'boolean') {
    return null;
  }
  const result: MarketInstallOutputView = {
    botId: botId, botName: botName, created: created as boolean,
  };
  return result;
}
