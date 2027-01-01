// Reads and writes for one account or Space approval target. Optimistic edits are ordered by one
// queue; a response publishes only when the queue reaches it, so an older reply cannot erase a
// later edit. A new configure() generation fences responses from the previous Space.
import type { ApprovalRuleView, AutoReviewView } from '../../contract/decode-approvals';
import { approvalRuleEffectChoices, nextAwayModeForModeChange, withSavedApprovalRule } from './approval-rules';
import type { ApprovalRuleChoice } from './approval-rules';

export interface ApprovalLoad {
  settings: AutoReviewView | null;
  rules: ApprovalRuleView[];
  followingAccount: boolean;
}

export interface ApprovalTransport {
  load: (scope: string, spaceId: string) => Promise<ApprovalLoad>;
  setMode: (scope: string, spaceId: string, mode: string, awayMode: string) => Promise<AutoReviewView>;
  setRule: (scope: string, spaceId: string, effect: string, matchKind: string,
    matchValue: string) => Promise<ApprovalRuleView>;
  removeRule: (scope: string, spaceId: string, id: string) => Promise<void>;
}

export interface ApprovalState {
  settings: AutoReviewView | null;
  rules: ApprovalRuleView[] | null;
  followingAccount: boolean;
  loading: boolean;
  saving: boolean;
  error: string;
}

interface SaveQueue {
  tail: Promise<void>;
  failures: number;
  active: number;
}

export class ApprovalController {
  private transport: ApprovalTransport;
  private scope: string = 'account';
  private spaceId: string = '';
  private generation: number = 0;
  private queue: SaveQueue = { tail: Promise.resolve(), failures: 0, active: 0 };
  private confirmedSettings: AutoReviewView | null = null;
  private confirmedRules: ApprovalRuleView[] = [];
  private listeners: Set<() => void> = new Set<() => void>();
  private state: ApprovalState = {
    settings: null, rules: null, followingAccount: false, loading: false, saving: false, error: '',
  };

  constructor(transport: ApprovalTransport) {
    this.transport = transport;
  }

  snapshot(): ApprovalState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(settings: AutoReviewView | null | undefined, rules: ApprovalRuleView[] | null | undefined,
    followingAccount: boolean | undefined, loading: boolean | undefined, error: string | undefined): void {
    this.state = {
      settings: settings === undefined ? this.state.settings : settings,
      rules: rules === undefined ? this.state.rules : rules,
      followingAccount: followingAccount === undefined ? this.state.followingAccount : followingAccount,
      loading: loading === undefined ? this.state.loading : loading,
      saving: this.queue.active > 0,
      error: error === undefined ? this.state.error : error,
    };
    for (const listener of this.listeners) listener();
  }

  configure(scope: string, spaceId: string): void {
    this.generation += 1;
    this.scope = scope === 'space' && spaceId ? 'space' : 'account';
    this.spaceId = this.scope === 'space' ? spaceId : '';
    this.queue = { tail: Promise.resolve(), failures: 0, active: 0 };
    this.confirmedSettings = null;
    this.confirmedRules = [];
    this.state = {
      settings: null, rules: null, followingAccount: false, loading: false, saving: false, error: '',
    };
  }

  async load(): Promise<void> {
    const current = this.generation;
    const queue = this.queue;
    this.publish(undefined, undefined, undefined, true, '');
    try {
      let pending = queue.tail;
      while (true) {
        await pending;
        if (pending === queue.tail) break;
        pending = queue.tail;
      }
      const loaded = await this.transport.load(this.scope, this.spaceId);
      if (current !== this.generation || queue !== this.queue) return;
      this.confirmedSettings = loaded.settings;
      this.confirmedRules = loaded.rules;
      this.publish(loaded.settings, loaded.rules, loaded.followingAccount, false, '');
    } catch (error) {
      if (current !== this.generation || queue !== this.queue) return;
      const message = error instanceof Error ? error.message : 'Something went wrong. Try again.';
      this.publish(undefined, undefined, undefined, false, message);
    }
  }

