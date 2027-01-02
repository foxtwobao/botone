// Phase 1 contract subset decoders (design §4): explicit per-field reads with runtime type
// guards, the S1-verified ArkTS style. No zod/oRPC on device. A decoder returns null when a
// consumed field is missing or mistyped; fields outside the M1 view are ignored (forward
// compatible). The layer-1 snapshots pin exactly these views to the real contract schemas.

import type { UploadLimits } from '../thread/attachments';

export interface HealthOutput {
  ok: boolean;
  version: string;
}

export interface ChatPreferencesView {
  /** Null follows this device's preference, as the shared contract specifies. */
  composerModelPicker: boolean | null;
  streamReplies: boolean | null;
  /** The switches below are absent on servers that predate them; their rows stay hidden. */
  shortReplies?: boolean;
  unifiedInbox?: boolean;
  notificationSounds?: boolean;
  openLinksWithoutPrompt?: boolean;
}

/** The self-hosted server access `me` grants this account (serverAdminSetup). */
export interface ServerAdminSetupView {
  role: string;
  needsVerification?: boolean;
  standalone?: boolean;
}

export interface PaymentWalletProviderView {
  id: string;
  name: string;
}

export interface MeView extends UploadLimits {
  userId: string;
  email: string;
  name: string;
  spaceId: string;
  needsModel: boolean;
  defaultProvider: string | null;
  defaultModel: string | null;
  defaultCredentialId?: string | null;
  starterCredits?: boolean;
  classicModelPicker?: boolean;
  hostCredentialProvider?: string | null;
  hostCredentialSource?: string | null;
  botAvatarSet?: string;
  labs?: string[];
  /** Labs features this account may switch; absent where the server predates Labs. */
  labsAvailable?: string[];
  templateSharingEnabled?: boolean;
  chatPreferences?: ChatPreferencesView;
  billingEnabled?: boolean;
  serverAdminSetup?: ServerAdminSetupView;
  paymentWalletProvider?: PaymentWalletProviderView | null;
  /** The app language this account last reported, null until one does. */
  locale?: string | null;
}

export interface SpaceNavigationView {
  currentId: string;
  currentName: string;
}

/** One Space as a switcher names it (A1): identity only, none of the roster arrays. */
export interface SpaceSummaryView {
  id: string;
  name: string;
  inboxOrganizationId?: string;
  inboxOrganizationName?: string;
}

/** A bot inbox row (M2): identity color, unread, preview, run status, pinned order, snooze. */
export interface BotView {
  id: string;
  name: string;
  color: string;
  pinned: boolean;
  unread: boolean;
  preview: string;
  status: string;
  updatedAt: string;
  snoozedUntil: string | null;
  spaceId?: string;
  sectionId?: string | null;
  notifyOnFinish?: boolean | null;
  threadId?: string | null;
  canEdit?: boolean;
  /** M7: the bot reads its finished replies aloud (the auto-speech gate). */
  autoSpeak: boolean;
  avatarSet?: string;
  modelProvider?: string | null;
  modelId?: string | null;
  modelCredentialId?: string | null;
  thinkingLevel?: string | null;
}

/** One group member (M8 settings): the identity the picker shows, no avatar set or run status. */
export interface GroupMemberView {
  botId: string;
  name: string;
  color: string;
}

/** A group inbox row (M2): no identity color (bots carry the only color). members is the
 *  settings surface's read (decode-groups); the inbox row carries none. */
export interface GroupView {
  id: string;
  name: string;
  pinned: boolean;
  unread: boolean;
  preview: string;
  updatedAt: string;
  snoozedUntil: string | null;
  spaceId?: string;
  sectionId?: string | null;
  members: GroupMemberView[];
  /** Absent on older servers; only an explicit false withholds Delete and Clear history. */
  canDelete?: boolean;
}

/** The default Space's roster: its bots and groups, each decoded row by row. */
export interface RosterView {
  bots: BotView[];
  groups: GroupView[];
}

/** A provider button's icon: a viewBox and up to 8 path d strings, each with an optional brand
 *  fill (#rrggbb; absent means the button's text color). Optional end to end: an older server
 *  sends no presentation and the button renders its label alone. A presentation that does not
 *  match the wire schema fails its provider row; the rest of the capabilities still decode. */
export interface ProviderMarkPathView {
  d: string;
  fill: string | null;
}

