// Pure bot-template decisions shared by the pages and the contract/device suites.
import type { RpcError } from '../../../net/errors';
import type { ConnectionCatalogItemView } from '../../../contract/decode-integrations';
import type { BotDetailsView } from '../../../contract/decode-bots';
import type {
  BotTemplateListingView,
  BotTemplateSharingView,
  BotTemplateSkillView,
} from '../../../contract/decode-bot-templates';
import { t } from '../../../i18n/i18n';

export const BOT_TEMPLATE_CHANGED = 'template_changed';

export interface BotTemplateGroupView {
  key: string;
  templates: BotTemplateListingView[];
}

export interface TemplateAppView {
  slug: string;
  name: string;
  logo: string;
  connected: boolean;
}

export interface TemplateConfigurationPreview {
  name: string;
  description: string;
  instructions: string;
}

export function groupBotTemplates(templates: BotTemplateListingView[]): BotTemplateGroupView[] {
  const builtIn: BotTemplateListingView[] = [];
  const shared: BotTemplateListingView[] = [];
  for (const template of templates) {
    if (template.community) shared.push(template);
    else builtIn.push(template);
  }
  const groups: BotTemplateGroupView[] = [];
  if (builtIn.length) groups.push({ key: 'built-in', templates: builtIn });
  if (shared.length) groups.push({ key: 'shared', templates: shared });
  return groups;
}

export function templateName(template: BotTemplateListingView): string {
  if (template.community) return template.name;
  if (template.id === 'morning-briefing') return t('Morning briefing');
  if (template.id === 'inbox-triage') return t('Inbox triage');
  if (template.id === 'pr-reviewer') return t('PR reviewer');
  if (template.id === 'topic-watch') return t('Topic watch');
  return template.name;
}

export function templateSummary(template: BotTemplateListingView): string {
  if (template.community) return template.summary;
  if (template.id === 'morning-briefing') return t('Your day at a glance, every weekday morning');
  if (template.id === 'inbox-triage') return t('Sorts new email and drafts the replies');
  if (template.id === 'pr-reviewer') return t('Reviews pull requests waiting on you');
  if (template.id === 'topic-watch') return t('A weekly digest of what changed on topics you follow');
  return template.summary;
}

/** Localized sample copy follows the shared mobile catalog; community samples stay server text. */
export function templateSample(template: BotTemplateListingView): string {
  if (template.community || template.sample === null) return template.sample ?? '';
  if (template.id === 'morning-briefing') {
    return t('**Thursday**\n\n**Calendar**\n- 10:00 Design review, moved to 11:30\n- 14:00 Call with Dana\n\n**Needs you**\n- Alex asked for the Q4 numbers by noon\n- A contract is waiting for your signature\n\n**Worth knowing**\n- Light rain after 4pm\n- Two stories on the topics you follow');
  }
  if (template.id === 'inbox-triage') {
    return t('**12 new since 8:00**\n\n**Reply needed**\n1. Priya wants to move Friday\'s review. Draft: "Friday works if we start at 2."\n2. Your card expires on the 30th. Draft ready.\n3. Sam asked about the API limits. Draft ready.\n\n**For your information**: a shipping update and a calendar change\n\n**Low priority**: 7 newsletters and notifications');
  }
  if (template.id === 'pr-reviewer') {
    return t('**2 pull requests are waiting on you**\n\n**#482 Add retry to webhook delivery**\n- Retries on 404 too, so a deleted endpoint is retried five times. Retry only 5xx and timeouts?\n- No test for the backoff cap.\n\nSuggested review: request changes.\n\n**#479 Fix date parsing in reports**\nLooks good. Suggested review: approve.');
  }
  if (template.id === 'topic-watch') {
    return t('**This week**\n\n**Open-source AI agents**\n- A major release adds scheduled tasks (3 days ago)\n- Two new comparisons; both call memory the main gap\n\n**competitor.example**\n- Pricing: the Team plan went from $20 to $25 per seat\n\nNothing new on battery recycling.');
  }
  return template.sample;
}

export function templateInstructionsText(description: string, instructions: string): string {
  return [description, instructions].filter((part: string): boolean => Boolean(part)).join('\n\n');
}

export function templateSkillText(skill: BotTemplateSkillView): string {
  return `${skill.description}\n\n${skill.body}`;
}

export function createFromTemplateInput(templateId: string, version: number,
  name: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['templateId'] = templateId;
  body['version'] = version;
  body['name'] = name;
  return body;
}

export function isBotTemplateChanged(error: RpcError | null): boolean {
  return error !== null && error.status === 412 && error.reason === BOT_TEMPLATE_CHANGED;
}

export function shareTemplateInput(botId: string, fingerprint: string,
  summary: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['botId'] = botId;
  body['fingerprint'] = fingerprint;
  body['summary'] = summary;
  return body;
}

export function unshareTemplateInput(botId: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['botId'] = botId;
  return body;
}

export type TemplateSharingStatus = 'none' | 'pending' | 'rejected' | 'listed';

export function templateSharingStatus(sharing: BotTemplateSharingView): TemplateSharingStatus {
  if (sharing.latest?.status === 'pending') return 'pending';
  if (sharing.latest?.status === 'rejected') return 'rejected';
  return sharing.listed ? 'listed' : 'none';
}

/** Explicit allowlist: raw chats, memory, files and connection secrets never enter the preview. */
export function templateConfigurationPreview(bot: BotDetailsView): TemplateConfigurationPreview {
  return { name: bot.name, description: bot.description, instructions: bot.instructions };
}

function normalizedConnectorKey(value: string): string {
  return value.toLowerCase().replace(/[^a-z0-9]+/g, '');
}

function connectorAlias(value: string): string {
  const key = normalizedConnectorKey(value);
  if (key === 'gmail' || key === 'googlemail') return 'gmail';
  if (key === 'googlecalendar' || key === 'gcal') return 'googlecalendar';
  if (key === 'googledrive' || key === 'gdrive') return 'googledrive';
  if (key === 'slack' || key === 'slackbot') return 'slack';
  if (key === 'notion' || key === 'notionso') return 'notion';
  return key;
}

function catalogMatches(item: ConnectionCatalogItemView, app: string): boolean {
  const query = app.trim().toLowerCase();
  if (item.slug.toLowerCase() === query || item.name.toLowerCase() === query) return true;
  const left = connectorAlias(item.slug);
  const right = connectorAlias(query);
  return left === right && (left === 'gmail' || left === 'googlecalendar' || left === 'googledrive'
    || left === 'slack' || left === 'notion');
}

function matchApp(app: string, catalog: ConnectionCatalogItemView[]): ConnectionCatalogItemView | null {
  for (const item of catalog) {
    if (item.connected && catalogMatches(item, app)) return item;
  }
  for (const item of catalog) {
    if (catalogMatches(item, app)) return item;
  }
  return null;
}

/** Template listings hide unknown apps; market listings retain an unknown slug with no fake logo. */
export function templateApps(appSlugs: string[], catalog: ConnectionCatalogItemView[],
  includeUnknown: boolean): TemplateAppView[] {
  const apps: TemplateAppView[] = [];
  for (const slug of appSlugs) {
    const match = matchApp(slug, catalog);
    if (match !== null) {
      apps.push({ slug: match.slug, name: match.name, logo: match.logo ?? '', connected: match.connected });
    } else if (includeUnknown) {
      apps.push({ slug: slug, name: slug, logo: '', connected: false });
    }
  }
  return apps;
}

export function routineKey(name: string, index: number): string {
  return `routine:${index}:${name}`;
}
