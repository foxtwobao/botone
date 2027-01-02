import type { common } from '@kit.AbilityKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { subscribeSpaceChange } from '../../realtime/roster';
import { contextIsCurrent } from '../../query/query-cache';
import { capturePageScope } from './page-scope';
import { safePageUrl } from './page-bridge-rules';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { rpc, captureContext } from '../../net/rpc';
import { errorText } from '../../net/errors';
import { decodeRows } from '../../contract/decode';
import { ModelMenuRow, ModelPageHeader, ModelSettingsRow, type ModelMenuChoice } from '../models/ui/model-controls';
import {
  decodePageDetail, decodePageGrant, type PageDetailView, type PageGrantView,
} from '../../contract/decode-pages';
import { app } from '../../app/app-state';
import { putClipboard } from '../chat/bubble-clipboard';

@ComponentV2
export struct PageSharePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param pageId: string = '';
  @Param spaceId: string = '';
  @Local page: PageDetailView | null = null;
  @Local grants: PageGrantView[] = [];
  @Local error: string = '';
  @Local email: string = '';
  @Local busy: boolean = false;
  private generation: number = 0;

  private off: (() => void) | null = null;
  private share: systemShare.ShareController | null = null;

  aboutToAppear(): void {
    this.off = subscribeSpaceChange((kind: string): void => {
      if (kind === 'pages' && !this.busy) void this.load();
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.generation += 1;
    this.off?.();
    this.share = null;
  }

  @Monitor('pageId', 'spaceId')
  onPageChange(): void {
    this.page = null;
    this.grants = [];
    this.email = '';
    void this.load();
  }

  private async load(): Promise<void> {
    const generation = ++this.generation;
    this.error = '';
    this.busy = true;
    const current = capturePageScope();
    try {
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const detailInput: Record<string, Object> = {};
      detailInput['pageId'] = this.pageId;
      detailInput['link'] = true;
      const detail = await rpc('pages/get', detailInput, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      const page = decodePageDetail(detail as Object);
      if (page === null || page.id !== this.pageId) throw new Error(t("This page couldn't be shown."));
      this.page = page;
      this.grants = [];
      if (page.visibility !== 'people') return;
      const grantsInput: Record<string, Object> = {};
      grantsInput['pageId'] = this.pageId;
      const people = await rpc('pageReviews/grants', grantsInput, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      this.grants = decodeRows(people as Object, decodePageGrant) ?? [];
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  private async setVisibility(visibility: string, spaceAccess: string | null = null): Promise<void> {
    if (this.busy || (visibility === 'link' && this.hasLists())) return;
    if (this.page?.visibility === visibility && (this.page.sharing?.spaceAccess ?? null) === spaceAccess) return;
    this.busy = true;
    this.error = '';
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['visibility'] = visibility;
      if (spaceAccess !== null) input['spaceAccess'] = spaceAccess;
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      await rpc('pages/setVisibility', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      await this.load();
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  private async grant(email: string, access: string | null): Promise<void> {
    if (this.busy || !email) return;
    this.busy = true;
    this.error = '';
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['email'] = email;
      if (access !== null) input['access'] = access;
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      await rpc('pageReviews/grant', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      if (access === null) this.email = '';
      await this.load();
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  private hasLists(): boolean {
    return (this.page?.sharing?.lists.length ?? 0) > 0;
  }

  private choices(person: boolean): ModelMenuChoice[] {
    const actions: ModelMenuChoice[] = [];
    if (this.page?.sharing?.editable) {
      actions.push({ key: 'view', label: t('Can view') });
      actions.push({ key: 'edit', label: t('Can edit') });
    }
    if (person) actions.push({ key: 'remove', label: t('Remove access'), destructive: true });
    return actions;
  }

  private link(): string {
    const page = this.page;
    if (!page?.shareUrl || this.busy || (page.visibility !== 'link'
      && (page.visibility !== 'people' || this.grants.length === 0))) return '';
    return /^https?:/i.test(page.shareUrl) && safePageUrl(page.shareUrl) ? page.shareUrl : '';
  }

  private async linkAction(action: string): Promise<void> {
    const link = this.link();
    if (!link) return;
    this.error = '';
    const generation = this.generation;
    const current = capturePageScope();
    let controller: systemShare.ShareController | null = null;
    try {
      if (action === 'copy') {
        if (!await putClipboard(link) && generation === this.generation && current()) {
          this.error = t('Could not copy the link.');
        }
      } else if (action === 'open') {
        if (!await app.openExternal(link) && generation === this.generation && current()) {
          this.error = t('Something went wrong. Try again.');
        }
      } else {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        const record: systemShare.SharedRecord = {
          utd: uniformTypeDescriptor.UniformDataType.HYPERLINK, content: link, title: this.page?.title ?? '',
        };
        controller = new systemShare.ShareController(new systemShare.SharedData(record));
        this.share = controller;
        controller.on('dismiss', (): void => { if (this.share === controller) this.share = null; });
        await controller.show(context, { selectionMode: systemShare.SelectionMode.SINGLE });
      }
    } catch (err) {
      if (this.share === controller) this.share = null;
      if (generation === this.generation && current()) this.error = t('Something went wrong. Try again.');
    }
  }

  private confirmRevoke(person: PageGrantView): void {
    if (this.busy) return;
    this.getUIContext().showAlertDialog({
      title: t('Remove access?'),
      message: person.email,
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Remove access'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.revoke(person);
        } },
      ],
    });
  }

  private async revoke(person: PageGrantView): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.error = '';
    const generation = this.generation;
    const current = capturePageScope();
    try {
      const input: Record<string, Object> = {};
      input['pageId'] = this.pageId;
      input['grantId'] = person.id;
      const context = await captureContext(this.spaceId || null);
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      await rpc('pageReviews/revoke', input, { context: context });
      if (generation !== this.generation || !contextIsCurrent(context)) return;
      await this.load();
    } catch (err) {
      if (generation === this.generation && current()) this.error = errorText(err);
    } finally {
      if (generation === this.generation) this.busy = false;
    }
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({ title: t('Share'), onBack: (): void => { this.stack.pop(); } })
        ErrorText({ message: this.error })
        if (this.page === null && this.busy) {
          LoadingProgress().width(28).height(28).color(appearance.tokens().foreground)
        } else if (this.page === null && this.error) {
          ActionButton({ label: t('Try again'), kind: 'secondary', onTap: (): void => { void this.load(); } })
        }
        if (this.page !== null) {
          Scroll() {
            Column({ space: 8 }) {
              ModelSettingsRow({ title: this.page.ownerName, value: t('Owner'), interactive: false })
              ModelSettingsRow({
                title: t('Only you'), disabled: this.busy, selected: this.page.visibility === 'private',
                detail: this.page.visibility === 'people' ? t('Removes everyone you added')
                  : this.page.visibility === 'link' ? t('The shared link stops working') : '',
                onTap: (): void => { void this.setVisibility('private'); },
              })
              if (this.page.sharing?.hasSpaceMembers || this.page.sharing?.spaceAccess) {
                ModelSettingsRow({
                  title: t('Everyone in this Space'), disabled: this.busy,
                  selected: this.page.visibility === 'people' && !!this.page.sharing?.spaceAccess,
                  detail: this.page.visibility === 'link' ? t('The shared link stops working') : '',
                  onTap: (): void => { void this.setVisibility('people', this.page?.sharing?.spaceAccess ?? 'view'); },
                })
              }
              ModelSettingsRow({
                title: t('Specific people'), disabled: this.busy,
                selected: this.page.visibility === 'people' && !this.page.sharing?.spaceAccess,
                detail: this.page.visibility === 'link' ? t('The shared link stops working') : '',
                onTap: (): void => { void this.setVisibility('people'); },
              })
              ModelSettingsRow({
                title: t('Anyone with the link'), disabled: this.busy || this.hasLists(),
                selected: this.page.visibility === 'link',
                detail: this.hasLists() ? t('Not for pages that show lists') : this.page.visibility === 'people'
                  ? t('Anyone can view. Removes people you added.') : t('No sign-in needed'),
                onTap: (): void => { void this.setVisibility('link'); },
              })
              if (this.page.visibility === 'people') {
                if (this.page.sharing?.spaceAccess && this.page.sharing.editable) {
                  ModelMenuRow({
                    label: t('What everyone in this Space can do'), disabled: this.busy,
                    choices: this.choices(false), selected: this.page.sharing.spaceAccess,
                    value: this.page.sharing.spaceAccess === 'edit' ? t('Can edit') : t('Can view'),
                    onSelect: (key: string): void => { void this.setVisibility('people', key); },
                  })
                }
                Row({ space: 8 }) {
                  TextInput({ text: $$this.email, placeholder: t('Account email') })
                    .layoutWeight(1)
                    .height(44)
                    .maxLength(254)
                    .type(InputType.Email)
                    .accessibilityText(t('Account email'))
                    .fontSize(typeScale.body.fontSize)
                    .backgroundColor(appearance.tokens().card)
                    .borderRadius(10)
                  ActionButton({
                    label: t('Add'), kind: 'secondary', busy: this.busy, disabled: !this.email.trim(),
                    onTap: (): void => { void this.grant(this.email.trim(), null); },
                  })
                }
                .width('100%')
                ForEach(this.grants, (person: PageGrantView): void => {
                  ModelMenuRow({
                    label: person.email, disabled: this.busy, choices: this.choices(true), selected: person.access,
                    value: person.access === 'edit' ? t('Can edit') : t('Can view'),
                    onSelect: (key: string): void => {
                      if (key === 'remove') this.confirmRevoke(person);
                      else if (key !== person.access) void this.grant(person.email, key);
                    },
                  })
                }, (person: PageGrantView): string => `${person.id}-${person.access}`)
              }
              if (this.link()) {
                ModelSettingsRow({
                  title: this.page.visibility === 'people' ? t('Copy review link') : t('Copy link'),
                  onTap: (): void => { void this.linkAction('copy'); },
                })
                ModelSettingsRow({ title: t('Share link'), onTap: (): void => { void this.linkAction('share'); } })
                ModelSettingsRow({ title: t('Open in browser'), onTap: (): void => { void this.linkAction('open'); } })
              }
            }
            .width('100%')
          }
          .layoutWeight(1)
        }
      }
      .padding(16)
      .width('100%')
      .height('100%')
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
  }
}
