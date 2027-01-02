// B10: how a link from a chat or a server-provided navigation target opens (chat-ui native/
// links.tsx useNativeLinkConfirm): at once when its site is trusted or the account turned the
// prompt off, else behind one dialog that keeps the real host visible and offers to trust the
// site. A failed trust save is ignored: the link opens either way and asks again next time.
import type { UIContext } from '@kit.ArkUI';
import { url } from '@kit.ArkTS';
import { appearance } from '../../uikit/theme';
import { t } from '../../i18n/i18n';
import { app } from '../../app/app-state';
import { linkTrust, markdownLinkSite } from '../../net/link-trust';
import { httpUrl } from '../../net/link-sites';
import { sanitizeMarkdownUrl } from '../../thread/message-links';

async function open(address: string, onFailure: () => void): Promise<void> {
  if (!(await app.openExternal(address))) {
    onFailure();
  }
}

/** Opens a link the way a chat link opens; an address the app may not follow opens nothing. */
export function openExternalLink(ui: UIContext, raw: string, onFailure?: () => void): void {
  const address: string | undefined = sanitizeMarkdownUrl(raw);
  if (address === undefined) {
    return;
  }
  const failed: () => void = onFailure ?? ((): void => {});
  if (!linkTrust.needsPrompt(address)) {
    void open(address, failed);
    return;
  }
  const parsed: url.URL | null = httpUrl(address);
  const host: string = parsed === null ? '' : parsed.host;
  const site: string | undefined = markdownLinkSite(address);
  const buttons: AlertDialogButtonOptions[] = [
    { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
  ];
  if (site !== undefined) {
    const values: Record<string, string | number> = { 'site': site };
    buttons.push({
      value: t('Always open {site}', values),
      fontColor: appearance.tokens().foreground,
      action: (): void => {
        void open(address, failed);
        linkTrust.trust(address).catch((): void => {
          // The link opened; a site that failed to save asks again next time.
        });
      },
    });
  }
  buttons.push({
    value: t('Open'),
    fontColor: appearance.tokens().foreground,
    action: (): void => {
      void open(address, failed);
    },
  });
  // Keep the actual host visible even when userinfo or the path is very long.
  ui.showAlertDialog({
    title: t('Open external link?'),
    message: `${host}\n\n${address}`,
    autoCancel: true,
    alignment: DialogAlignment.Center,
    buttons: buttons,
  });
}
