// Computer wire decoding and UI-independent rules, aligned with contracts/computers and mobile/lib/computers.
import { url } from '@kit.ArkTS';
import { asRecord, readBoolean, readNumber, readOptionalText, readString } from '../../contract/decode';
import type { ThreadSnapshot } from '../../thread/thread-snapshot';

export const COMPUTER_LIFECYCLE_TIMEOUT_MS = 120_000;
export const SCREEN_URL_OPEN_ATTEMPTS = 5;
export const SCREEN_URL_RETRY_DELAY_MS = 400;
export const COMPUTER_HEARTBEAT_MS = 60_000;
export const COMPUTER_CONTROL_HEARTBEAT_MS = 15_000;
export const SCREEN_RECONNECT_DELAY_MS = 1_000;
export const SCREEN_RECONNECT_TRIES = 3;
export const SCREEN_RECONNECT_STABLE_MS = 5_000;
export const SCREEN_RECONNECT_WAIT_MS = 15_000;
export const SCREEN_RECONNECT_PROBE_MS = 1_000;
export const SCREEN_PAGE_TIMEOUT_MS = 15_000;
export const SCREEN_URL_RENEW_MS = 50 * 60_000;
// apps/mobile/lib/computers/computer-refresh.ts schedule(): the mounted status poll interval.
export const COMPUTER_STATUS_REFRESH_MS = 2_000;
export const DELETE_KEY_PRESS_MS = 50;

export interface ComputerStatusView {
  /** Undefined means timed holds are unavailable; null means automatic sleep. */
  awakeUntil?: string | null;
  botId: string;
  computerId?: string;
  mode: string;
  kind: string;
  state: string;
  controlHolder: string;
  controlBotId: string | null;
  takeoverRequested: boolean;
  screenAvailable: boolean;
  screenWidth: number;
  screenHeight: number;
  homeRevision: string | null;
  busyBotName: string | null;
  canUpdate: boolean;
  terminalAvailable: boolean;
  shared?: boolean;
  controlledByOther?: boolean;
  repairBlocked?: boolean;
  controlLeaseId?: string;
  diskFullPercent?: number;
}

export function computerRepairAction(status: ComputerStatusView): string {
  return status.canUpdate ? 'recover' : 'reset';
}

export function computerRepairBlocked(status: ComputerStatusView): boolean {
  return Boolean(status.repairBlocked || status.busyBotName || status.controlledByOther);
}

export interface ComputerScreenView {
  url: string | null;
}

export interface ComputerLeaseView {
  leaseId: string;
  expiresAt: string;
}

export interface ComputerPreviewView {
  image: string | null;
}

/** Shared RPC payload builders; contract tests validate every result with the real input schema. */
export function computerTargetBody(botId: string): Record<string, Object> {
  const body: Record<string, Object> = {};
  body['botId'] = botId;
  return body;
}

export function computerReleaseBody(botId: string, reason?: string, runId?: string,
  leaseId?: string): Record<string, Object> {
  const body = computerTargetBody(botId);
  if (reason !== undefined) body['reason'] = reason;
  if (runId !== undefined) body['runId'] = runId;
  if (leaseId !== undefined) body['leaseId'] = leaseId;
  return body;
}

export function computerPreviewBody(botId: string, runId: string): Record<string, Object> {
  const body = computerTargetBody(botId);
  if (runId) body['runId'] = runId;
  return body;
}

export function computerModeBody(botId: string, mode: string): Record<string, Object> {
  const body = computerTargetBody(botId);
  body['mode'] = mode;
  return body;
}

export function computerKeepAwakeBody(botId: string, computerId: string, hours: number): Record<string, Object> {
  const body = computerTargetBody(botId);
  body['computerId'] = computerId;
  body['hours'] = hours;
  return body;
}

export function computerHeartbeatBody(botId: string, leaseId: string, userInput: boolean): Record<string, Object> {
  const body = computerTargetBody(botId);
  if (leaseId) body['controlLeaseId'] = leaseId;
  if (userInput) body['userInput'] = true;
  return body;
}

