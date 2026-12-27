// B04b plugin preview/parts and agent-skill controllers against the strict offline fixture.
import { afterEach, beforeAll, beforeEach, describe, expect, it } from '@ohos/hypium';
import { abilityDelegatorRegistry } from '@kit.TestKit';
import { app } from '../../../main/ets/app/app-state';
import { initServerStore, switchServer } from '../../../main/ets/net/server-store';
import { clearSessionToken, saveSessionToken, setSelectedSpace } from '../../../main/ets/net/session';
import { clearLastBot, saveLastBotId } from '../../../main/ets/net/last-bot';
import { getJson, parseJsonObject, postJson } from '../../../main/ets/net/http';
import { asRecord } from '../../../main/ets/contract/decode';
import { rpc } from '../../../main/ets/net/rpc';
import { IntegrationController } from '../../../main/ets/features/integrations/catalog/integration-controller';
import { integrationSender } from '../../../main/ets/features/integrations/catalog/integration-transport';
import { PluginController } from '../../../main/ets/features/integrations/plugins/plugin-controller';
import type { PluginOpenParams } from '../../../main/ets/features/integrations/plugins/plugin-rules';
import { pluginEntryParams } from '../../../main/ets/features/integrations/plugins/plugin-rules';
import { SkillsController, SkillController } from '../../../main/ets/features/integrations/skills/skills-controller';
import type { SkillScheduler } from '../../../main/ets/features/integrations/skills/skills-controller';
import { filterSkillDirectoryResults, skillPacks } from '../../../main/ets/features/integrations/skills/skill-rules';
import { McpOAuthController } from '../../../main/ets/features/approvals/mcp-oauth-controller';
import type { McpOAuthSetupResult } from '../../../main/ets/features/approvals/mcp-oauth-controller';
import { mcpServerOAuthBeginInput } from '../../../main/ets/features/integrations/mcp/mcp-server-controller';

const BASE = 'http://10.0.2.2:8787';

class ManualScheduler implements SkillScheduler {
  callback: () => void = (): void => {};
  delay: number = -1;
  cancelled: number = -1;

  schedule(callback: () => void, delay: number): number {
    this.callback = callback;
    this.delay = delay;
    return 7;
  }

  cancel(id: number): void {
    this.cancelled = id;
  }
}

function context(): Context {
  return abilityDelegatorRegistry.getAbilityDelegator().getAppContext().getApplicationContext();
}

async function integrationState(): Promise<Record<string, Object>> {
  const response = await getJson(`${BASE}/__integrationState`, {}, 8000, 1024 * 1024);
  expect(response.status).assertEqual(200);
  return asRecord(parseJsonObject(response.body)) ?? {};
}