export interface ProviderMarkView {
  viewBox: string;
  paths: ProviderMarkPathView[];
}

/** One sign-in provider button: id, display name and optional presentation. */
export interface SignInProviderView {
  id: string;
  name: string;
  /** solid | outline; absent reads as solid. */
  variant: string | null;
  mark: ProviderMarkView | null;
}

/** presentation is optional: absent or null reads as no mark; a broken one fails the row. */
function readPresentation(record: Record<string, Object>): [string | null, ProviderMarkView | null] | undefined {
  const value = record['presentation'];
  if (value === undefined || value === null) {
    return [null, null];
  }
  const presentation = asRecord(value);
  if (presentation === null) {
    return undefined;
  }
  const variantRaw = readString(presentation, 'variant');
  const variant = variantRaw === null ? null : variantRaw;
  const markValue = presentation['mark'];
  if (markValue === undefined || markValue === null) {
    return [variant, null];
  }
  const mark = asRecord(markValue);
  const viewBox = mark !== null ? readString(mark, 'viewBox') : null;
  const pathsRaw = mark !== null ? mark['paths'] : undefined;
  if (viewBox === null || !Array.isArray(pathsRaw)) {
    return undefined;
  }
  const paths: ProviderMarkPathView[] = [];
  for (const item of pathsRaw as Object[]) {
    const path = asRecord(item);
    if (path === null) {
      return undefined;
    }
    const d = readString(path, 'd');
    if (d === null) {
      return undefined;
    }
    // The wire schema makes fill optional: absent (or null) inherits the button's text color;
    // a value present but not #rrggbb is invalid and fails the row.
    const fillRaw = path['fill'];
    let fill: string | null = null;
    if (fillRaw !== undefined && fillRaw !== null) {
      if (typeof fillRaw !== 'string' || !/^#[0-9a-fA-F]{6}$/.test(fillRaw as string)) {
        return undefined;
      }
      fill = fillRaw as string;
    }
    const row: ProviderMarkPathView = { d: d, fill: fill };
    paths.push(row);
  }
  const view: ProviderMarkView = { viewBox: viewBox, paths: paths };
  return [variant, view];
}

export interface AuthCapabilitiesView {
  passwordAuth: boolean;
  passwordReset: boolean;
  resetUrl: string | null;
  emailCode: boolean;
  /** Whether this request may create an account; absent reads as open (older servers omit it). */
  registrationOpen: boolean;
  ssoName: string | null;
  providers: SignInProviderView[];
}

export function asRecord(value: Object | null | undefined): Record<string, Object> | null {
  if (value === null || value === undefined || typeof value !== 'object' || Array.isArray(value)) {
    return null;
  }
  return value as Record<string, Object>;
}

export function readString(record: Record<string, Object>, key: string): string | null {
  const value = record[key];
  return typeof value === 'string' ? value as string : null;
}

export function readBoolean(record: Record<string, Object>, key: string): boolean | null {
  const value = record[key];
  return typeof value === 'boolean' ? value as boolean : null;
}

export function readNumber(record: Record<string, Object>, key: string): number | null {
  const value = record[key];
  return typeof value === 'number' ? value as number : null;
}

/** An optional text: absent or null reads as none (null); a value of another type fails the row
 *  (undefined), so the decoder that calls it answers null for its row. */
export function readOptionalText(record: Record<string, Object>, key: string): string | null
  | undefined {
  const value = record[key];
  if (value === undefined || value === null) {
    return null;
  }
  return typeof value === 'string' ? value as string : undefined;
}

function readNullableString(record: Record<string, Object>, key: string): string | null | undefined {
  const value = record[key];
  if (value === null) {
    return null;
  }
  return typeof value === 'string' ? value as string : undefined;
}

export function decodeHealth(json: Object | null): HealthOutput | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const ok = readBoolean(record, 'ok');
  const version = readString(record, 'version');
  if (ok !== true || version === null) {
    return null;
  }
  const result: HealthOutput = { ok: ok, version: version };
  return result;
}