export function computerCleanupBody(botId: string, text: string): Record<string, Object> {
  const body = computerTargetBody(botId);
  body['text'] = text;
  return body;
}

function requiredFields(record: Record<string, Object>): boolean {
  const state = readString(record, 'state');
  const mode = readString(record, 'mode');
  const holder = readString(record, 'controlHolder');
  const width = readNumber(record, 'screenWidth');
  const height = readNumber(record, 'screenHeight');
  const disk = record['diskFullPercent'];
  return readString(record, 'botId') !== null && readString(record, 'kind') !== null
    && mode !== null && (mode === 'team' || mode === 'dedicated')
    && state !== null && ['stopped', 'booting', 'running', 'suspended', 'error'].includes(state)
    && holder !== null && ['bot', 'user', 'none'].includes(holder)
    && readBoolean(record, 'takeoverRequested') !== null
    && readBoolean(record, 'screenAvailable') !== null
    && width !== null && Number.isInteger(width) && width > 0
    && height !== null && Number.isInteger(height) && height > 0
    && readBoolean(record, 'canUpdate') !== null && readBoolean(record, 'terminalAvailable') !== null
    && (disk === undefined || (typeof disk === 'number' && Number.isInteger(disk)
      && disk >= 0 && disk <= 100));
}

export function decodeComputerStatus(value: Object | null | undefined): ComputerStatusView | null {
  const record = asRecord(value);
  if (record === null || !requiredFields(record)) return null;
  const controlBotId = readOptionalText(record, 'controlBotId');
  const homeRevision = readOptionalText(record, 'homeRevision');
  const busyBotName = readOptionalText(record, 'busyBotName');
  if (controlBotId === undefined || homeRevision === undefined || busyBotName === undefined) return null;
  const status: ComputerStatusView = {
    botId: readString(record, 'botId')!, mode: readString(record, 'mode')!, kind: readString(record, 'kind')!,
    state: readString(record, 'state')!, controlHolder: readString(record, 'controlHolder')!,
    controlBotId: controlBotId, takeoverRequested: readBoolean(record, 'takeoverRequested')!,
    screenAvailable: readBoolean(record, 'screenAvailable')!, screenWidth: readNumber(record, 'screenWidth')!,
    screenHeight: readNumber(record, 'screenHeight')!, homeRevision: homeRevision,
    busyBotName: busyBotName, canUpdate: readBoolean(record, 'canUpdate')!,
    terminalAvailable: readBoolean(record, 'terminalAvailable')!,
  };
  const awakeUntil = record['awakeUntil'];
  if (awakeUntil !== undefined && awakeUntil !== null && typeof awakeUntil !== 'string') return null;
  if (awakeUntil !== undefined) status.awakeUntil = awakeUntil === null ? null : awakeUntil as string;
  const computerId = readOptionalText(record, 'computerId');
  const leaseId = readOptionalText(record, 'controlLeaseId');
  if (computerId === undefined || leaseId === undefined) return null;
  if (computerId !== null) status.computerId = computerId;
  if (leaseId !== null) status.controlLeaseId = leaseId;
  for (const key of ['shared', 'controlledByOther', 'repairBlocked']) {
    const raw = record[key];
    if (raw !== undefined && typeof raw !== 'boolean') return null;
    if (key === 'shared' && typeof raw === 'boolean') status.shared = raw as boolean;
    if (key === 'controlledByOther' && typeof raw === 'boolean') status.controlledByOther = raw as boolean;
    if (key === 'repairBlocked' && typeof raw === 'boolean') status.repairBlocked = raw as boolean;
  }
  const disk = record['diskFullPercent'];
  if (typeof disk === 'number') status.diskFullPercent = disk as number;
  return status;
}

export function decodeComputerScreen(value: Object | null | undefined): ComputerScreenView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const target = readOptionalText(record, 'url');
  if (target === undefined) return null;
  return { url: target };
}

