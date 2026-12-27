// Direct port of packages/contracts/src/bots/bot-email.ts; the contract suite compares both.
export interface BotEmailNameResult {
  name: string;
  problem: string;
}

const RESERVED_BOT_EMAIL_NAMES: string[] = [
  'abuse', 'accounts', 'admin', 'administrator', 'billing', 'careers', 'contact', 'elie', 'help',
  'hello', 'hi', 'hostmaster', 'info', 'jobs', 'legal', 'mail', 'mailer-daemon', 'marketing',
  'no-reply', 'noc', 'noreply', 'notifications', 'partners', 'postmaster', 'press', 'privacy',
  'rakazo', 'root', 'sales', 'security', 'support', 'team', 'verify', 'webmaster',
];

function reservedBotEmailName(name: string): boolean {
  if (name.startsWith('rakazo')) return true;
  for (const reserved of RESERVED_BOT_EMAIL_NAMES) {
    if (name.startsWith(reserved) && ['', '.', '-', '_'].includes(name.charAt(reserved.length))) {
      return true;
    }
  }
  return false;
}

export function parseBotEmailName(raw: string): BotEmailNameResult {
  const name = raw.trim().toLowerCase();
  if (name.length < 2 || name.length > 64) return { name: '', problem: 'length' };
  if (!/^[a-z0-9](?:[a-z0-9._-]*[a-z0-9])?$/.test(name) || name.includes('..')) {
    return { name: '', problem: 'characters' };
  }
  if (reservedBotEmailName(name)) return { name: '', problem: 'taken' };
  return { name: name, problem: '' };
}

export function suggestedEmailName(botName: string): string {
  const name = botName.normalize('NFKD').toLowerCase()
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 64)
    .replace(/-+$/g, '');
  return parseBotEmailName(name).problem ? '' : name;
}