export function decodeMe(json: Object | null): MeView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const userId = readString(record, 'userId');
  const email = readString(record, 'email');
  const name = readString(record, 'name');
  const spaceId = readString(record, 'spaceId');
  const needsModel = readBoolean(record, 'needsModel');
  const defaultProvider = readNullableString(record, 'defaultProvider');
  const defaultModel = readNullableString(record, 'defaultModel');
  if (userId === null || !userId || email === null || name === null || spaceId === null || !spaceId
    || needsModel === null || defaultProvider === undefined || defaultModel === undefined) {
    return null;
  }
  const defaultCredentialId = readOptionalText(record, 'defaultCredentialId');
  const starterCredits = readOptionalBooleanValue(record, 'starterCredits');
  const classicModelPicker = readOptionalBooleanValue(record, 'classicModelPicker');
  const hostCredentialProvider = readOptionalText(record, 'hostCredentialProvider');
  const hostCredentialSource = readOptionalText(record, 'hostCredentialSource');
  const botAvatarSet = readOptionalText(record, 'botAvatarSet');
  if (defaultCredentialId === undefined || starterCredits === undefined
    || classicModelPicker === undefined || hostCredentialProvider === undefined
    || hostCredentialSource === undefined || botAvatarSet === undefined) return null;
  const result: MeView = {
    userId: userId,
    email: email,
    name: name,
    spaceId: spaceId,
    needsModel: needsModel,
    defaultProvider: defaultProvider,
    defaultModel: defaultModel,
  };
  if (defaultCredentialId !== null) result.defaultCredentialId = defaultCredentialId;
  if (starterCredits !== null) result.starterCredits = starterCredits;
  if (classicModelPicker !== null) result.classicModelPicker = classicModelPicker;
  if (hostCredentialProvider !== null) result.hostCredentialProvider = hostCredentialProvider;
  if (hostCredentialSource !== null) result.hostCredentialSource = hostCredentialSource;
  if (botAvatarSet !== null) result.botAvatarSet = botAvatarSet;
  const rawLabs = record['labs'];
  if (Array.isArray(rawLabs)) {
    const labs: string[] = [];
    for (const entry of rawLabs as Object[]) {
      if (typeof entry === 'string') {
        labs.push(entry);
      }
    }
    result.labs = labs;
  }
  const availableLabs = readOptionalStringList(record, 'labsAvailable');
  if (availableLabs === undefined) return null;
  if (availableLabs !== null) result.labsAvailable = availableLabs;
  if (record['templateSharingEnabled'] !== undefined) {
    if (typeof record['templateSharingEnabled'] !== 'boolean') return null;
    result.templateSharingEnabled = record['templateSharingEnabled'] as boolean;
  }
  const billingEnabled = readOptionalBooleanValue(record, 'billingEnabled');
  if (billingEnabled === undefined) return null;
  if (billingEnabled !== null) result.billingEnabled = billingEnabled;
  const admin = asRecord(record['serverAdminSetup']);
  if (record['serverAdminSetup'] !== undefined && admin === null) return null;
  if (admin !== null) {
    const role = readString(admin, 'role');
    if (role === null) return null;
    const setup: ServerAdminSetupView = { role: role };
    const needsVerification = readOptionalBooleanValue(admin, 'needsVerification');
    const standalone = readOptionalBooleanValue(admin, 'standalone');
    if (needsVerification === undefined || standalone === undefined) return null;
    if (needsVerification !== null) setup.needsVerification = needsVerification;
    if (standalone !== null) setup.standalone = standalone;
    result.serverAdminSetup = setup;
  }
  const rawWallet = record['paymentWalletProvider'];
  const wallet = asRecord(rawWallet);
  if (rawWallet !== undefined && rawWallet !== null && wallet === null) return null;
  if (wallet !== null) {
    const id = readString(wallet, 'id');
    const name = readString(wallet, 'name');
    if (id === null || name === null) return null;
    result.paymentWalletProvider = { id: id, name: name };
  }
  const reportedLocale = readOptionalText(record, 'locale');
  if (reportedLocale === undefined) return null;
  result.locale = reportedLocale;
  const rawPreferences = record['chatPreferences'];
  if (rawPreferences !== undefined && rawPreferences !== null) {
    const preferences = asRecord(rawPreferences);
    if (preferences === null) return null;
    const rawPicker = preferences['composerModelPicker'];
    if (rawPicker !== undefined && rawPicker !== null && typeof rawPicker !== 'boolean') return null;
    const rawStreaming = preferences['streamReplies'];
    if (rawStreaming !== undefined && rawStreaming !== null && typeof rawStreaming !== 'boolean') return null;
    const preference: ChatPreferencesView = {
      composerModelPicker: typeof rawPicker === 'boolean' ? rawPicker as boolean : null,
      streamReplies: typeof rawStreaming === 'boolean' ? rawStreaming as boolean : null,
    };
    const switches: string[] = ['shortReplies', 'unifiedInbox', 'notificationSounds', 'openLinksWithoutPrompt'];
    for (const key of switches) {
      const value = readOptionalBooleanValue(preferences, key);
      if (value === undefined) return null;
      if (value !== null) {
        if (key === 'shortReplies') preference.shortReplies = value;
        if (key === 'unifiedInbox') preference.unifiedInbox = value;
        if (key === 'notificationSounds') preference.notificationSounds = value;
        if (key === 'openLinksWithoutPrompt') preference.openLinksWithoutPrompt = value;
      }
    }
    result.chatPreferences = preference;
  }
  const maxBytes = record['maxUploadSizeBytes'];
  if (typeof maxBytes === 'number' && Number.isSafeInteger(maxBytes) && (maxBytes as number) > 0) {
    result.maxUploadSizeBytes = maxBytes as number;
  }
  const maxCount = record['maxAttachmentsPerMessage'];
  if (typeof maxCount === 'number' && Number.isSafeInteger(maxCount) && (maxCount as number) > 0) {
    result.maxAttachmentsPerMessage = maxCount as number;
  }
  return result;
}