export function decodeComputerLease(value: Object | null | undefined): ComputerLeaseView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const leaseId = readString(record, 'leaseId');
  const expiresAt = readString(record, 'expiresAt');
  return leaseId && expiresAt ? { leaseId: leaseId, expiresAt: expiresAt } : null;
}

export function decodeComputerPreview(value: Object | null | undefined): ComputerPreviewView | null {
  const record = asRecord(value);
  if (record === null) return null;
  const image = readOptionalText(record, 'image');
  return image === undefined ? null : { image: image };
}

export function copyComputerStatus(status: ComputerStatusView): ComputerStatusView {
  const copy: ComputerStatusView = {
    botId: status.botId, mode: status.mode, kind: status.kind, state: status.state,
    controlHolder: status.controlHolder, controlBotId: status.controlBotId,
    takeoverRequested: status.takeoverRequested, screenAvailable: status.screenAvailable,
    screenWidth: status.screenWidth, screenHeight: status.screenHeight, homeRevision: status.homeRevision,
    busyBotName: status.busyBotName, canUpdate: status.canUpdate, terminalAvailable: status.terminalAvailable,
  };
  if (status.awakeUntil !== undefined) copy.awakeUntil = status.awakeUntil;
  if (status.computerId !== undefined) copy.computerId = status.computerId;
  if (status.shared !== undefined) copy.shared = status.shared;
  if (status.controlledByOther !== undefined) copy.controlledByOther = status.controlledByOther;
  if (status.repairBlocked !== undefined) copy.repairBlocked = status.repairBlocked;
  if (status.controlLeaseId !== undefined) copy.controlLeaseId = status.controlLeaseId;
  if (status.diskFullPercent !== undefined) copy.diskFullPercent = status.diskFullPercent;
  return copy;
}

export function computerHasControl(status: ComputerStatusView | null, botId: string): boolean {
  return status?.controlHolder === 'user' && status.controlBotId === botId
    && status.controlledByOther !== true;
}

export function computerProfileState(status: ComputerStatusView | null): string {
  if (status?.state === 'running') return 'Running';
  if (status?.state === 'suspended') return 'Asleep';
  if (status?.state === 'error') return 'Error';
  return '';
}

export function computerTitle(status: ComputerStatusView | null): string {
  return status?.mode === 'dedicated' ? '{name}’s computer' : 'Team Computer';
}

export function computerControlText(status: ComputerStatusView | null): string {
  if (status?.busyBotName) return '{name} is using it';
  if (status?.state === 'suspended') return 'Asleep';
  return status?.mode === 'dedicated' ? '{name}’s computer' : 'Team Computer';
}

/** Returns a source msgid; the component resolves it at render time. */
export function computerPreviewMessage(state: string, booting: boolean): string {
  if (state === 'booting' || booting) return 'Booting live desktop…';
  if (state === 'running') return 'Connecting to the screen…';
  if (state === 'suspended') return 'Computer is asleep. Take control to wake it.';
  if (state === 'error') return 'Computer failed to boot';
  return 'Computer is stopped';
}

export function isComputerAllowanceUsed(message: string): boolean {
  return message.startsWith('No computer hours left.');
}

export function computerCanRetry(status: ComputerStatusView | null, booting: boolean,
  bootFailed: boolean, error: string): boolean {
  return !isComputerAllowanceUsed(error) && !booting && status?.state !== 'booting'
    && (bootFailed || status?.state === 'error');
}

export function computerCardLabel(state: string, canRelease: boolean): string {
  if (state === 'Needs you') return canRelease ? 'Needs you' : 'Waiting';
  return state;
}

export function computerCardCanAnswer(state: string, canRelease: boolean, botId: string,
  runId: string, readOnly: boolean): boolean {
  return state === 'Needs you' && canRelease && botId !== '' && runId !== '' && !readOnly;
}

