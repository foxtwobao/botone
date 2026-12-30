// Agent/execution profile settings. A conflict is the upstream signal that switching must first
// stop active tasks; no other error is retried with stopActiveRuns.
import { t } from '../../i18n/i18n';
import { RpcError } from '../../net/errors';
import { captureContext, rpc, rpcNullable } from '../../net/rpc';
import type { RpcContext } from '../../net/rpc';
import { appearance } from '../../uikit/theme';
import { ErrorText } from '../../uikit/controls';
import { ModelMenuRow, ModelSectionLabel, ModelSettingsRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import {
  decodeExecutionConfiguration, decodeExecutionConnections, executionModelChoices, executionProfileChoices,
} from './computer-settings-rules';
import type {
  BotExecutionConfigurationView, ExecutionConnectionView, ExecutionProfileChoicesView,
  ExecutionProfileView,
} from './computer-settings-rules';

interface ExecutionProblemRowView {
  key: string;
  title: string;
  value: string;
}

function configurationValue(configuration: BotExecutionConfigurationView | null): Object {
  if (configuration !== null) return JSON.parse(JSON.stringify(configuration)) as Object;
  const record: Record<string, Object> = JSON.parse('{"configuration":null}') as Record<string, Object>;
  return record['configuration'];
}

@ComponentV2
export struct ExecutionSettings {
  @Param botId: string = '';
  @Param spaceId: string = '';
  @Param modelError: string = '';
  @Local connections: ExecutionConnectionView[] = [];
  @Local configuration: BotExecutionConfigurationView | null = null;
  @Local busy: boolean = false;
  @Local refreshing: boolean = false;
  @Local retry: number = 0;
  @Event onConfiguration: (configuration: BotExecutionConfigurationView | null) => void = (): void => {};
  private active: boolean = false;
  private generation: number = 0;
  private requestContext: RpcContext | null = null;

  aboutToAppear(): void {
    this.active = true;
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation += 1;
  }

  private publish(): void {
    this.onConfiguration(this.configuration);
  }

  private async load(): Promise<void> {
    if (!this.botId) return;
    const generation = ++this.generation;
    this.refreshing = true;
    try {
      const context = await captureContext(this.spaceId || null);
      const input: Record<string, Object> = {};
      input['botId'] = this.botId;
      const values = await Promise.all([
        rpc('executions/list', input, { context: context }),
        rpcNullable('executions/get', input, { context: context }),
      ]);
      const connections = decodeExecutionConnections(values[0]);
      const configuration = decodeExecutionConfiguration(values[1]);
      if (connections === null || configuration === undefined) throw new Error('Unexpected response from the server');
      if (!this.active || generation !== this.generation) return;
      this.requestContext = context;
      this.connections = connections;
      this.configuration = configuration;
      this.publish();
    } catch (err) {
      // Upstream best-effort loading leaves the previous choices visible and offers Retry when needed.
    } finally {
      if (this.active && generation === this.generation) this.refreshing = false;
    }
  }

  private choices(): ExecutionProfileChoicesView {
    return executionProfileChoices(this.connections, this.configuration);
  }

  private agentChoices(): ModelMenuChoice[] {
    const choices = this.choices();
    const options: ModelMenuChoice[] = [{ key: '', label: t('Built-in') }];
    for (const option of choices.options) options.push({ key: option.key, label: option.label });
    if (this.configuration !== null && choices.profile === undefined) {
      options.push({ key: choices.value, label: t('Unavailable') });
    }
    return options;
  }

  private profileStatusLabel(status: string): string {
    if (status === 'missing') return t('Not installed');
    if (status === 'unsupported') return t('Unsupported version');
    if (status === 'unauthenticated') return t('Sign in required');
    if (status === 'stopped') return t('Computer stopped');
    if (status === 'unavailable') return t('Model unavailable');
    return t('Verification required');
  }

  private problemRows(): ExecutionProblemRowView[] {
    const rows: ExecutionProblemRowView[] = [];
    for (const connection of this.connections) {
      if (!connection.online) {
        rows.push({ key: connection.id, title: connection.label, value: t('Offline') });
      } else {
        for (const profile of connection.profiles) {
          if (profile.status !== 'ready') {
            rows.push({
              key: `${connection.id}:${profile.id}`, title: profile.label, value: this.profileStatusLabel(profile.status),
            });
          }
        }
      }
    }
    return rows;
  }

  private choose(key: string): void {
    const option = this.choices().options.find((candidate) => candidate.key === key);
    if (key && option === undefined) return;
    void this.save(option?.configuration ?? null);
  }

  private async save(next: BotExecutionConfigurationView | null, stopActiveRuns: boolean = false): Promise<void> {
    if (this.busy || this.requestContext === null) return;
    this.busy = true;
    try {
      const body: Record<string, Object> = {};
      body['botId'] = this.botId;
      body['configuration'] = configurationValue(next);
      body['stopActiveRuns'] = stopActiveRuns;
      await rpc('executions/configure', body, { context: this.requestContext });
      if (!this.active) return;
      this.configuration = next;
      this.publish();
    } catch (err) {
      const error = err instanceof RpcError ? err as RpcError : null;
      if (error?.code === 'CONFLICT' && !stopActiveRuns) {
        this.getUIContext().showAlertDialog({
          title: t('Stop current tasks?'),
          message: t('Unfinished tasks will stop before the new agent settings are applied.'),
          autoCancel: true,
          buttons: [
            { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
            { value: t('Stop and switch'), fontColor: appearance.tokens().destructive, action: (): void => {
              void this.save(next, true);
            } },
          ],
        });
      } else {
        this.getUIContext().showAlertDialog({ title: t('Could not save agent settings'), message: '', autoCancel: true });
      }
    } finally {
      this.busy = false;
    }
  }

  private chooseModel(model: string): void {
    if (this.configuration === null) return;
    const next: BotExecutionConfigurationView = {
      connectionId: this.configuration.connectionId,
      profileId: this.configuration.profileId,
      revision: this.configuration.revision,
      model: model || null,
    };
    void this.save(next);
  }

  build() {
    Column({ space: 20 }) {
      if (this.connections.length > 0 || this.configuration !== null) {
        ModelSectionLabel({ label: t('Agent') })
        Column() {
          ModelMenuRow({
            label: t('Agent'), value: this.agentChoices().find((choice: ModelMenuChoice): boolean =>
              choice.key === this.choices().value)?.label ?? t('Built-in'),
            choices: this.agentChoices(), selected: this.choices().value, disabled: this.busy,
            onSelect: (key: string): void => { this.choose(key); },
          })
          ForEach(this.problemRows(), (row: ExecutionProblemRowView): void => {
            ModelSettingsRow({ title: row.title, value: row.value, interactive: false })
          }, (row: ExecutionProblemRowView): string => row.key)
          if (this.choices().needsRetry) {
            ModelSettingsRow({ title: t('Retry'), disabled: this.busy || this.refreshing,
              onTap: (): void => { this.retry += 1; void this.load(); } })
          }
        }
        .width('100%')
        .clip(true)
        .borderRadius(12)
      }
      if (this.configuration !== null) {
        ModelSectionLabel({ label: t('Model') })
        Column() {
          ModelMenuRow({
            label: t('Model'), value: executionModelChoices(this.choices().profile,
              this.configuration.model, t('Default')).find((choice: ModelMenuChoice): boolean =>
              choice.key === (this.configuration?.model ?? ''))?.label ?? t('Default'),
            choices: executionModelChoices(this.choices().profile, this.configuration.model, t('Default')),
            selected: this.configuration.model ?? '', disabled: this.busy,
            onSelect: (model: string): void => { this.chooseModel(model); },
          })
        }
        .width('100%')
        .clip(true)
        .borderRadius(12)
        if (this.modelError) ErrorText({ message: this.modelError })
      }
    }
    .width('100%')
  }
}