export function decodeSpaceNavigation(json: Object | null): SpaceNavigationView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const current = asRecord(record['current']);
  if (current === null) {
    return null;
  }
  const id = readString(current, 'id');
  const name = readString(current, 'name');
  if (id === null || !id || name === null) {
    return null;
  }
  const result: SpaceNavigationView = { currentId: id, currentName: name };
  return result;
}

/** spaces/list's Space list, row by row: a missing or non-array field fails whole; a row without
 *  a non-empty id or a name is dropped, like the roster rows. */
export function decodeSpaceSummaries(json: Object | null): SpaceSummaryView[] | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const rows = record['spaces'];
  if (!Array.isArray(rows)) {
    return null;
  }
  const spaces: SpaceSummaryView[] = [];
  for (const item of rows as Object[]) {
    const row = asRecord(item);
    if (row === null) {
      continue;
    }
    const id = readString(row, 'id');
    const name = readString(row, 'name');
    if (id === null || !id || name === null) {
      continue;
    }
    const summary: SpaceSummaryView = { id: id, name: name };
    const organizationId = readOptionalText(row, 'inboxOrganizationId');
    if (organizationId === undefined) continue;
    const organization = asRecord(row['inboxOrganization']);
    const nestedId = organization === null ? null : readOptionalText(organization, 'id');
    const nestedName = organization === null ? null : readOptionalText(organization, 'name');
    if (nestedId === undefined || nestedName === undefined) continue;
    const resolvedOrganization = organizationId ?? nestedId;
    if (resolvedOrganization !== null) summary.inboxOrganizationId = resolvedOrganization;
    if (nestedName !== null) summary.inboxOrganizationName = nestedName;
    spaces.push(summary);
  }
  return spaces;
}

/** snoozedUntil is nullable-optional: absent or null means not snoozed; a non-string is a failure. */
function readSnoozed(record: Record<string, Object>): string | null | undefined {
  const value = record['snoozedUntil'];
  if (value === undefined || value === null) {
    return null;
  }
  return typeof value === 'string' ? value as string : undefined;
}

/** autoSpeak is optional: an older server sends no such field, and a bot without it does not
 *  read aloud; a value of another type still fails the row. */
function readAutoSpeak(record: Record<string, Object>): boolean | undefined {
  const value = record['autoSpeak'];
  if (value === undefined || value === null) {
    return false;
  }
  return typeof value === 'boolean' ? value as boolean : undefined;
}