/** The computer branch of core answerableAskMessageIds: only this user's waiting run is answerable. */
export function answerableComputerMessageIds(snapshot: ThreadSnapshot | null, userId: string): Set<string> {
  const answerable = new Set<string>();
  if (snapshot === null || userId === '') return answerable;
  const waitingOwnRunIds = new Set<string>();
  for (const run of snapshot.activeRuns) {
    if (run.status === 'waiting_takeover' && run.userId === userId) waitingOwnRunIds.add(run.id);
  }
  for (const message of snapshot.messages) {
    if (message.runId !== undefined && waitingOwnRunIds.has(message.runId)
      && message.blocks.some((block: Record<string, Object>): boolean => block['kind'] === 'computer')) {
      answerable.add(message.id);
    }
  }
  return answerable;
}

export interface ComputerCardReleaseRequest {
  state: string;
  canRelease: boolean;
  botId: string;
  runId: string;
  readOnly: boolean;
  reason: string;
}

export type ComputerCardReleaseSend = (body: Record<string, Object>) => Promise<Object>;

/** The action gate stays with the write so a direct callback cannot answer for someone else. */
export async function releaseComputerCard(request: ComputerCardReleaseRequest,
  send: ComputerCardReleaseSend): Promise<boolean> {
  if (!computerCardCanAnswer(request.state, request.canRelease, request.botId, request.runId,
    request.readOnly)) return false;
  await send(computerReleaseBody(request.botId, request.reason, request.runId));
  return true;
}

function loopback(host: string): boolean {
  const value = host.toLowerCase();
  return value === 'localhost' || value.endsWith('.localhost') || value === '[::1]' || value === '::1'
    || /^127\.\d+\.\d+\.\d+$/.test(value);
}

function privateHost(host: string): boolean {
  const value = host.toLowerCase();
  if (loopback(value) || value.endsWith('.local') || value === '10.0.2.2') return true;
  const parts = value.split('.');
  if (parts.length !== 4 || parts.some((part: string): boolean => !/^\d+$/.test(part))) return false;
  const a = Number(parts[0]);
  const b = Number(parts[1]);
  return a === 10 || (a === 192 && b === 168) || (a === 172 && b >= 16 && b <= 31)
    || (a === 100 && b >= 64 && b <= 127);
}

export function embeddableScreenUrl(target: string | null, apiBase: string): string | null {
  if (!target) return null;
  try {
    const parsed = url.URL.parseURL(target);
    const api = url.URL.parseURL(apiBase);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return null;
    if (api.protocol === 'https:' && isProxiedScreenPage(target)
      && (parsed.protocol === 'http:' || privateHost(parsed.hostname))) {
      return `${api.origin}${parsed.pathname}${parsed.search}${parsed.hash}`;
    }
    if (loopback(parsed.hostname) && !loopback(api.hostname)) parsed.hostname = api.hostname;
    if (parsed.protocol === 'http:' && !privateHost(parsed.hostname)) return null;
    return parsed.toString();
  } catch (err) {
    return null;
  }
}

export function screenStreamKey(target: string): string {
  try {
    const parsed = url.URL.parseURL(target);
    const match = parsed.pathname.match(/^\/novnc\/session\/(view|control)\/[^/]+(\/.*)?$/);
    if (match) return `${parsed.origin}/novnc/session/${match[1]}${match[2] ?? ''}`;
    const viewOnly = parsed.params.get('view_only');
    return `${parsed.origin}${parsed.pathname}${viewOnly === null ? '' : `?view_only=${viewOnly}`}`;
  } catch (err) {
    return target;
  }
}

export function retainScreenSource(held: string, next: string, now: number): string {
  if (screenStreamKey(held) !== screenStreamKey(next)) return next;
  const heldExpires = screenCapabilityExpiresAt(held);
  const nextExpires = screenCapabilityExpiresAt(next);
  if (heldExpires !== null && nextExpires !== null && nextExpires > heldExpires
    && heldExpires - now <= SCREEN_CAPABILITY_TTL_MS - SCREEN_URL_RENEW_MS + 5 * 60_000) return next;
  return held;
}

