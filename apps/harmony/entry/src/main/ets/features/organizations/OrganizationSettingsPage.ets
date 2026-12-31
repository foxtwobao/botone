// OrganizationSettingsPage (B13, mobile (settings)/organization/index.tsx): the active
// organization's name, the way into its members, activity, models and integrations, its policy
// switches, and deletion. Read first, edit second: the name is an input only for its owner, and
// deleting needs the name typed back. Deletion selects a Space of another organization, so the
// whole stack is left behind once it completes.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { ModelPageHeader, ModelSectionLabel, ModelSettingsRow, ModelToggleRow } from '../models/ui/model-controls';
import { SaveController } from '../../query/save-controller';
import type { SaveSend } from '../../query/save-controller';
import { RpcError, errorText } from '../../net/errors';
import { rpc } from '../../net/rpc';
import { currentSessionGeneration, subscribeSession } from '../../net/session';
import { DeletedSpaceFallback } from '../../net/deleted-space-fallback';
import { asRecord } from '../../contract/decode';
import { decodeRemovedOrganization } from '../../contract/decode-organizations';
import type { OrganizationView } from '../../contract/decode-organizations';
import { followOrganizationChanges, organizationStore } from '../../stores/organization-store';
import type { ThreadRoute } from '../chat/thread-route';
import {
  canDeleteOrganization,
  canManageOrganizationMembers,
  organizationPolicyBody,
  organizationRenameBody,
  organizationTargetBody,
} from './organization-rules';
import { organizationPolicyRows } from './organization-presenter';
import type { PolicyRowView } from './organization-presenter';

const EMPTY_INPUT: Record<string, Object> = {};
const NAME_MAX = 60;