export function decodeBot(json: Object | null): BotView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const id = readString(record, 'id');
  const name = readString(record, 'name');
  const color = readString(record, 'color');
  const pinned = readBoolean(record, 'pinned');
  const unread = readBoolean(record, 'unread');
  const preview = readString(record, 'preview');
  const status = readString(record, 'status');
  const updatedAt = readString(record, 'updatedAt');
  const snoozedUntil = readSnoozed(record);
  const autoSpeak = readAutoSpeak(record);
  if (id === null || !id || name === null || color === null || pinned === null || unread === null
    || preview === null || status === null || updatedAt === null || snoozedUntil === undefined
    || autoSpeak === undefined) {
    return null;
  }
  const result: BotView = {
    id: id, name: name, color: color, pinned: pinned, unread: unread, preview: preview,
    status: status, updatedAt: updatedAt, snoozedUntil: snoozedUntil, autoSpeak: autoSpeak,
    spaceId: readOptionalText(record, 'spaceId') ?? '', sectionId: readOptionalText(record, 'sectionId') ?? null,
    notifyOnFinish: readOptionalBooleanValue(record, 'notifyOnFinish') ?? null,
    threadId: readOptionalText(record, 'threadId') ?? null,
  };
  const canEdit = readOptionalBooleanValue(record, 'canEdit');
  if (canEdit === undefined) return null;
  if (canEdit !== null) result.canEdit = canEdit;
  const modelProvider = readOptionalText(record, 'modelProvider');
  const modelId = readOptionalText(record, 'modelId');
  const modelCredentialId = readOptionalText(record, 'modelCredentialId');
  const thinkingLevel = readOptionalText(record, 'thinkingLevel');
  const avatarSet = readOptionalText(record, 'avatarSet');
  if (modelProvider === undefined || modelId === undefined || modelCredentialId === undefined
    || thinkingLevel === undefined || avatarSet === undefined) return null;
  result.modelProvider = modelProvider;
  result.modelId = modelId;
  result.modelCredentialId = modelCredentialId;
  result.thinkingLevel = thinkingLevel;
  if (avatarSet !== null) result.avatarSet = avatarSet;
  return result;
}

export function decodeGroup(json: Object | null): GroupView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const id = readString(record, 'id');
  const name = readString(record, 'name');
  const pinned = readBoolean(record, 'pinned');
  const unread = readBoolean(record, 'unread');
  const preview = readString(record, 'preview');
  const updatedAt = readString(record, 'updatedAt');
  const snoozedUntil = readSnoozed(record);
  if (id === null || !id || name === null || pinned === null || unread === null || preview === null
    || updatedAt === null || snoozedUntil === undefined) {
    return null;
  }
  const result: GroupView = {
    id: id, name: name, pinned: pinned, unread: unread, preview: preview,
    updatedAt: updatedAt, snoozedUntil: snoozedUntil,
    spaceId: readOptionalText(record, 'spaceId') ?? '', sectionId: readOptionalText(record, 'sectionId') ?? null,
    members: [],
  };
  // Stricter than canEdit in decodeBot, as GroupSchema is: this gates a destructive action, so
  // only an absent field reads as allowed; a null or another type fails the row.
  const canDelete = record['canDelete'];
  if (canDelete !== undefined) {
    if (typeof canDelete !== 'boolean') return null;
    result.canDelete = canDelete as boolean;
  }
  return result;
}

/** A list of rows: a non-array fails; a row that cannot decode is dropped, not fatal (per-entry). */
export function decodeRows<T>(json: Object | null, decode: (item: Object | null) => T | null): T[] | null {
  if (json === null || json === undefined || !Array.isArray(json)) {
    return null;
  }
  const rows: T[] = [];
  for (const item of json as Object[]) {
    const row = decode(item);
    if (row !== null) {
      rows.push(row);
    }
  }
  return rows;
}

export function decodeBotList(json: Object | null): BotView[] | null {
  return decodeRows(json, decodeBot);
}

export function decodeGroupList(json: Object | null): GroupView[] | null {
  return decodeRows(json, decodeGroup);
}

/** spaces/list roster: current.bots + current.groups. Identity stays with decodeSpaceNavigation.
 *  The group rows decode with the caller's reader: the inbox's, or the settings one that also
 *  reads each group's members. */
export function decodeRoster(json: Object | null,
  decodeGroups: (value: Object | null) => GroupView[] | null = decodeGroupList): RosterView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const current = asRecord(record['current']);
  if (current === null) {
    return null;
  }
  const bots = decodeBotList(current['bots']);
  const groups = decodeGroups(current['groups']);
  if (bots === null || groups === null) {
    return null;
  }
  const result: RosterView = { bots: bots, groups: groups };
  return result;
}

/** archive/restore answer: {ok:true}. */
export function decodeOk(json: Object | null): boolean {
  const record = asRecord(json);
  return record !== null && record['ok'] === true;
}

/**
 * GET /api/auth/capabilities. Modern servers send passwordAuth/sso; pre-SSO servers omit both
 * and only had credential accounts (legacyAuthCapabilitiesSchema: passwordAuth true, sso null).
 * providers wins when present, including an empty list; otherwise sso alone (signInProviders).
 */
