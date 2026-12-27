// MCP tool disclosure: personal approval rules and the organization's revisioned tool allowlist.
import { ErrorText } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import type { AppPermissionToolView, McpServerIntegrationView } from '../../../contract/decode-integrations';
import { ModelSettingsRow, ModelToggleRow, ModelSecondaryText } from '../../models/ui/model-controls';
import { IntegrationCompactButton } from '../catalog/integration-controls';
import { ToolPermissions } from '../permissions/ToolPermissions';
import { mcpToolAccess } from './mcp-rules';
import type { McpToolDraft, McpToolAccessView, McpToolChoice } from './mcp-rules';

@ComponentV2
export struct McpServerTools {
  @Param server: McpServerIntegrationView = {
    id: '', spaceId: '', installId: '', slug: '', name: '', description: '', transport: '', endpoint: '', logo: '',
    command: '', hasArgs: false, envKeys: [], fileKeys: [], headerKeys: [], hasSecret: false, oauthStatus: '',
    oauthClientId: '', oauthAuthorizationServer: '', oauthRedirectUri: '', accountOfId: '', healthStatus: '',
    healthMessage: '', healthCode: '', toolCount: -1, enabled: true, verbatimResults: false, revision: 1,
    allBots: true, organization: false, manageable: true,
  };
  @Param tools: AppPermissionToolView[] = [];
  @Param loading: boolean = false;
  @Param error: string = '';
  @Param spaceId: string = '';
  @Local draft: McpToolDraft | null = null;
  @Event onSaveOrganization: (draft: McpToolDraft) => Promise<boolean> =
    (_draft: McpToolDraft): Promise<boolean> => Promise.resolve(false);
  @Event onRetry: () => void = (): void => {};

  @Monitor('server')
  onRevision(): void {
    this.draft = null;
  }

  private access(): McpToolAccessView {
    return mcpToolAccess(this.server, this.tools, this.draft);
  }

  private async save(): Promise<void> {
    if (this.draft === null || this.access().stale) return;
    if (await this.onSaveOrganization(this.draft)) this.draft = null;
  }

  build() {
    Column({ space: 10 }) {
      if (this.draft !== null) {
        ModelToggleRow({
          label: t('Allow all current and future tools'), value: this.draft!.all,
          disabled: this.access().stale,
          onChange: (all: boolean): void => {
            this.draft = { revision: this.draft!.revision, all: all, names: this.draft!.names };
          },
        })
        if (!this.draft!.all) {
          ForEach(this.access().choices, (choice: McpToolChoice): void => {
            ModelToggleRow({
              label: choice.label, value: choice.checked, disabled: this.access().stale,
              onChange: (): void => {
                const selected = this.draft!.names;
                this.draft = {
                  revision: this.draft!.revision, all: false,
                  names: selected.includes(choice.name)
                    ? selected.filter((name: string): boolean => name !== choice.name) : [...selected, choice.name],
                };
              },
            })
          }, (choice: McpToolChoice): string => choice.name)
        }
        if (this.access().stale) {
          ErrorText({ message: t('This server changed. Cancel to review the latest tool access.') })
        }
        ModelSettingsRow({ title: t('Save organization access'), tinted: true, disabled: this.access().stale,
          onTap: (): void => { void this.save(); } })
        ModelSettingsRow({ title: t('Cancel'), onTap: (): void => { this.draft = null; } })
      } else {
        if (this.server.organizationTools !== undefined && this.server.manageable) {
          ModelSettingsRow({ title: t('Edit organization access'), tinted: true, onTap: (): void => {
            this.draft = this.access().edit;
          } })
        }
        if (this.error) {
          ErrorText({ message: this.error })
          IntegrationCompactButton({ label: t('Retry'), onTap: this.onRetry })
        } else if (this.loading) {
          ModelSecondaryText({ text: t('Loading tool permissions…') })
        } else if (!this.tools.length && this.server.organizationTools === undefined) {
          ModelSecondaryText({ text: t('No configurable tools.') })
        } else if (this.access().personal.length) {
          ToolPermissions({ tools: this.access().personal, slug: this.server.slug, compact: true, spaceId: this.spaceId })
        }
      }
    }
    .width('100%')
  }
}
