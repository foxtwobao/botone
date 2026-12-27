// Skills list, debounced skills.sh search and one-skill editor mutations. All writes go through
// the shared RPC sender; fixture and device tests can inspect the exact payloads.
import type { IntegrationSend } from '../catalog/integration-transport';
import { decodeCapabilityInstalls, decodeMarketplaceCatalog, decodeOrganizations, decodeActiveOrganizationId } from '../../../contract/decode-integrations';
import type { CapabilityInstallView, OrganizationView, PluginEntryView } from '../../../contract/decode-integrations';
import { decodeAgentSkill, decodeAgentSkills } from '../../../contract/decode-skills';
import type { AgentSkillEntryView, AgentSkillView } from '../../../contract/decode-skills';
import { decodeSkillDirectory } from '../../../contract/decode-plugins';
import type { SkillDirectoryEntryView } from '../../../contract/decode-plugins';
import { skillDirectoryQuery } from './skill-rules';

function failure(error: Object, fallback: string): string {
  return error instanceof Error ? error.message : fallback;
}

export interface SkillsState {
  loading: boolean;
  loaded: boolean;
  skillsError: string;
  browseError: string;
  skills: AgentSkillEntryView[];
  installs: CapabilityInstallView[];
  entries: PluginEntryView[];
  unavailableRegistries: string[];
  query: string;
  directoryRequested: string;
  directoryLoading: boolean;
  directoryError: string;
  directoryResults: SkillDirectoryEntryView[];
}

export interface SkillScheduler {
  schedule(callback: () => void, delay: number): number;
  cancel(id: number): void;
}

export class SystemSkillScheduler implements SkillScheduler {
  schedule(callback: () => void, delay: number): number {
    return setTimeout(callback, delay) as number;
  }

  cancel(id: number): void {
    clearTimeout(id);
  }
}

export class SkillsController {
  private send: IntegrationSend;
  private scheduler: SkillScheduler;
  private generation: number = 0;
  private directoryGeneration: number = 0;
  private timer: number = -1;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: SkillsState = {
    loading: false, loaded: false, skillsError: '', browseError: '', skills: [], installs: [], entries: [],
    unavailableRegistries: [], query: '', directoryRequested: '', directoryLoading: false, directoryError: '',
    directoryResults: [],
  };

  constructor(send: IntegrationSend, scheduler: SkillScheduler) {
    this.send = send;
    this.scheduler = scheduler;
  }

  snapshot(): SkillsState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  async load(): Promise<boolean> {
    const generation = ++this.generation;
    this.state.loading = true;
    this.state.skillsError = '';
    this.state.browseError = '';
    this.publish();
    const skillsRead = this.send('agentSkills/list', {});
    const catalogInput: Record<string, Object> = {};
    catalogInput['query'] = '';
    const browseRead = Promise.all([this.send('marketplace/catalog', catalogInput), this.send('capabilities/list', {})]);
    let skills: AgentSkillEntryView[] | null = null;
    let skillsError = '';
    try {
      skills = decodeAgentSkills(await skillsRead);
      if (skills === null) skillsError = 'Could not load your skills';
    } catch (error) {
      skillsError = failure(error as Object, 'Could not load your skills');
    }
    let entries: PluginEntryView[] = this.state.entries;
    let installs: CapabilityInstallView[] = this.state.installs;
    let unavailable: string[] = this.state.unavailableRegistries;
    let browseError = '';
    try {
      const values = await browseRead;
      const catalog = decodeMarketplaceCatalog(values[0]);
      const decodedInstalls = decodeCapabilityInstalls(values[1]);
      if (catalog === null || decodedInstalls === null) throw new Error('Some plugins could not be loaded.');
      entries = catalog.entries;
      unavailable = catalog.unavailableRegistries;
      installs = decodedInstalls;
    } catch (error) {
      browseError = failure(error as Object, 'Some plugins could not be loaded.');
    }
    if (generation !== this.generation) return false;
    if (skills !== null) this.state.skills = skills;
    this.state.entries = entries;
    this.state.installs = installs;
    this.state.unavailableRegistries = browseError ? ['unavailable'] : unavailable;
    this.state.skillsError = skillsError;
    this.state.browseError = browseError;
    this.state.loading = false;
    this.state.loaded = true;
    this.publish();
    return !skillsError && !browseError;
  }

  changeQuery(value: string): void {
    this.directoryGeneration += 1;
    if (this.timer >= 0) this.scheduler.cancel(this.timer);
    this.timer = -1;
    this.state.query = value;
    this.state.directoryRequested = '';
    this.state.directoryResults = [];
    this.state.directoryError = '';
    this.state.directoryLoading = false;
    const query = skillDirectoryQuery(value, '');
    if (query.eligible) {
      this.state.directoryLoading = true;
      this.timer = this.scheduler.schedule((): void => {
        this.timer = -1;
        void this.searchDirectory(query.term);
      }, 300);
    }
    this.publish();
  }

