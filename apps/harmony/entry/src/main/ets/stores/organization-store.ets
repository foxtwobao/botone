// OrganizationStore (B13): every organization the signed-in account belongs to and which one the
// selected Space belongs to (organizations/list), the mobile useOrganizations read. It is read once
// when a screen first asks, then re-read only on a roster or organizations signal or on returning to
// the foreground — never on a timer. Pages subscribe and keep @Local mirrors of what they render.
// A server without organizations refuses the list, so it stays unloaded and every organization
// control stays hidden.
import { hilog } from '@kit.PerformanceAnalysisKit';
import { rpc } from '../net/rpc';
import { app } from '../app/app-state';
import { saveSelectedSpace } from '../net/space-selection';
import { spaceStore } from './space-store';
import { RpcError, errorText } from '../net/errors';
import { currentSessionGeneration, selectedSpaceId, setSelectedSpace, subscribeSession, subscribeSpaceSelection } from '../net/session';
import { subscribeOrganizations, subscribeRoster } from '../realtime/roster';
import { foreground } from '../realtime/foreground';
import { queryCache } from '../query/query-cache';
import { decodeOrganizationList } from '../contract/decode-organizations';
import type { OrganizationListView, OrganizationView } from '../contract/decode-organizations';
import { loadOrganizationSpaces, rememberOrganizationSpace } from '../net/organization-space-memory';
import { spaceSwitcher } from '../features/spaces/space-switch-controller';
import {
  activeOrganizationForSpace,
  organizationLandingSpaceId,
  organizationOfSpace,
} from '../features/organizations/organization-rules';

const EMPTY_INPUT: Record<string, Object> = {};

/** After the server says organizations may have changed, the reads that describe them are stale (mobile refreshOrganizationReads). */
const STALE_READS: string[] = [
  'organizations/members/list', 'billing/status', 'cloudComputers/size/get', 'models/organizationConnections/available',
];

/** A roster frame also opens every new connection and catches changes missed while disconnected. */
export function followOrganizationChanges(listener: () => void): () => void {
  const offRoster = subscribeRoster(listener);
  const offOrganizations = subscribeOrganizations(listener);
  const offForeground = foreground.subscribe((active: boolean): void => {
    if (active) listener();
  });
  return (): void => {
    offRoster();
    offOrganizations();
    offForeground();
  };
}

class OrganizationStore {
  list: OrganizationListView | null = null;
  /** The first read is under way. */
  loading: boolean = false;
  error: string = '';
  /** An organization switch is under way. */
  switching: boolean = false;
  private requestId: number = 0;
  private unlisten: (() => void) | null = null;
  private listeners: Set<() => void> = new Set();

  /** Runs whenever the list, an error or a switch state changes. */
  subscribe(listener: () => void): () => void {
    this.start();
    this.listeners.add(listener);
    return (): void => {
      this.listeners.delete(listener);
      if (this.listeners.size === 0) {
        this.unlisten?.();
        this.unlisten = null;
        this.reset();
      }
    };
  }

  private notify(): void {
    for (const listener of this.listeners) {
      listener();
    }
  }

  /** Wires the signal and foreground catch-up once, when the first screen asks. */
  private start(): void {
    if (this.unlisten !== null) return;
    const offSpace = subscribeSpaceSelection((): void => {
      // The selected Space takes precedence until the fresh list arrives.
      if (this.switching) this.notify();
      else void this.refresh();
    });
    const offSession = subscribeSession((): void => {
      this.reset();
    });
    const reRead = (): void => {
      if (this.switching) return;
      for (const proc of STALE_READS) {
        queryCache.invalidate(proc);
      }
      void this.refresh();
    };
    const offChanges = followOrganizationChanges(reRead);
    this.unlisten = (): void => {
      offSpace();
      offSession();
      offChanges();
    };
  }

