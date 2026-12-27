// Inline setup for an authorization server that requires a pre-registered OAuth client.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { putClipboard } from '../chat/bubble-clipboard';
import type { McpOAuthClientValues, McpOAuthServerView } from './mcp-oauth-controller';
import { MCP_OAUTH_CLIENT_GUIDE_URL, mcpOAuthIssuerHint, mcpOAuthSecretRequirement } from './mcp-oauth-issuers';
import type { McpOAuthIssuerHint, McpOAuthSecretRequirement } from './mcp-oauth-issuers';

const EMPTY_SERVER: McpOAuthServerView = {
  id: '', slug: '', name: '', description: '', transport: 'streamable_http', endpoint: '', headerKeys: [],
  enabled: true, verbatimResults: false, oauthClientId: '', oauthAuthorizationServer: '', oauthRedirectUri: '',
  revision: 1, manageable: true,
};

@ComponentV2
export struct McpOAuthClientSetup {
  @Param server: McpOAuthServerView = EMPTY_SERVER;
  @Param busy: boolean = false;
  @Param cancellable: boolean = true;
  /** Saves at the server's shown revision and starts a fresh OAuth attempt. */
  @Event onSave: (values: McpOAuthClientValues) => Promise<boolean> =
    (_values: McpOAuthClientValues): Promise<boolean> => Promise.resolve(false);
  @Event onCancel: () => void = (): void => {};
  @Local clientId: string = '';
  @Local clientSecret: string = '';
  @Local copied: boolean = false;

  aboutToAppear(): void {
    this.clientId = this.server.oauthClientId;
  }

  private hint(): McpOAuthIssuerHint | null {
    return mcpOAuthIssuerHint(this.server.oauthAuthorizationServer);
  }

  private secretReq(): McpOAuthSecretRequirement {
    return mcpOAuthSecretRequirement(this.server.oauthAuthorizationServer, this.server.oauthClientId,
      this.clientId, this.clientSecret);
  }

  private issuerValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.hint()?.name ?? '';
    return values;
  }

  private instructionsText(): string {
    const hint = this.hint();
    if (!hint) return t('Register an OAuth client with this redirect URI, then enter its client ID.');
    if (hint.requiresClientSecret) {
      return t('Create {name} OAuth web client with this redirect URI, then enter its client ID and secret.',
        this.issuerValues());
    }
    return t('Create {name} OAuth client with this redirect URI, then enter its client ID.', this.issuerValues());
  }

  private secretLabel(): string {
    return this.secretReq().requiresSecret ? t('Client secret') : t('Client secret (optional)');
  }

  private canSubmit(): boolean {
    return Boolean(this.clientId.trim()) && !this.secretReq().missingSecret && !this.busy;
  }

  private async save(): Promise<void> {
    if (!this.canSubmit()) return;
    await this.onSave({
      clientId: this.clientId.trim(), clientSecret: this.clientSecret, scope: '',
      authorizationParams: '',
    });
  }

  private async copyRedirect(): Promise<void> {
    this.copied = await putClipboard(this.server.oauthRedirectUri);
  }

  private openIssuerHelp(): void {
    const url = this.hint()?.helpUrl ?? '';
    if (url.startsWith('https://')) void app.openExternal(url);
  }

  build() {
    Column({ space: 10 }) {
      Text(this.instructionsText())
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().mutedForeground)
        .width('100%')
      if (this.server.oauthRedirectUri) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(t('Redirect URI'))
              .fontSize(typeScale.caption.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
            Text(this.server.oauthRedirectUri)
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().foreground)
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text(this.copied ? t('Copied') : t('Copy'))
            .fontSize(typeScale.secondary.fontSize)
            .fontColor(appearance.tokens().link)
        }
        .width('100%')
        .constraintSize({ minHeight: 44 })
        .padding(10)
        .backgroundColor(appearance.tokens().secondary)
        .borderRadius(10)
        .accessibilityText(this.copied ? t('Copied') : t('Copy redirect URI'))
        .onClick((): void => { void this.copyRedirect(); })
      }
      if (this.hint()?.helpUrl) {
        Text(t('Create {name} OAuth client', this.issuerValues()))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().link)
          .constraintSize({ minHeight: 44 })
          .accessibilityText(t('Create {name} OAuth client', this.issuerValues()))
          .onClick((): void => { this.openIssuerHelp(); })
      }
      Text(t('Setup guide'))
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().link)
        .constraintSize({ minHeight: 44 })
        .accessibilityText(t('Setup guide'))
        .onClick((): void => { void app.openExternal(MCP_OAUTH_CLIENT_GUIDE_URL); })
      Field({
        label: t('Client ID'), placeholder: t('Client ID'), value: this.clientId, maxLength: 512,
        disabled: this.busy, onChange: (value: string): void => { this.clientId = value; },
      })
      Field({
        label: this.secretLabel(),
        placeholder: this.secretReq().keepsStoredSecret ? t('Stored encrypted') : this.secretLabel(),
        value: this.clientSecret, secure: true, maxLength: 4096, disabled: this.busy,
        onChange: (value: string): void => { this.clientSecret = value; },
      })
      Column({ space: 8 }) {
        ActionButton({
          label: this.busy ? t('Connecting…') : t('Save and sign in'), kind: 'primary', busy: this.busy,
          disabled: !this.canSubmit(), onTap: (): void => { void this.save(); },
        })
        if (this.cancellable) {
          ActionButton({
            label: t('Cancel'), kind: 'secondary', disabled: this.busy,
            onTap: (): void => { this.onCancel(); },
          })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding({ top: 10 })
    .alignItems(HorizontalAlign.Start)
  }
}