export function decodeAuthCapabilities(json: Object | null): AuthCapabilitiesView | null {
  const record = asRecord(json);
  if (record === null) {
    return null;
  }
  const passwordReset = readBoolean(record, 'passwordReset');
  const resetUrl = readNullableString(record, 'resetUrl');
  if (passwordReset === null || resetUrl === undefined) {
    return null;
  }
  const passwordAuthRaw = readBoolean(record, 'passwordAuth');
  const passwordAuth = passwordAuthRaw === null ? true : passwordAuthRaw;
  const emailCodeRaw = readBoolean(record, 'emailCode');
  const emailCode = emailCodeRaw === null ? false : emailCodeRaw;
  // Optional: older servers omit it, and a mistyped value reads as its absence (open).
  const registrationOpenRaw = readBoolean(record, 'registrationOpen');
  const registrationOpen = registrationOpenRaw === null ? true : registrationOpenRaw;
  let ssoName: string | null = null;
  const sso = asRecord(record['sso']);
  if (sso !== null) {
    const ssoNameRaw = readString(sso, 'name');
    if (ssoNameRaw === null || !ssoNameRaw) {
      return null;
    }
    ssoName = ssoNameRaw;
  }
  const providers: SignInProviderView[] = [];
  const providersRaw = record['providers'];
  if (providersRaw !== undefined && providersRaw !== null) {
    if (!Array.isArray(providersRaw)) {
      return null;
    }
    for (const item of providersRaw as Object[]) {
      const provider = asRecord(item);
      if (provider === null) {
        return null;
      }
      const id = readString(provider, 'id');
      const name = readString(provider, 'name');
      if (id === null || !id || name === null || !name) {
        return null;
      }
      const presentation = readPresentation(provider);
      // A presentation that does not match the wire schema fails its own row only.
      if (presentation === undefined) {
        continue;
      }
      const view: SignInProviderView = {
        id: id, name: name, variant: presentation[0], mark: presentation[1],
      };
      providers.push(view);
    }
  } else if (ssoName !== null) {
    const legacy: SignInProviderView = { id: 'oidc', name: ssoName, variant: null, mark: null };
    providers.push(legacy);
  }
  const result: AuthCapabilitiesView = {
    passwordAuth: passwordAuth,
    passwordReset: passwordReset,
    resetUrl: resetUrl,
    emailCode: emailCode,
    registrationOpen: registrationOpen,
    ssoName: ssoName,
    providers: providers,
  };
  return result;
}

/** An optional boolean flag: absent or null reads false; a value of another type fails the row. */
function readOptionalFlag(record: Record<string, Object>, key: string): boolean | undefined {
  const value = record[key];
  if (value === undefined || value === null) {
    return false;
  }
  return typeof value === 'boolean' ? value as boolean : undefined;
}

/** An optional boolean whose absence stays distinct from false; undefined means a bad wire value. */
export function readOptionalBooleanValue(record: Record<string, Object>, key: string): boolean | null
  | undefined {
  const value = record[key];
  if (value === undefined || value === null) return null;
  return typeof value === 'boolean' ? value as boolean : undefined;
}

/** An optional finite number; undefined means a bad wire value. */
export function readOptionalNumberValue(record: Record<string, Object>, key: string): number | null
  | undefined {
  const value = record[key];
  if (value === undefined || value === null) return null;
  return typeof value === 'number' && Number.isFinite(value as number) ? value as number : undefined;
}

/** An optional string list; undefined means a bad wire value. */
export function readOptionalStringList(record: Record<string, Object>, key: string): string[] | null
  | undefined {
  const raw = record[key];
  if (raw === undefined || raw === null) return null;
  if (!Array.isArray(raw)) return undefined;
  const values: string[] = [];
  for (const item of raw as Object[]) {
    if (typeof item !== 'string') return undefined;
    values.push(item as string);
  }
  return values;
}

function decodeSignInSetup(value: Object | undefined): ModelSignInSetupView | null | undefined {
  if (value === undefined || value === null) return null;
  const record = asRecord(value);
  if (record === null) return undefined;
  const label = readString(record, 'label');
  const target = readString(record, 'url');
  const note = readOptionalText(record, 'note');
  if (label === null || target === null || !target.startsWith('https://') || note === undefined) {
    return undefined;
  }
  const result: ModelSignInSetupView = { label: label, url: target };
  if (note !== null) result.note = note;
  return result;
}