export default function pluginSkillsTest() {
  const cancellations: (() => void)[] = [];
  const track = (cancel: () => void): void => {
    cancellations.push(cancel);
  };

  describe('PluginSkillsAgainstFixtureServer', () => {
    beforeAll(async () => {
      app.detach();
      await initServerStore(context());
      await switchServer(BASE, {});
    });

    beforeEach(async () => {
      await getJson(`${BASE}/__reset`, {}, 8000, 64 * 1024);
      await saveSessionToken('fake-token');
      setSelectedSpace('space-fake');
    });

    afterEach(async () => {
      while (cancellations.length) cancellations.pop()!();
      await clearLastBot();
      await clearSessionToken();
      setSelectedSpace('');
    });

    it('previews_installs_assigns_and_removes_plugin_parts_with_real_server_state', 0, async () => {
      expect(await saveLastBotId('bot-1', 'space-fake', 'user-fake', BASE)).assertTrue();
      const integrations = new IntegrationController(integrationSender('space-fake'), 'space-fake');
      track((): void => { integrations.cancel(); });
      expect(await integrations.load()).assertTrue();
      const entry = integrations.snapshot().entries.find((item): boolean => item.id === 'fixture:research')!;
      const controller = new PluginController(integrationSender('space-fake'), pluginEntryParams(entry), 'space-fake', 'bot-1');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect(controller.install() === null).assertTrue();
      expect(controller.snapshot().preview?.skills.length).assertEqual(2);
      expect(controller.snapshot().preview?.mcpServers.length).assertEqual(1);

      expect(await controller.setParts('header', 'connector', true)).assertTrue();
      const installed = controller.install()!;
      expect(installed.parts?.includes('connector')).assertTrue();
      expect(controller.details().servers.length).assertEqual(1);
      let state = await integrationState();
      let writes = state['writes'] as Record<string, Object>[];
      const installWrite = writes.find((row): boolean => row['procedure'] === '/rpc/capabilities/install')!;
      expect((installWrite['input'] as Record<string, Object>)['pluginDigest']).assertEqual(`sha256:${'b'.repeat(64)}`);
      expect(((installWrite['input'] as Record<string, Object>)['pluginParts'] as string[])[0]).assertEqual('connector');

      const server = controller.details().servers[0];
      expect(controller.assigned(server.id)).assertFalse();
      expect(await controller.enable(server.id)).assertTrue();
      expect(controller.assigned(server.id)).assertTrue();
      expect(await controller.setParts('skills', 'skills', true)).assertTrue();
      expect(controller.install()!.parts?.length).assertEqual(2);
      expect(await controller.setAvailability(false, ['space-fake'])).assertTrue();
      expect(controller.install()!.availability?.allSpaces).assertFalse();

      expect(await controller.setParts('header', 'connector', false)).assertTrue();
      expect(controller.details().servers.length).assertEqual(0);
      expect(controller.assigned(server.id)).assertFalse();
      expect(await controller.setParts('skills', 'skills', false)).assertTrue();
      expect(controller.install() === null).assertTrue();
      state = await integrationState();
      const installs = state['installs'] as Record<string, Object>[];
      expect(installs.some((row): boolean => row['source'] === 'https://example.com/research')).assertFalse();
      writes = state['writes'] as Record<string, Object>[];
      expect(writes.some((row): boolean => row['procedure'] === '/rpc/capabilities/pluginParts'
        && ((row['input'] as Record<string, Object>)['parts'] as string[]).length === 0)).assertTrue();
    });

    it('loads_skills_and_filters_directory_results_after_an_injected_debounce', 0, async () => {
      const scheduler = new ManualScheduler();
      const controller = new SkillsController(integrationSender('space-fake'), scheduler);
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect(controller.snapshot().skills.length).assertEqual(2);
      expect(controller.snapshot().entries.length).assertEqual(3);
      expect(controller.snapshot().installs.some((install): boolean => install.source === 'https://example.com/gmail')).assertTrue();

      controller.changeQuery('r');
      expect(scheduler.delay).assertEqual(-1);
      controller.changeQuery('gmail');
      expect(scheduler.delay).assertEqual(300);
      expect(await controller.searchDirectory('gmail')).assertTrue();
      expect(controller.snapshot().directoryRequested).assertEqual('gmail');
      expect(controller.snapshot().directoryResults.length).assertEqual(2);
      const localSources = new Set<string>();
      for (const entry of skillPacks(controller.snapshot().entries, controller.snapshot().query)) {
        localSources.add(entry.installedSource.toLowerCase());
      }
      const filtered = filterSkillDirectoryResults(controller.snapshot().directoryResults, localSources);
      expect(filtered.length).assertEqual(1);
      expect(filtered[0].id).assertEqual('directory-gmail-helper');
      controller.changeQuery('x');
      expect(scheduler.cancelled).assertEqual(7);
      expect(controller.snapshot().directoryRequested).assertEqual('');

      const controlled = await postJson(`${BASE}/__integrationControl`, {}, JSON.stringify({ directoryError: true }), 8000, 65536);
      expect(controlled.status).assertEqual(200);
      controller.changeQuery('research');
      expect(await controller.searchDirectory('research')).assertFalse();
      expect(controller.snapshot().directoryError.length > 0).assertTrue();
    });

    it('updates_creates_and_removes_agent_skills_without_editing_read_only_content', 0, async () => {
      const controller = new SkillController(integrationSender('space-fake'), 'skill-own', 'space-fake');
      track((): void => { controller.cancel(); });
      expect(await controller.load()).assertTrue();
      expect(controller.snapshot().skill?.name).assertEqual('Meeting notes');
      const content = '---\nname: meeting-actions\ndescription: Track meeting actions.\n---\n\nRecord owners.\n';
      const saved = await controller.save(content, false);
      expect(saved.ok).assertTrue();
      expect(saved.created).assertFalse();
      expect(controller.snapshot().skill?.name).assertEqual('meeting-actions');
      expect(await controller.remove()).assertTrue();

      const createdController = new SkillController(integrationSender('space-fake'), '', 'space-fake');
      track((): void => { createdController.cancel(); });
      expect(await createdController.load()).assertTrue();
      expect(createdController.snapshot().canShare).assertTrue();
      const created = await createdController.save('---\nname: shared-custom\ndescription: Shared custom skill.\n---\n\nHelp the team.\n', true);
      expect(created.ok).assertTrue();
      expect(created.created).assertTrue();
      let state = await integrationState();
      const skills = state['agentSkills'] as Record<string, Object>[];
      expect(skills.some((skill): boolean => skill['name'] === 'shared-custom' && skill['organization'] === true)).assertTrue();
      expect(skills.some((skill): boolean => skill['id'] === 'skill-own')).assertFalse();

      const builtin = new SkillController(integrationSender('space-fake'), 'skill-builtin', 'space-fake');
      track((): void => { builtin.cancel(); });
      expect(await builtin.load()).assertTrue();
      expect((await builtin.save('Overwrite', false)).ok).assertFalse();
      expect(await builtin.remove()).assertTrue();
      state = await integrationState();
      const writes = state['writes'] as Record<string, Object>[];
      const update = writes.find((row): boolean => row['procedure'] === '/rpc/agentSkills/update')!;
      expect((update['input'] as Record<string, Object>)['content']).assertEqual(content);
    });

    it('ignores_not_requested_for_plugins_without_completing_an_approval', 0, async () => {
      const controlled = await postJson(`${BASE}/__integrationControl`, {},
        JSON.stringify({ mcpBeginStatus: 'not_requested' }), 8000, 65536);
      expect(controlled.status).assertEqual(200);
      const integrations = new IntegrationController(integrationSender('space-fake'), 'space-fake');
      track((): void => { integrations.cancel(); });
      expect(await integrations.load()).assertTrue();
      const server = integrations.snapshot().servers.find((item): boolean => item.id === 'server-parent')!;
      let approved = false;
      const oauth = new McpOAuthController(
        (procedure: string, input: Record<string, Object>): Promise<Object> => rpc(procedure, input),
        async (): Promise<boolean> => { approved = true; return true; },
        async (_error: Object): Promise<McpOAuthSetupResult> => ({ server: null, readOnly: false }));
      track((): void => { oauth.cancel(); });
      expect(await oauth.begin(mcpServerOAuthBeginInput(server), 'ignore')).assertTrue();
      expect(oauth.snapshot().open).assertFalse();
      expect(oauth.snapshot().error).assertEqual('');
      expect(approved).assertFalse();
    });

    it('fixture_rejects_unknown_fields_and_invalid_skill_or_plugin_writes', 0, async () => {
      let refused = false;
      try {
        const input: Record<string, Object> = {};
        input['skillId'] = 'skill-own';
        await rpc('agentSkills/update', input);
      } catch (error) {
        refused = true;
      }
      expect(refused).assertTrue();
      refused = false;
      try {
        const input: Record<string, Object> = {};
        input['query'] = 'x';
        await rpc('marketplace/skillDirectorySearch', input);
      } catch (error) {
        refused = true;
      }
      expect(refused).assertTrue();
      refused = false;
      try {
        const input: Record<string, Object> = {};
        input['id'] = 'install-gmail';
        input['parts'] = ['unknown'];
        await rpc('capabilities/pluginParts', input);
      } catch (error) {
        refused = true;
      }
      expect(refused).assertTrue();
    });
    it('repeat_load_keeps_install_matched_only_via_preview_source', 0, async () => {
    const realSend = integrationSender('space-fake');
    const previewInput: Record<string, Object> = {};
    previewInput['source'] = 'https://github.com/acme/research';
    const rawPreview = asRecord(await realSend('capabilities/pluginPreview', previewInput));
    const previewSource = typeof rawPreview?.['installedSource'] === 'string'
      ? rawPreview['installedSource'] as string : '';
    expect(previewSource.length > 0).assertTrue();

    const config: Record<string, Object> = {};
    config['parts'] = ['skills'];
    const installA: Record<string, Object> = {};
    installA['id'] = 'install-a-preview-only';
    installA['kind'] = 'plugin';
    installA['name'] = 'A';
    installA['source'] = previewSource;
    installA['config'] = config;

    const wrappedSend = async (procedure: string, input: Record<string, Object>): Promise<Object> => {
      const raw = await realSend(procedure, input);
      if (procedure === 'capabilities/list') return [installA] as Object[];
      return raw;
    };
    const params: PluginOpenParams = {
      source: 'https://github.com/acme/research', installedSource: 'https://github.com/pasted-alias',
      installId: '', organization: false, name: 'A', description: '', logo: '', site: '',
      managedConnectorId: '', managedSlug: '', skillsOnly: false,
    };
    const controller = new PluginController(wrappedSend, params, 'space-fake', 'bot-1');
    track((): void => { controller.cancel(); });
    expect(await controller.load()).assertTrue();
    expect(controller.install()?.id).assertEqual('install-a-preview-only');

    expect(await controller.load()).assertTrue();
    expect(controller.install()?.id).assertEqual('install-a-preview-only');
    expect(controller.snapshot().preview !== null).assertTrue();
  });

  it('direct_saved_install_never_switches_to_preview_matched_install', 0, async () => {
    const realSend = integrationSender('space-fake');
    const previewInput: Record<string, Object> = {};
    const baseEntrySource = 'https://github.com/acme/research';
    previewInput['source'] = baseEntrySource;
    const rawPreview = asRecord(await realSend('capabilities/pluginPreview', previewInput));
    const previewSource = typeof rawPreview?.['installedSource'] === 'string'
      ? rawPreview['installedSource'] as string : '';
    expect(previewSource.length > 0).assertTrue();

    const aConfig: Record<string, Object> = {};
    const installA: Record<string, Object> = {};
    installA['id'] = 'install-a-preview-source';
    installA['kind'] = 'plugin';
    installA['name'] = 'A';
    installA['source'] = previewSource;
    installA['config'] = aConfig;
    const bConfig: Record<string, Object> = {};
    bConfig['parts'] = ['skills'];
    const installB: Record<string, Object> = {};
    installB['id'] = 'install-b-partial';
    installB['kind'] = 'plugin';
    installB['name'] = 'B';
    const bSource = 'https://github.com/example/partial-install-b';
    installB['source'] = bSource;
    installB['config'] = bConfig;

    let listSecondLoad = false;
    const wrappedSend = async (procedure: string, input: Record<string, Object>): Promise<Object> => {
      const raw = await realSend(procedure, input);
      if (procedure === 'capabilities/list') {
        if (!listSecondLoad) return [];
        return [installA, installB] as Object[];
      }
      return raw;
    };
    const params: PluginOpenParams = {
      source: baseEntrySource, installedSource: bSource, installId: '',
      organization: false, name: 'B', description: '', logo: '', site: '',
      managedConnectorId: '', managedSlug: '', skillsOnly: true,
    };
    const controller = new PluginController(wrappedSend, params, 'space-fake', 'bot-1');
    track((): void => { controller.cancel(); });
    expect(await controller.load()).assertTrue();
    expect(controller.install() === null).assertTrue();
    expect(controller.snapshot().preview !== null).assertTrue();
    const loadedPreviewSource = controller.snapshot().preview?.installedSource ?? '';
    installA['source'] = loadedPreviewSource;

    listSecondLoad = true;
    expect(await controller.load()).assertTrue();
    expect(controller.install()?.id).assertEqual('install-b-partial');
    expect(controller.details().parts.join(',')).assertEqual('skills');
  });
});
}