const SCREEN_CAPABILITY_TTL_MS = 60 * 60_000;

function screenCapabilityExpiresAt(target: string): number | null {
  try {
    const match = url.URL.parseURL(target).pathname.match(/^\/novnc\/session\/(?:view|control)\/(\d+)\./);
    if (!match) return null;
    const expiresAt = Number(match[1]);
    return Number.isSafeInteger(expiresAt) ? expiresAt : null;
  } catch (err) {
    return null;
  }
}

export function screenRenewReadAt(target: string | null, readAt: number): number {
  const expiresAt = target === null ? null : screenCapabilityExpiresAt(target);
  return expiresAt === null ? readAt : expiresAt - SCREEN_CAPABILITY_TTL_MS;
}

/** A visible desktop keeps its document across token rotation; a hidden one forgets it. */
export function nextLoadedScreenUrl(held: string | null, next: string | null,
  visible: boolean, now: number): string | null {
  if (!visible || !next) return null;
  return held === null ? next : retainScreenSource(held, next, now);
}

/** ArkWeb accepts origin wildcards for domains, but IP sources require an exact URL. */
export function computerScriptRules(target: string): string[] {
  try {
    const parsed = url.URL.parseURL(target);
    const ip = /^\d+\.\d+\.\d+\.\d+$/.test(parsed.hostname) || parsed.hostname.includes(':');
    return [ip ? parsed.origin : `${parsed.origin}/*`];
  } catch (err) {
    return [];
  }
}

export function isProxiedScreenPage(target: string): boolean {
  try {
    return url.URL.parseURL(target).pathname.startsWith('/novnc/session/');
  } catch (err) {
    return false;
  }
}

export function screenProbeUrl(target: string): string {
  const split = target.split('#');
  const base = split[0] ?? target;
  const joined = `${base}${base.includes('?') ? '&' : '?'}rakazo_probe=1`;
  return split.length > 1 ? `${joined}#${split.slice(1).join('#')}` : joined;
}

function screenStreamBase(target: string): string | null {
  try {
    const parsed = url.URL.parseURL(target);
    const match = parsed.pathname.match(/^(\/novnc\/session\/(?:view|control)\/)[^/]+/);
    if (match) return `${parsed.origin}${match[1]}`;
    return null;
  } catch (err) {
    return null;
  }
}

export function fromScreenPage(pageUrl: string, screenUrl: string, loadedPageUrl: string | null = null): boolean {
  try {
    if (pageUrl === 'null') {
      const loadedBase = loadedPageUrl ? screenStreamBase(loadedPageUrl) : null;
      const screenBase = screenStreamBase(screenUrl);
      return isProxiedScreenPage(screenUrl) && loadedBase !== null && loadedBase === screenBase;
    }
    return pageUrl !== '' && url.URL.parseURL(pageUrl).origin === url.URL.parseURL(screenUrl).origin;
  } catch (err) {
    return false;
  }
}

export interface ComputerBridgeEnvelope {
  pageUrl: string;
  data: string;
}

/** Decode the message envelope produced by the injected ReactNativeWebView.postMessage shim. */
export function decodeComputerBridgeEnvelope(raw: string): ComputerBridgeEnvelope | null {
  try {
    const message = JSON.parse(raw) as Record<string, Object>;
    if (message === null || typeof message !== 'object' || Array.isArray(message)) return null;
    const keys = Object.keys(message);
    if (keys.length !== 2 || keys.indexOf('pageUrl') < 0 || keys.indexOf('data') < 0) return null;
    const pageUrl = message['pageUrl'];
    const data = message['data'];
    if (typeof pageUrl !== 'string' || typeof data !== 'string') return null;
    return { pageUrl, data };
  } catch (err) {
    return null;
  }
}