  private enqueue(optimistic: () => void, write: () => Promise<void>): Promise<boolean> {
    const current = this.generation;
    const queue = this.queue;
    const failures = queue.failures;
    optimistic();
    queue.active += 1;
    this.publish(undefined, undefined, undefined, undefined, '');
    let ok = true;
    const run = queue.tail.then(async (): Promise<void> => {
      if (failures !== queue.failures) {
        ok = false;
        return;
      }
      try {
        await write();
      } catch (error) {
        ok = false;
        queue.failures += 1;
        if (current === this.generation && queue === this.queue) {
          const message = error instanceof Error ? error.message : 'Could not save that preference';
          this.publish(this.confirmedSettings, this.confirmedRules, undefined, undefined, message);
        }
      }
    });
    queue.tail = run;
    return run.then((): boolean => {
      queue.active -= 1;
      if (current === this.generation && queue === this.queue) {
        if (queue.tail === run && queue.failures === failures && ok) {
          this.publish(this.confirmedSettings, this.confirmedRules, undefined, undefined, '');
        } else {
          this.publish(undefined, undefined, undefined, undefined, undefined);
        }
      }
      return ok;
    });
  }

  async setMode(mode: string): Promise<boolean> {
    const settings = this.state.settings;
    if (this.state.loading || this.state.followingAccount || settings === null || mode === settings.mode
      || (mode === 'auto' && !settings.checkerAvailable && settings.mode !== 'auto')) return false;
    const scope = this.scope;
    const spaceId = this.spaceId;
    const awayMode = nextAwayModeForModeChange(settings, mode);
    return this.enqueue((): void => {
      this.publish({ mode: mode, awayMode: awayMode, enabled: settings.enabled, checkerAvailable: settings.checkerAvailable,
        skipApprovals: settings.skipApprovals }, undefined, undefined, undefined, undefined);
    }, async (): Promise<void> => {
      this.confirmedSettings = await this.transport.setMode(scope, spaceId, mode, awayMode);
    });
  }

  async changeRule(rule: ApprovalRuleView, effect: string): Promise<boolean> {
    if (this.state.loading || this.state.followingAccount || this.state.rules === null
      || effect === rule.effect || !approvalRuleEffectChoices(rule).includes(effect)) return false;
    const scope = this.scope;
    const spaceId = this.spaceId;
    return this.enqueue((): void => {
      const optimistic: ApprovalRuleView = { id: rule.id, effect: effect, matchKind: rule.matchKind,
        matchValue: rule.matchValue, createdAt: rule.createdAt };
      this.publish(undefined, withSavedApprovalRule(this.state.rules ?? [], optimistic), undefined,
        undefined, undefined);
    }, async (): Promise<void> => {
      const saved = await this.transport.setRule(scope, spaceId, effect, rule.matchKind, rule.matchValue);
      this.confirmedRules = withSavedApprovalRule(this.confirmedRules, saved);
    });
  }

  async removeRule(rule: ApprovalRuleView): Promise<boolean> {
    if (this.state.loading || this.state.followingAccount || this.state.rules === null) return false;
    const scope = this.scope;
    const spaceId = this.spaceId;
    return this.enqueue((): void => {
      this.publish(undefined, (this.state.rules ?? []).filter((entry: ApprovalRuleView): boolean =>
        entry.id !== rule.id), undefined, undefined, undefined);
    }, async (): Promise<void> => {
      await this.transport.removeRule(scope, spaceId, rule.id);
      this.confirmedRules = this.confirmedRules.filter((entry: ApprovalRuleView): boolean => entry.id !== rule.id);
    });
  }

  async addRule(choice: ApprovalRuleChoice): Promise<boolean> {
    if (this.state.loading || this.state.followingAccount || this.state.rules === null) return false;
    const scope = this.scope;
    const spaceId = this.spaceId;
    return this.enqueue((): void => {}, async (): Promise<void> => {
      const saved = await this.transport.setRule(scope, spaceId, 'require_approval', choice.matchKind,
        choice.matchValue);
      this.confirmedRules = withSavedApprovalRule(this.confirmedRules, saved);
      if (this.state.rules !== null) {
        this.publish(undefined, withSavedApprovalRule(this.state.rules, saved), undefined, undefined, undefined);
      }
    });
  }
}
