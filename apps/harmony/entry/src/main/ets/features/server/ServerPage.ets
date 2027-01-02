// Server address management (design §7.2 M1): normalize → probe → switch with rollback,
// recent servers (≤5) with their saved headers, and the default server. The current address
// already has its own card, so the recent list never repeats it; removing a saved server is a
// long-press context menu, not a button on every row. B10: custom request headers (mobile
// server.tsx) — the current server's are edited in place, and an address being added starts with
// none, so one server's secrets are never sent to another. Copy reuses the mobile catalog
// msgids; errors arrive as msgids from the net layer and translate here.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { currentApiBase, switchServer } from '../../net/server-store';
import { defaultApiBase, displaySavedServer } from '../../net/endpoint';
import { removeSavedServer, savedServers } from '../../net/saved-servers';
import type { SavedServer } from '../../net/saved-servers';
import { serverHeaders } from '../../net/server-headers';
import { app } from '../../app/app-state';
import { HeaderRowsEditor } from '../models/ui/header-rows-editor';
import type { ModelHeaderRow } from '../models/connection/header-rows';
import { modelHeadersInput } from '../models/connection/header-rows';

@ComponentV2
export struct ServerPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Local url: string = '';
  @Local busy: boolean = false;
  @Local error: string = '';
  @Local servers: SavedServer[] = [];
  /** The current server's headers, as stored here; empty rows are what a new server starts with. */
  @Local currentRows: ModelHeaderRow[] = [];
  @Local addRows: ModelHeaderRow[] = [];

  aboutToAppear(): void {
    this.refreshServers();
    const headers: Record<string, string> = serverHeaders(currentApiBase());
    this.currentRows = Object.keys(headers).map((name: string): ModelHeaderRow => {
      const row: ModelHeaderRow = { name: name, value: headers[name] };
      return row;
    });
  }

  /** The rows as request headers; null with the copy shown when one is not valid. */
  private headersOf(rows: ModelHeaderRow[]): Record<string, string> | null {
    try {
      return modelHeadersInput(rows) ?? {};
    } catch (err) {
      this.error = t('Invalid custom headers');
      return null;
    }
  }

  /** Re-saves the current server with new headers: the probe checks them and the session stays. */
  private async saveHeaders(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.error = '';
    const headers: Record<string, string> | null = this.headersOf(this.currentRows);
    if (headers === null) {
      return;
    }
    this.busy = true;
    const result = await switchServer(currentApiBase(), headers);
    this.busy = false;
    if (!result.ok) {
      this.error = t(result.error);
    }
  }

  /** The current address is shown in its own card above; listing it again reads as a duplicate. */
  private refreshServers(): void {
    const current = currentApiBase();
    this.servers = savedServers().filter((entry): boolean => entry.apiBase !== current);
  }

  @Builder
  serverMenu(apiBase: string) {
    Menu() {
      MenuItem({ content: t('Remove') })
        .contentFontColor(appearance.tokens().destructive)
        .enabled(!this.busy)
        .onClick((): void => {
          void removeSavedServer(apiBase).then((): void => {
            this.refreshServers();
          });
        })
    }
  }

  private async save(target: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    // A saved server keeps the headers it was configured with; a new one takes the typed rows.
    this.error = '';
    const existing = this.servers.find((entry): boolean => entry.apiBase === target);
    const typed: Record<string, string> | null = this.headersOf(this.addRows);
    if (typed === null) {
      return;
    }
    const headers = existing !== undefined ? existing.headers : typed;
    const result = await switchServer(target, headers);
    this.busy = false;
    if (result.ok) {
      this.refreshServers();
      app.noteServerChanged();
      // A switch ended the session, so the root is the sign-in page now; the settings page under
      // this one would be an empty shell (the sign-out path clears the stack for the same reason).
      this.stack.clear();
    } else {
      this.error = t(result.error);
    }
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 20 }) {
          Text(t('Server'))
            .fontSize(typeScale.title.fontSize)
            .fontWeight(FontWeight.Bold)
            .fontColor(appearance.tokens().foreground)
            .alignSelf(ItemAlign.Start)

          Column({ space: 6 }) {
            Text(displaySavedServer(currentApiBase()))
              .fontSize(typeScale.body.fontSize)
              .fontColor(appearance.tokens().foreground)
            if (app.updateRequired) {
              Text(t('Update required'))
                .fontSize(typeScale.caption.fontSize)
                .fontColor(appearance.tokens().warning)
            }
          }
          .width('100%')
          .padding(14)
          .backgroundColor(appearance.tokens().card)
          .borderRadius(12)
          .alignItems(HorizontalAlign.Start)

          Column({ space: 12 }) {
            Text(t('Headers'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .alignSelf(ItemAlign.Start)
            HeaderRowsEditor({
              rows: this.currentRows, disabled: this.busy,
              onChange: (rows: ModelHeaderRow[]): void => { this.currentRows = rows; },
            })
            ActionButton({
              label: t('Save'),
              kind: 'secondary',
              disabled: this.busy,
              onTap: (): void => { void this.saveHeaders(); },
            })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          Field({
            label: t('Add server URL'),
            placeholder: t('Enter a server URL'),
            value: this.url,
            disabled: this.busy,
            onChange: (value: string): void => {
              this.url = value;
            },
          })
          HeaderRowsEditor({
            rows: this.addRows, disabled: this.busy,
            onChange: (rows: ModelHeaderRow[]): void => { this.addRows = rows; },
          })
          ErrorText({ message: this.error })
          ActionButton({
            label: this.busy ? t('Checking…') : t('Save'),
            busy: this.busy,
            disabled: !this.url.trim(),
            onTap: (): void => {
              void this.save(this.url.trim());
            },
          })
          ActionButton({
            label: t('Use default server'),
            kind: 'secondary',
            disabled: this.busy || currentApiBase() === defaultApiBase(),
            onTap: (): void => {
              void this.save(defaultApiBase());
            },
          })

          if (this.servers.length > 0) {
            Text(t('Recent servers'))
              .fontSize(typeScale.secondary.fontSize)
              .fontColor(appearance.tokens().mutedForeground)
              .alignSelf(ItemAlign.Start)
            Column({ space: 8 }) {
              ForEach(this.servers, (entry: SavedServer): void => {
                Row() {
                  Text(displaySavedServer(entry.apiBase))
                    .fontSize(typeScale.body.fontSize)
                    .fontColor(appearance.tokens().foreground)
                    .layoutWeight(1)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .width('100%')
                .padding(12)
                .backgroundColor(appearance.tokens().card)
                .borderRadius(12)
                .onClick((): void => {
                  void this.save(entry.apiBase);
                })
                .bindContextMenu(this.serverMenu(entry.apiBase), ResponseType.LongPress)
              }, (entry: SavedServer): string => entry.apiBase)
            }
            .width('100%')
          }
        }
        .width('100%')
        .padding(20)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
      .scrollBar(BarState.Off)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
  }
}