/** Return the inner message when it came from the screen page itself, or null to drop it. */
export function trustedComputerBridgeMessage(
  raw: string,
  bridgeFrame: string,
  screenUrl: string,
  loadedPageUrl: string | null = null,
): string | null {
  // Concrete native frame URLs are authoritative; envelopes only bridge pre-commit transients.
  const transient = bridgeFrame === '' || bridgeFrame === 'about:blank';
  if (!transient && !fromScreenPage(bridgeFrame, screenUrl, loadedPageUrl)) return null;
  const envelope = decodeComputerBridgeEnvelope(raw);
  if (transient) {
    return envelope !== null && fromScreenPage(envelope.pageUrl, screenUrl, loadedPageUrl)
      ? envelope.data
      : null;
  }
  if (envelope !== null && !fromScreenPage(envelope.pageUrl, screenUrl, loadedPageUrl)) return null;
  return envelope !== null ? envelope.data : raw;
}

export type ComputerScreenState = 'loading' | 'connecting' | 'connected' | 'failed' | 'disconnected';

/** Only the exact one-key screen-state message is advisory; all other messages belong to the keyboard. */
export function screenPageState(data: string): ComputerScreenState | null {
  try {
    const message = JSON.parse(data) as Record<string, Object>;
    if (message === null || typeof message !== 'object' || Array.isArray(message)) return null;
    const keys = Object.keys(message);
    if (keys.length !== 1 || keys[0] !== 'rakazoScreen') return null;
    const state = message['rakazoScreen'];
    return state === 'loading' || state === 'connecting' || state === 'connected'
      || state === 'failed' || state === 'disconnected' ? state as ComputerScreenState : null;
  } catch (err) {
    return null;
  }
}

/** Exact port of core createScreenReconnect's budget; now is injected by callers and tests. */
export class ComputerReconnect {
  private connected = false;
  private reconnecting = false;
  private freshLoad = false;
  private tries = 0;
  private connectedAt: number | undefined = undefined;

  loaded(): void {
    this.connected = false;
    this.freshLoad = true;
  }

  reset(): void {
    this.connected = false;
    this.reconnecting = false;
    this.freshLoad = false;
    this.tries = 0;
    this.connectedAt = undefined;
  }

  delayMs(): number {
    return SCREEN_RECONNECT_DELAY_MS * 2 ** Math.max(0, this.tries - 1);
  }

  report(state: ComputerScreenState, now: number): string {
    if (state === 'connected') {
      if (!this.connected) this.connectedAt = now;
      this.connected = true;
      this.reconnecting = false;
      this.freshLoad = false;
      return 'none';
    }
    if (state !== 'disconnected' && state !== 'failed') return 'none';
    if (this.connected) {
      this.connected = false;
      this.reconnecting = true;
      this.freshLoad = false;
      const stable = this.connectedAt !== undefined && now - this.connectedAt >= SCREEN_RECONNECT_STABLE_MS;
      this.tries = stable ? 1 : this.tries + 1;
      return this.tries <= SCREEN_RECONNECT_TRIES ? 'reconnect' : 'error';
    }
    if (!this.reconnecting) return 'error';
    if (!this.freshLoad) return this.tries <= SCREEN_RECONNECT_TRIES ? 'reconnect' : 'error';
    this.freshLoad = false;
    this.tries += 1;
    return this.tries <= SCREEN_RECONNECT_TRIES ? 'reconnect' : 'error';
  }
}

export type ComputerKeyName = 'Escape' | 'Tab' | 'Return' | 'Backspace' | 'ArrowLeft' | 'ArrowUp'
  | 'ArrowRight' | 'ArrowDown';

export interface ComputerKeyboardCommand {
  type: string;
  text?: string;
  count?: number;
  name?: ComputerKeyName;
  control?: boolean;
}

export interface ComputerKeyboardChanges {
  backspaces: number;
  text: string;
}

export function computerKeyboardChanges(oldValue: string, newValue: string): ComputerKeyboardChanges {
  let prefix = 0;
  for (const character of oldValue) {
    if (character.codePointAt(0) !== newValue.codePointAt(prefix)) break;
    prefix += character.length;
  }
  return { backspaces: Array.from(oldValue.slice(prefix)).length, text: newValue.slice(prefix) };
}