function decodeDefaultCapabilities(value: Object | undefined): ModelDefaultCapabilitiesView | null
  | undefined {
  if (value === undefined || value === null) return null;
  const record = asRecord(value);
  if (record === null) return undefined;
  const images = readOptionalBooleanValue(record, 'images');
  const reasoning = readOptionalBooleanValue(record, 'reasoning');
  const levels = readOptionalStringList(record, 'thinkingLevels');
  if (images === undefined || reasoning === undefined || levels === undefined) return undefined;
  const result: ModelDefaultCapabilitiesView = {};
  if (images !== null) result.images = images;
  if (reasoning !== null) result.reasoning = reasoning;
  if (levels !== null) result.thinkingLevels = levels;
  return result;
}

function decodeEndpointPresets(value: Object | undefined): CompatibleEndpointPresetView[] | null
  | undefined {
  if (value === undefined || value === null) return null;
  if (!Array.isArray(value)) return undefined;
  const presets: CompatibleEndpointPresetView[] = [];
  for (const item of value as Object[]) {
    const record = asRecord(item);
    if (record === null) return undefined;
    const id = readOptionalText(record, 'id');
    const name = readString(record, 'name');
    const baseUrl = readString(record, 'baseUrl');
    const publicModels = readOptionalBooleanValue(record, 'publicModels');
    const apiProtocol = readOptionalText(record, 'apiProtocol');
    if (id === undefined || name === null || baseUrl === null || publicModels === undefined
      || apiProtocol === undefined) return undefined;
    const preset: CompatibleEndpointPresetView = { name: name, baseUrl: baseUrl };
    if (id !== null) preset.id = id;
    if (publicModels !== null) preset.publicModels = publicModels;
    if (apiProtocol !== null) preset.apiProtocol = apiProtocol;
    presets.push(preset);
  }
  return presets;
}

/** One models/list entry (M4 display, M9/B01 connection forms): the consumed fields. providerName
 * is optional (older servers and ordinary chat connections omit it); a non-string is a failure.
 * recommended marks the provider's preselected model; auth is api-key | oauth | both, absent
 * reading as an API key; placeholder marks a catalog stand-in, not a real model. */
export interface ModelSignInSetupView {
  label: string;
  url: string;
  note?: string;
}

export interface CompatibleEndpointPresetView {
  id?: string;
  name: string;
  baseUrl: string;
  publicModels?: boolean;
  apiProtocol?: string;
}

export interface ModelDefaultCapabilitiesView {
  images?: boolean;
  reasoning?: boolean;
  thinkingLevels?: string[];
}

export interface ModelCatalogEntryView {
  provider: string;
  id: string;
  label: string;
  providerName: string | null;
  recommended: boolean;
  auth: string | null;
  placeholder: boolean;
  protocol?: string;
  credentialIds?: string[];
  managed?: boolean;
  creditOfferingId?: string;
  offeringLabel?: string;
  subscriptionName?: string;
  subscriptionNameId?: string;
  oauthLabel?: string;
  keyPlaceholder?: string;
  signIn?: string;
  signInSetup?: ModelSignInSetupView;
  cliSignInCommand?: string;
  reasoning?: boolean;
  thinkingLevels?: string[];
  defaultCapabilities?: ModelDefaultCapabilitiesView;
  images?: boolean;
  contextWindow?: number;
  maxTokens?: number;
  routingFields?: string[];
  dataRetentionControl?: boolean;
  endpointPresets?: CompatibleEndpointPresetView[];
  live?: boolean;
}