@ComponentV2
export struct OrganizationSettingsPage {
  @Param stack: NavPathStack = new NavPathStack();
  /** deleteOrganization: the plan choice links here with the deletion confirmation already open. */
  @Param deleteOrganization: boolean = false;
  @Local organization: OrganizationView | null = null;
  @Local organizations: OrganizationView[] = [];
  @Local loading: boolean = false;
  @Local loadError: string = '';
  @Local nameEdited: boolean = false;
  @Local nameDraft: string = '';
  @Local confirmingDelete: boolean = false;
  @Local confirmation: string = '';
  @Local storeCancelRequired: boolean = false;
  @Local billingPending: boolean = false;
  private billingRequest: number = 0;
  private offStore: (() => void) | null = null;
  private offSignal: (() => void) | null = null;
  private offSession: (() => void) | null = null;
  @Local recovery: DeletedSpaceFallback | null = null;
  @Local rename: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      // The name shows in the list behind every Space, not only this one.
      await send('organizations/rename', input);
      await organizationStore.refresh();
    },
    onSaved: (): void => {
      this.nameEdited = false;
    },
  });
  @Local policySave: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      await send('organizations/setPolicy', input);
      await organizationStore.refresh();
    },
  });
  @Local removal: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      const session = currentSessionGeneration();
      if (this.recovery === null) {
        const activeSpaceId = decodeRemovedOrganization(await send('organizations/remove', input));
        if (!activeSpaceId) throw new RpcError('Unexpected response from the server');
        if (session !== currentSessionGeneration()) return;
        this.recovery = new DeletedSpaceFallback(activeSpaceId);
        this.confirmation = '';
        this.confirmingDelete = false;
        this.billingRequest += 1;
      }
      if (!(await organizationStore.leaveDeleted(this.recovery))) {
        throw new RpcError(t('Could not switch spaces'));
      }
      if (this.offStore !== null && session === currentSessionGeneration()) this.stack.clear();
    },
  });

  aboutToAppear(): void {
    if (this.deleteOrganization) this.toggleDelete();
    this.offStore = organizationStore.subscribe((): void => {
      this.sync();
    });
    this.offSignal = followOrganizationChanges((): void => {
      if (this.confirmingDelete) void this.loadBilling();
    });
    this.offSession = subscribeSession((): void => {
      this.billingRequest += 1;
      this.recovery = null;
      this.stack.clear();
    });
    this.sync();
    void organizationStore.refresh();
  }

  aboutToDisappear(): void {
    this.billingRequest += 1;
    this.offStore?.();
    this.offSignal?.();
    this.offSession?.();
    this.offStore = null;
    this.offSignal = null;
    this.offSession = null;
  }

  /** What this page renders, mirrored from the store so the rows follow its signals. */
  private sync(): void {
    const active = organizationStore.active();
    if (this.organization !== null && this.organization.id !== active?.id) {
      this.nameEdited = false;
      this.confirmation = '';
      this.confirmingDelete = false;
      this.billingRequest += 1;
    }
    this.organization = active;
    this.organizations = organizationStore.list?.organizations ?? [];
    this.loading = organizationStore.loading && organizationStore.list === null;
    this.loadError = organizationStore.error;
  }

  private pending(): boolean {
    return this.rename.pending || this.removal.pending || this.policySave.pending;
  }

  private failure(): string {
    return this.removal.error || this.rename.error || this.policySave.error;
  }

  private renameNow(): void {
    const organization = this.organization;
    if (organization === null || this.recovery !== null) return;
    const next = (this.nameEdited ? this.nameDraft : organization.name).trim();
    if (!next || next === organization.name || this.pending()) {
      this.nameEdited = false;
      return;
    }
    this.removal.reset();
    void this.rename.run(organizationRenameBody(organization.id, next));
  }

  private memberValue(): string {
    const organization = this.organization;
    if (organization === null) return '';
    // Alone in it, its owner is offered to invite someone instead of a count of one.
    if (organization.memberCount === 1 && canManageOrganizationMembers(organization)) return t('Invite people');
    return String(organization.memberCount);
  }

  private managesMembers(): boolean {
    return this.organization !== null && canManageOrganizationMembers(this.organization);
  }

  private canDelete(): boolean {
    const organization = this.organization;
    return organization !== null && canDeleteOrganization(this.organizations, organization);
  }

  private toggleDelete(): void {
    this.confirmingDelete = !this.confirmingDelete;
    this.confirmation = '';
    this.billingRequest += 1;
    this.storeCancelRequired = false;
    if (this.confirmingDelete) void this.loadBilling();
  }

  /** Only while confirming: whether the store keeps billing after deletion. */
  private async loadBilling(): Promise<void> {
    const request = ++this.billingRequest;
    this.billingPending = true;
    try {
      const status = asRecord(await rpc('billing/status', EMPTY_INPUT));
      if (request !== this.billingRequest) return;
      this.storeCancelRequired = status !== null && status['storeCancelRequired'] === true;
    } catch (err) {
      if (request === this.billingRequest) this.storeCancelRequired = false;
    } finally {
      if (request === this.billingRequest) this.billingPending = false;
    }
  }

  private retrySwitch(): void {
    if (this.recovery !== null && !this.removal.pending) void this.removal.run(EMPTY_INPUT);
  }

  private removeNow(): void {
    if (this.recovery !== null) return;
    const organization = this.organization;
    if (organization === null || !this.canDelete() || this.pending() || this.billingPending) return;
    if (this.confirmation.trim() !== organization.name.trim()) return;
    this.rename.reset();
    void this.removal.run(organizationTargetBody(organization.id));
  }

  private open(destination: string): void {
    const organization = this.organization;
    if (organization === null) return;
    const route: ThreadRoute = { botId: '', groupId: '', title: '', organizationId: organization.id };
    this.stack.pushPathByName(destination, route);
  }

  private confirmationPlaceholder(): string {
    const values: Record<string, string | number> = {};
    values['name'] = this.organization?.name ?? '';
    return t('Type {name} to confirm', values);
  }

  private confirmationMatches(): boolean {
    return this.confirmation.trim() === (this.organization?.name ?? '').trim();
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: t('Organization'),
          onBack: (): void => { if (!this.removal.pending) this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 18 }) {
            if (this.recovery !== null && !this.removal.pending) {
              ErrorText({ message: this.removal.error || t('Could not switch spaces') })
              ActionButton({
                label: t('Retry'), kind: 'secondary',
                onTap: (): void => { this.retrySwitch(); },
              })
            } else if (this.loading || this.recovery !== null) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
                Text(t('Loading…'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(24)
            } else if (this.organization === null) {
              if (this.loadError) {
                ErrorText({ message: this.loadError })
                ActionButton({
                  label: t('Retry'), kind: 'secondary',
                  onTap: (): void => { void organizationStore.refresh(); },
                })
              }
            } else {
              Column({ space: 6 }) {
                if (this.organization.canManage) {
                  Field({
                    label: t('Name'),
                    placeholder: t('Name'),
                    value: this.nameEdited ? this.nameDraft : this.organization.name,
                    maxLength: NAME_MAX,
                    disabled: this.pending(),
                    onChange: (value: string): void => {
                      this.nameEdited = true;
                      this.nameDraft = value;
                    },
                    onSubmit: (): void => { this.renameNow(); },
                    lostFocus: (): void => { this.renameNow(); },
                  })
                } else {
                  ModelSectionLabel({ label: t('Name') })
                  ModelSettingsRow({ title: this.organization.name, interactive: false })
                }
              }
              .width('100%')

              Column() {
                ModelSettingsRow({
                  title: t('Members'), value: this.memberValue(), chevron: true, disabled: this.pending(),
                  onTap: (): void => { this.open('organizationMembers'); },
                })
                ModelSettingsRow({
                  title: t('Activity log'), chevron: true, disabled: this.pending(),
                  onTap: (): void => { this.open('organizationActivity'); },
                })
                if (this.managesMembers()) {
                  ModelSettingsRow({
                    title: t('Models'), chevron: true, disabled: this.pending(),
                    onTap: (): void => { this.open('organizationModels'); },
                  })
                  ModelSettingsRow({
                    title: t('Integrations'), chevron: true, disabled: this.pending(),
                    onTap: (): void => { this.open('organizationIntegrations'); },
                  })
                }
              }
              .width('100%')
              .clip(true)
              .borderRadius(12)

              if (this.policyRows().length > 0) {
                Column({ space: 6 }) {
                  ModelSectionLabel({ label: t('Policies') })
                  Column() {
                    ForEach(this.policyRows(), (row: PolicyRowView): void => {
                      ModelToggleRow({
                        label: row.label,
                        value: row.allowed,
                        disabled: this.pending(),
                        onChange: (allowed: boolean): void => {
                          const organization = this.organization;
                          if (organization === null) return;
                          this.removal.reset();
                          void this.policySave.run(organizationPolicyBody(organization.id, row.key, allowed));
                        },
                      })
                    }, (row: PolicyRowView): string => `${row.key}:${row.allowed}:${this.policySave.pending}`)
                  }
                  .width('100%')
                  .clip(true)
                  .borderRadius(12)
                }
                .width('100%')
              }

              if (this.canDelete()) {
                Column({ space: 6 }) {
                  Column() {
                    ModelSettingsRow({
                      title: t('Delete organization'), destructive: true, disabled: this.pending(),
                      onTap: (): void => { this.toggleDelete(); },
                    })
                    if (this.confirmingDelete) {
                      Field({
                        label: this.confirmationPlaceholder(),
                        placeholder: this.confirmationPlaceholder(),
                        value: this.confirmation,
                        disabled: this.removal.pending,
                        onChange: (value: string): void => { this.confirmation = value; },
                      })
                      ModelSettingsRow({
                        title: t('Delete'), destructive: true,
                        disabled: this.pending() || this.billingPending || !this.confirmationMatches(),
                        onTap: (): void => { this.removeNow(); },
                      })
                    }
                  }
                  .width('100%')
                  .clip(true)
                  .borderRadius(12)
                  if (this.confirmingDelete && this.storeCancelRequired) {
                    Text(t('Your App Store subscription keeps billing until you cancel it in the App Store.'))
                      .fontSize(typeScale.secondary.fontSize)
                      .fontColor(appearance.tokens().mutedForeground)
                      .width('100%')
                  }
                }
                .width('100%')
              }

              ErrorText({ message: this.failure() })
            }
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
    .onBackPressed((): boolean => this.removal.pending || this.recovery !== null)
    .backgroundColor(appearance.tokens().background)
  }

  private policyRows(): PolicyRowView[] {
    return this.managesMembers() ? organizationPolicyRows(this.organization?.policy) : [];
  }
}
