// Inline setup for an authorization server that requires a pre-registered OAuth client.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { putClipboard } from '../chat/bubble-clipboard';
import type { McpOAuthClientValues, McpOAuthServerView } from './mcp-oauth-controller';

const EMPTY_SERVER: McpOAuthServerView = {
  id: '', slug: '', name: '', description: '', transport: 'streamable_http', endpoint: '', headerKeys: [],
  enabled: true, verbatimResults: false, oauthClientId: '', oauthAuthorizationServer: '', oauthRedirectUri: '',
  revision: 1, manageable: true,
};

@ComponentV2
export struct McpOAuthClientSetup {
  @Param server: McpOAuthServerView = EMPTY_SERVER;
  @Param busy: boolean = false;
  /** Saves at the server's shown revision and starts a fresh OAuth attempt. */
  @Event onSave: (values: McpOAuthClientValues) => Promise<boolean> =
    (_values: McpOAuthClientValues): Promise<boolean> => Promise.resolve(false);
  @Event onCancel: () => void = (): void => {};
  @Local clientId: string = '';
  @Local clientSecret: string = '';
  @Local scope: string = '';
  @Local authorizationParams: string = '';
  @Local copied: boolean = false;

  aboutToAppear(): void {
    this.clientId = this.server.oauthClientId;
  }

  private async save(): Promise<void> {
    if (this.busy || !this.clientId.trim()) return;
    await this.onSave({
      clientId: this.clientId.trim(), clientSecret: this.clientSecret, scope: this.scope,
      authorizationParams: this.authorizationParams,
    });
  }

  private async copyRedirect(): Promise<void> {
    this.copied = await putClipboard(this.server.oauthRedirectUri);
  }

  build() {
    Column({ space: 10 }) {
      Text(t('Register an OAuth client with this redirect URI, then enter its client ID.'))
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
      Field({
        label: t('Client ID'), placeholder: t('Client ID'), value: this.clientId, maxLength: 512,
        disabled: this.busy, onChange: (value: string): void => { this.clientId = value; },
      })
      Field({
        label: t('Client secret (optional)'), placeholder: t('Client secret (optional)'),
        value: this.clientSecret, secure: true, maxLength: 4096, disabled: this.busy,
        onChange: (value: string): void => { this.clientSecret = value; },
      })
      Field({
        label: t('Scope (optional)'), placeholder: t('Scope (optional)'), value: this.scope,
        maxLength: 2000, disabled: this.busy, onChange: (value: string): void => { this.scope = value; },
      })
      Field({
        label: t('Authorization parameters (optional)'), placeholder: t('Authorization parameters (optional)'),
        value: this.authorizationParams, maxLength: 1000, disabled: this.busy,
        onChange: (value: string): void => { this.authorizationParams = value; },
      })
      Column({ space: 8 }) {
        ActionButton({
          label: this.busy ? t('Connecting…') : t('Save and sign in'), kind: 'primary', busy: this.busy,
          disabled: !this.clientId.trim(), onTap: (): void => { void this.save(); },
        })
        ActionButton({
          label: t('Cancel'), kind: 'secondary', disabled: this.busy,
          onTap: (): void => { this.onCancel(); },
        })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ top: 10 })
    .alignItems(HorizontalAlign.Start)
  }
}