export function decodeModelCatalogEntry(json: Object | null): ModelCatalogEntryView | null {
  const record = asRecord(json);
  if (record === null) return null;
  const provider = readString(record, 'provider');
  const id = readString(record, 'id');
  const label = readString(record, 'label');
  const providerName = readOptionalText(record, 'providerName');
  const recommended = readOptionalFlag(record, 'recommended');
  const placeholder = readOptionalFlag(record, 'placeholder');
  const auth = readOptionalText(record, 'auth');
  const protocol = readOptionalText(record, 'protocol');
  const credentialIds = readOptionalStringList(record, 'credentialIds');
  const managed = readOptionalBooleanValue(record, 'managed');
  const creditOfferingId = readOptionalText(record, 'creditOfferingId');
  const offeringLabel = readOptionalText(record, 'offeringLabel');
  const subscriptionName = readOptionalText(record, 'subscriptionName');
  const subscriptionNameId = readOptionalText(record, 'subscriptionNameId');
  const oauthLabel = readOptionalText(record, 'oauthLabel');
  const keyPlaceholder = readOptionalText(record, 'keyPlaceholder');
  const signIn = readOptionalText(record, 'signIn');
  const signInSetup = decodeSignInSetup(record['signInSetup']);
  const reasoning = readOptionalBooleanValue(record, 'reasoning');
  const thinkingLevels = readOptionalStringList(record, 'thinkingLevels');
  const defaultCapabilities = decodeDefaultCapabilities(record['defaultCapabilities']);
  const images = readOptionalBooleanValue(record, 'images');
  const contextWindow = readOptionalNumberValue(record, 'contextWindow');
  const maxTokens = readOptionalNumberValue(record, 'maxTokens');
  const routingFields = readOptionalStringList(record, 'routingFields');
  const dataRetentionControl = readOptionalBooleanValue(record, 'dataRetentionControl');
  const endpointPresets = decodeEndpointPresets(record['endpointPresets']);
  const live = readOptionalBooleanValue(record, 'live');
  let cliSignInCommand: string | null = null;
  const rawCli = record['cliSetup'];
  if (rawCli !== undefined && rawCli !== null) {
    const cli = asRecord(rawCli);
    if (cli === null) return null;
    cliSignInCommand = readString(cli, 'signInCommand');
    if (cliSignInCommand === null) return null;
  }
  if (provider === null || !provider || id === null || !id || label === null
    || providerName === undefined || recommended === undefined || placeholder === undefined
    || auth === undefined || protocol === undefined || credentialIds === undefined
    || managed === undefined || creditOfferingId === undefined || offeringLabel === undefined
    || subscriptionName === undefined || subscriptionNameId === undefined
    || oauthLabel === undefined || keyPlaceholder === undefined
    || signIn === undefined || signInSetup === undefined || reasoning === undefined
    || thinkingLevels === undefined || defaultCapabilities === undefined || images === undefined
    || contextWindow === undefined || maxTokens === undefined || routingFields === undefined
    || dataRetentionControl === undefined || endpointPresets === undefined || live === undefined) {
    return null;
  }
  const result: ModelCatalogEntryView = {
    provider: provider, id: id, label: label, providerName: providerName,
    recommended: recommended, auth: auth, placeholder: placeholder,
  };
  if (protocol !== null) result.protocol = protocol;
  if (credentialIds !== null) result.credentialIds = credentialIds;
  if (managed !== null) result.managed = managed;
  if (creditOfferingId !== null) result.creditOfferingId = creditOfferingId;
  if (offeringLabel !== null) result.offeringLabel = offeringLabel;
  if (subscriptionName !== null) result.subscriptionName = subscriptionName;
  if (subscriptionNameId !== null) result.subscriptionNameId = subscriptionNameId;
  if (oauthLabel !== null) result.oauthLabel = oauthLabel;
  if (keyPlaceholder !== null) result.keyPlaceholder = keyPlaceholder;
  if (signIn !== null) result.signIn = signIn;
  if (signInSetup !== null) result.signInSetup = signInSetup;
  if (cliSignInCommand !== null) result.cliSignInCommand = cliSignInCommand;
  if (reasoning !== null) result.reasoning = reasoning;
  if (thinkingLevels !== null) result.thinkingLevels = thinkingLevels;
  if (defaultCapabilities !== null) result.defaultCapabilities = defaultCapabilities;
  if (images !== null) result.images = images;
  if (contextWindow !== null) result.contextWindow = contextWindow;
  if (maxTokens !== null) result.maxTokens = maxTokens;
  if (routingFields !== null) result.routingFields = routingFields;
  if (dataRetentionControl !== null) result.dataRetentionControl = dataRetentionControl;
  if (endpointPresets !== null) result.endpointPresets = endpointPresets;
  if (live !== null) result.live = live;
  return result;
}

/** models/list: a non-array fails; an entry that cannot decode is dropped, not fatal (per-entry). */
export function decodeModelCatalog(json: Object | null): ModelCatalogEntryView[] | null {
  return decodeRows(json, decodeModelCatalogEntry);
}
