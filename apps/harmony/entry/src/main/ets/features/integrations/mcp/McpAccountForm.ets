// Add an account to a personal remote MCP server, with independent header and OAuth client.
import { appearance } from '../../../uikit/theme';
import { ErrorText, Field } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import type { McpServerIntegrationView } from '../../../contract/decode-integrations';
import type { ThreadRoute } from '../../chat/thread-route';
import { ModelPageHeader, ModelSectionLabel, ModelSettingsRow } from '../../models/ui/model-controls';
import { integrationSender } from '../catalog/integration-transport';
import { McpServerController } from './mcp-server-controller';
import type { McpServerDraft } from './mcp-rules';
import { mcpDraftText } from './mcp-rules';
import { McpOAuthClientGroup } from './McpOAuthClientGroup';

@ComponentV2
export struct McpAccountForm {
  @Param stack: NavPathStack = new NavPathStack();
  @Param parentId: string = '';
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local draft: McpServerDraft = {
    name: '', endpoint: '', token: '', transport: 'streamable_http', headerName: '', headerValue: '',
    oauthClientId: '', oauthClientSecret: '', oauthScope: '', oauthParams: '', verbatimResults: false,
  };
  @Local advanced: boolean = false;
  private controller: McpServerController = new McpServerController(integrationSender(this.spaceId));
  private active: boolean = false;
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    if (this.off === null) this.off = this.controller.subscribe((): void => { if (this.active) this.revision += 1; });
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.controller.cancel();
  }

  private parent(): McpServerIntegrationView | null {
    void this.revision;
    return this.controller.server(this.parentId);
  }

  private parentValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.parent()?.name ?? '';
    return values;
  }

  private async add(): Promise<void> {
    const parent = this.parent();
    if (parent === null || !this.draft.name.trim()) return;
    const created = await this.controller.addAccount(parent, this.draft);
    if (created !== null) {
      const route: ThreadRoute = { botId: '', groupId: '', title: '', serverId: created.id, spaceId: this.spaceId || undefined };
      this.stack.replacePathByName('mcpServer', route);
    }
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: this.parent() !== null ? t('Add {name} account', this.parentValues()) : '',
          actionLabel: t('Add'), actionEnabled: Boolean(this.draft.name.trim()) && !Boolean(this.controller.snapshot().busy),
          actionBusy: Boolean(this.controller.snapshot().busy), onBack: (): void => { this.stack.pop(); },
          onAction: (): void => { void this.add(); },
        })
        Scroll() {
          Column({ space: 16 }) {
            ModelSectionLabel({ label: t('Account name') })
            Field({
              label: t('Account name'), placeholder: t('e.g. Work'), value: this.draft.name, maxLength: 60,
              disabled: Boolean(this.controller.snapshot().busy),
              onChange: (name: string): void => { this.draft = mcpDraftText(this.draft, 'name', name); },
            })
            if (!this.advanced) {
              ModelSettingsRow({ title: t('Advanced'), chevron: true, onTap: (): void => { this.advanced = true; } })
            } else {
              Field({
                label: t('Header name'), placeholder: this.parent()?.headerKeys[0] ?? 'Authorization',
                value: this.draft.headerName, disabled: Boolean(this.controller.snapshot().busy),
                onChange: (value: string): void => { this.draft = mcpDraftText(this.draft, 'headerName', value); },
              })
              Field({
                label: t('Header value'), value: this.draft.headerValue, secure: true,
                disabled: Boolean(this.controller.snapshot().busy),
                onChange: (value: string): void => { this.draft = mcpDraftText(this.draft, 'headerValue', value); },
              })
              McpOAuthClientGroup({
                draft: this.draft, redirectUri: this.parent()?.oauthRedirectUri ?? '',
                authorizationServer: this.parent()?.oauthAuthorizationServer ?? '', busy: Boolean(this.controller.snapshot().busy),
                onChange: (draft: McpServerDraft): void => { this.draft = draft; },
              })
            }
            if (this.controller.snapshot().error) ErrorText({ message: this.controller.snapshot().error })
          }
          .width('100%')
          .padding({ bottom: 32 })
        }
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 20, right: 20, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