function keyCommand(name: ComputerKeyName, control: boolean): ComputerKeyboardCommand {
  return control ? { type: 'key', name: name, control: true } : { type: 'key', name: name };
}

export function commandsForKeyboardChange(changes: ComputerKeyboardChanges,
  control: boolean): ComputerKeyboardCommand[] {
  const commands: ComputerKeyboardCommand[] = [];
  let controlPending = control;
  if (changes.backspaces > 0) {
    if (controlPending) {
      commands.push(keyCommand('Backspace', true));
      controlPending = false;
      if (changes.backspaces > 1) commands.push({ type: 'backspace', count: changes.backspaces - 1 });
    } else {
      commands.push({ type: 'backspace', count: changes.backspaces });
    }
  }
  let plain = '';
  const flush = (): void => {
    if (!plain) return;
    commands.push({ type: 'text', text: plain });
    plain = '';
  };
  const characters = Array.from(changes.text);
  for (let index = 0; index < characters.length; index += 1) {
    const character = characters[index] ?? '';
    if (character === '\r' || character === '\n') {
      if (character === '\r' && characters[index + 1] === '\n') index += 1;
      flush();
      commands.push(keyCommand('Return', controlPending));
      controlPending = false;
    } else if (controlPending) {
      flush();
      commands.push({ type: 'char', text: character, control: true });
      controlPending = false;
    } else {
      plain += character;
    }
  }
  flush();
  return commands;
}

function scriptJson(value: Object): string {
  return JSON.stringify(value).replace(/</g, '\\u003c').replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029');
}

export function computerKeyboardScript(command: ComputerKeyboardCommand): string {
  return `window.rakazoComputerKeyboard?.run(${scriptJson(command)});true;`;
}

export const COMPUTER_KEYBOARD_READY_MESSAGE = 'rakazo-computer-keyboard-ready';
export const NATIVE_COMPUTER_KEYBOARD_BOOT = 'window.__rakazoNativeKeys=true;true;';

export function computerKeyboardReadyProbe(session: string): string {
  const message = scriptJson(`${COMPUTER_KEYBOARD_READY_MESSAGE}:${session}`);
  return `(function(){var left=300;function tick(){var bridge=window.rakazoComputerKeyboard;if(bridge&&typeof bridge.run==="function"&&window.ReactNativeWebView){window.ReactNativeWebView.postMessage(${message});return;}left-=1;if(left>0)setTimeout(tick,100);}tick();})();true;`;
}

export function isComputerKeyboardReadyMessage(data: string, session: string): boolean {
  return data === `${COMPUTER_KEYBOARD_READY_MESSAGE}:${session}`;
}

/** Queues keyboard commands until the loaded screen installs its bridge. */
export class ComputerKeyboardBridge {
  private accepting = false;
  private pending: ComputerKeyboardCommand[] = [];
  private sender: ((command: ComputerKeyboardCommand) => void) | null = null;

  attach(sender: (command: ComputerKeyboardCommand) => void): void {
    this.sender = sender;
  }

  detach(sender: (command: ComputerKeyboardCommand) => void): void {
    if (this.sender === sender) this.sender = null;
  }

  reset(): void {
    this.accepting = false;
    this.pending = [];
  }

  push(command: ComputerKeyboardCommand): ComputerKeyboardCommand[] {
    if (!this.accepting || this.sender === null) {
      this.pending.push(command);
      return [];
    }
    this.sender(command);
    return [command];
  }

  ready(): ComputerKeyboardCommand[] {
    if (this.accepting) return [];
    this.accepting = true;
    const flushed = this.pending.slice();
    this.pending = [];
    if (this.sender !== null) {
      for (const command of flushed) this.sender(command);
    }
    return flushed;
  }

  isReady(): boolean {
    return this.accepting && this.sender !== null;
  }
}