  async searchDirectory(term: string): Promise<boolean> {
    const query = skillDirectoryQuery(this.state.query, '');
    if (!query.eligible || query.term !== term) return false;
    const generation = ++this.directoryGeneration;
    this.state.directoryRequested = term;
    this.state.directoryLoading = true;
    this.state.directoryError = '';
    this.publish();
    try {
      const input: Record<string, Object> = {};
      input['query'] = term;
      const results = decodeSkillDirectory(await this.send('marketplace/skillDirectorySearch', input));
      if (results === null) throw new Error('Could not search skills.sh.');
      if (generation !== this.directoryGeneration || this.state.query.trim() !== term) return false;
      this.state.directoryResults = results;
      this.state.directoryLoading = false;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.directoryGeneration) return false;
      this.state.directoryLoading = false;
      this.state.directoryError = failure(error as Object, 'Could not search skills.sh.');
      this.publish();
      return false;
    }
  }

  cancel(): void {
    this.generation += 1;
    this.directoryGeneration += 1;
    if (this.timer >= 0) this.scheduler.cancel(this.timer);
    this.timer = -1;
    this.state.loading = false;
    this.state.directoryLoading = false;
    this.publish();
  }
}

export interface SkillEditorState {
  loading: boolean;
  loaded: boolean;
  busy: string;
  error: string;
  skill: AgentSkillView | null;
  canShare: boolean;
}

export interface SkillSaveResult {
  ok: boolean;
  created: boolean;
}

export class SkillController {
  private send: IntegrationSend;
  private id: string;
  private spaceId: string;
  private generation: number = 0;
  private listeners: Set<() => void> = new Set<() => void>();
  private state: SkillEditorState = { loading: false, loaded: false, busy: '', error: '', skill: null, canShare: false };

  constructor(send: IntegrationSend, id: string, spaceId: string) {
    this.send = send;
    this.id = id;
    this.spaceId = spaceId;
  }

  snapshot(): SkillEditorState {
    return this.state;
  }

  subscribe(listener: () => void): () => void {
    this.listeners.add(listener);
    return (): void => { this.listeners.delete(listener); };
  }

  private publish(): void {
    for (const listener of this.listeners) listener();
  }

  async load(): Promise<boolean> {
    const generation = ++this.generation;
    this.state.loading = true;
    this.state.error = '';
    this.publish();
    try {
      let skill: AgentSkillView | null = null;
      if (this.id) {
        const input: Record<string, Object> = {};
        input['skillId'] = this.id;
        skill = decodeAgentSkill(await this.send('agentSkills/get', input));
        if (skill === null) throw new Error('Could not load skill');
      }
      let canShare = false;
      if (!this.id) {
        try {
          const raw = await this.send('organizations/list', {});
          const organizations = decodeOrganizations(raw) ?? [];
          const activeId = decodeActiveOrganizationId(raw);
          const organization = organizations.find((org: OrganizationView): boolean => org.spaceIds.includes(this.spaceId))
            ?? organizations.find((org: OrganizationView): boolean => org.id === activeId);
          canShare = organization?.role !== undefined && organization.role !== 'member';
        } catch (error) {
          canShare = false;
        }
      }
      if (generation !== this.generation) return false;
      this.state.skill = skill;
      this.state.canShare = canShare;
      this.state.loading = false;
      this.state.loaded = true;
      this.publish();
      return true;
    } catch (error) {
      if (generation !== this.generation) return false;
      this.state.loading = false;
      this.state.loaded = true;
      this.state.error = failure(error as Object, 'Could not load skill');
      this.publish();
      return false;
    }
  }

  async save(content: string, organization: boolean): Promise<SkillSaveResult> {
    const existing = this.state.skill;
    if (this.state.busy || (this.id && existing === null) || existing?.readOnly || !content.trim()) {
      return { ok: false, created: false };
    }
    this.state.busy = 'save';
    this.state.error = '';
    this.publish();
    try {
      const input: Record<string, Object> = {};
      input['content'] = content;
      if (existing !== null) input['skillId'] = existing.id;
      else if (organization) input['organization'] = true;
      const saved = decodeAgentSkill(await this.send(existing !== null ? 'agentSkills/update' : 'agentSkills/create', input));
      if (saved === null) throw new Error('Could not save skill');
      this.state.busy = '';
      if (existing !== null) this.state.skill = saved;
      this.publish();
      return { ok: true, created: existing === null };
    } catch (error) {
      this.state.busy = '';
      this.state.error = failure(error as Object, 'Could not save skill');
      this.publish();
      return { ok: false, created: false };
    }
  }

  async remove(): Promise<boolean> {
    const skill = this.state.skill;
    if (skill === null || this.state.busy || (skill.readOnly && skill.source !== 'builtin')) return false;
    this.state.busy = 'remove';
    this.state.error = '';
    this.publish();
    try {
      const input: Record<string, Object> = {};
      input['skillId'] = skill.id;
      await this.send('agentSkills/remove', input);
      this.state.busy = '';
      this.publish();
      return true;
    } catch (error) {
      this.state.busy = '';
      this.state.error = failure(error as Object, 'Could not delete skill');
      this.publish();
      return false;
    }
  }

  cancel(): void {
    this.generation += 1;
    this.state.loading = false;
    this.publish();
  }
}
