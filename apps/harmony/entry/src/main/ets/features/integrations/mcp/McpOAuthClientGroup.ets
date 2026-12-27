// Full pre-registered MCP OAuth client fields, including scope and authorization parameters.
import { appearance } from '../../../uikit/theme';
import { typeScale } from '../../../uikit/tokens.generated';
import { Field } from '../../../uikit/controls';
import { t } from '../../../i18n/i18n';
import { app } from '../../../app/app-state';
import { putClipboard } from '../../chat/bubble-clipboard';
import type { McpServerDraft } from './mcp-rules';
import { mcpDraftText } from './mcp-rules';
import { MCP_OAUTH_CLIENT_GUIDE_URL, mcpOAuthIssuerHint, mcpOAuthSecretRequirement } from '../../approvals/mcp-oauth-issuers';

@ComponentV2
export struct McpOAuthClientGroup {
  @Param draft: McpServerDraft = {
    name: '', endpoint: '', token: '', transport: 'streamable_http', headerName: '', headerValue: '',
    oauthClientId: '', oauthClientSecret: '', oauthScope: '', oauthParams: '', verbatimResults: false,
  };
  @Param storedClientId: string = '';
  @Param redirectUri: string = '';
  @Param authorizationServer: string = '';
  @Param busy: boolean = false;
  @Local copied: boolean = false;
  @Event onChange: (draft: McpServerDraft) => void = (_draft: McpServerDraft): void => {};

  private hintName(): string {
    return mcpOAuthIssuerHint(this.authorizationServer)?.name ?? '';
  }

  private hintValues(): Record<string, string | number> {
    const values: Record<string, string | number> = {};
    values['name'] = this.hintName();
    return values;
  }

  private secretRequired(): boolean {
    return mcpOAuthSecretRequirement(this.authorizationServer, this.storedClientId,
      this.draft.oauthClientId, this.draft.oauthClientSecret).missingSecret;
  }

  private async copyRedirect(): Promise<void> {
    this.copied = await putClipboard(this.redirectUri);
  }

  build() {
    Column({ space: 10 }) {
      if (this.redirectUri) {
        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(t('Redirect URI'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
            Text(this.redirectUri)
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
        .padding(10)
        .backgroundColor(appearance.tokens().secondary)
        .borderRadius(10)
        .accessibilityText(this.copied ? t('Copied') : t('Copy redirect URI'))
        .onClick((): void => { void this.copyRedirect(); })
      }
      if (mcpOAuthIssuerHint(this.authorizationServer)?.helpUrl) {
        Text(t('Create {name} OAuth client', this.hintValues()))
          .fontSize(typeScale.secondary.fontSize)
          .fontColor(appearance.tokens().link)
          .constraintSize({ minHeight: 44 })
          .onClick((): void => {
            const help = mcpOAuthIssuerHint(this.authorizationServer)?.helpUrl;
            if (help) void app.openExternal(help);
          })
      }
      Text(t('Setup guide'))
        .fontSize(typeScale.secondary.fontSize)
        .fontColor(appearance.tokens().link)
        .constraintSize({ minHeight: 44 })
        .onClick((): void => { void app.openExternal(MCP_OAUTH_CLIENT_GUIDE_URL); })
      Field({
        label: t('OAuth client ID (optional)'), value: this.draft.oauthClientId, maxLength: 512, disabled: this.busy,
        onChange: (value: string): void => { this.onChange(mcpDraftText(this.draft, 'oauthClientId', value)); },
      })
      if (this.draft.oauthClientId.trim()) {
        Field({
          label: this.secretRequired() ? t('Client secret') : t('Client secret (optional)'),
          placeholder: this.storedClientId === this.draft.oauthClientId && this.storedClientId
            ? t('Stored encrypted') : t('Client secret (optional)'),
          value: this.draft.oauthClientSecret, secure: true, maxLength: 4096, disabled: this.busy,
          onChange: (value: string): void => { this.onChange(mcpDraftText(this.draft, 'oauthClientSecret', value)); },
        })
        Field({
          label: t('Scopes (optional)'), value: this.draft.oauthScope, maxLength: 2000, disabled: this.busy,
          onChange: (value: string): void => { this.onChange(mcpDraftText(this.draft, 'oauthScope', value)); },
        })
        Field({
          label: t('Authorization parameters (optional)'), placeholder: 'access_type=offline&prompt=consent',
          value: this.draft.oauthParams, maxLength: 1000, disabled: this.busy,
          onChange: (value: string): void => { this.onChange(mcpDraftText(this.draft, 'oauthParams', value)); },
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