  /** Another account (or server): nothing of the previous one may show. */
  reset(): void {
    this.requestId += 1;
    this.list = null;
    this.loading = false;
    this.error = '';
    this.switching = false;
    this.notify();
  }

  /** The organization of the selected Space, which the server's answer may not have caught up to. */
  active(): OrganizationView | null {
    return activeOrganizationForSpace(this.list, selectedSpaceId());
  }

  async refresh(): Promise<void> {
    if (this.listeners.size === 0 || this.switching) return;
    const requestId = ++this.requestId;
    const session = currentSessionGeneration();
    this.loading = this.list === null;
    this.error = '';
    this.notify();
    try {
      const value = await rpc('organizations/list', EMPTY_INPUT);
      if (requestId !== this.requestId || session !== currentSessionGeneration()) return;
      const decoded = decodeOrganizationList(value);
      if (decoded === null) throw new RpcError('Unexpected response from the server');
      this.list = decoded;
    } catch (err) {
      if (requestId !== this.requestId || session !== currentSessionGeneration()) return;
      this.error = errorText(err instanceof RpcError ? err as RpcError : null);
    } finally {
      if (requestId === this.requestId) {
        this.loading = false;
        this.notify();
      }
    }
  }

  /** The selected Space owns the inbox and all its streams. Do not switch a replacement session. */
  async switchTo(target: OrganizationView): Promise<boolean> {
    if (this.switching) return false;
    const session = currentSessionGeneration();
    const current = selectedSpaceId();
    const leaving = organizationOfSpace(this.list?.organizations ?? [], current);
    if (leaving?.id === target.id) return true;
    this.switching = true;
    this.requestId += 1;
    this.notify();
    try {
      const saved = await loadOrganizationSpaces();
      if (session !== currentSessionGeneration() || current !== selectedSpaceId()) return false;
      if (leaving !== null && current) {
        try {
          await rememberOrganizationSpace(saved, leaving.id, current);
        } catch (err) {
          hilog.warn(0, 'OrganizationSwitch', 'Could not remember the previous Space');
        }
      }
      if (session !== currentSessionGeneration() || current !== selectedSpaceId()) return false;
      const landing = organizationLandingSpaceId(target, saved[target.id] ?? '');
      const switched = landing === current || await spaceSwitcher.switchTo(landing);
      if (session !== currentSessionGeneration()) return false;
      // The general Space picker keeps an unreachable claim for retry. An organization creation
      // has no retry screen, so put the previously selected Space back when verification fails.
      if (!switched && current && selectedSpaceId() === landing && spaceSwitcher.state.reason === 'unreachable') {
        await spaceSwitcher.switchTo(current);
      }
      return switched;
    } finally {
      if (session === currentSessionGeneration()) {
        this.switching = false;
        this.notify();
        void this.refresh();
      }
    }
  }

  /** Once deletion commits, a rollback to the removed Space is no longer possible. */
  async leaveDeleted(activeSpaceId: string): Promise<boolean> {
    const session = currentSessionGeneration();
    this.switching = true;
    this.requestId += 1;
    try {
      if (selectedSpaceId() === activeSpaceId || await spaceSwitcher.switchTo(activeSpaceId)) {
        return session === currentSessionGeneration();
      }
      if (session !== currentSessionGeneration()) return false;
      if (spaceSwitcher.state.reason === 'gone') return true;
      if (selectedSpaceId() !== activeSpaceId) {
        setSelectedSpace(activeSpaceId);
        spaceStore.noteSelection(activeSpaceId);
        try {
          await saveSelectedSpace(activeSpaceId);
        } catch (err) {
          hilog.warn(0, 'OrganizationSwitch', 'Could not persist the replacement Space');
        }
      }
      if (session !== currentSessionGeneration()) return false;
      void app.loadMe();
      return true;
    } finally {
      if (session === currentSessionGeneration()) {
        this.switching = false;
        void this.refresh();
      }
    }
  }
}

export const organizationStore: OrganizationStore = new OrganizationStore();
