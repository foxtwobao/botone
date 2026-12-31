// OrganizationMembersPage (B13, mobile (settings)/organization/members.tsx): everyone in the
// organization, and for its owner and admins the invite field, each member's role and removal,
// the month's usage with a credit budget per member, and the email domains allowed to join. One
// save controller flies the member changes; what a member made in shared Spaces stays after removal.
import type { common } from '@kit.AbilityKit';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { currentLocale, t } from '../../i18n/i18n';
import { ModelMenuChoice, ModelMenuRow, ModelPageHeader, ModelSearchField, ModelSectionLabel,
  ModelSettingsRow } from '../models/ui/model-controls';
import { SaveController } from '../../query/save-controller';
import type { SaveSend } from '../../query/save-controller';
import { app } from '../../app/app-state';
import { currentSessionGeneration, selectedSpaceId, subscribeSession, subscribeSpaceSelection } from '../../net/session';
import { rpc } from '../../net/rpc';
import { RpcError, errorText } from '../../net/errors';
import { decodeInviteResult, decodeOrganizationMembers } from '../../contract/decode-organizations';
import type { InviteResultView, OrganizationInvitationView, OrganizationMemberView,
  OrganizationMembersView } from '../../contract/decode-organizations';
import { followOrganizationChanges, organizationStore } from '../../stores/organization-store';
import { accountLabel, memberRoleLabel, organizationMemberView } from './organization-presenter';
import type { OrganizationMemberView as MemberScreenView, UsageRowView } from './organization-presenter';
import { OrganizationActionRow, OrganizationDetailRow } from './organization-rows';
import { actionBody, allowedDomainBody, invitationAddresses, invitationsBody,
  invitationCancelBody, memberBudgetBody, memberRoleBody, memberTargetBody, organizationTargetBody,
  parseCreditBudget } from './organization-rules';
import { shareLink } from './organization-share';
import { endMemberSession, memberSessionAccepts, memberSessionTicket, openMemberSession } from './member-session';
import type { MemberSessionState } from './member-session';

@ComponentV2
export struct OrganizationMembersPage {
  @Param stack: NavPathStack = new NavPathStack();
  /** The organization to list; the active one when empty. */
  @Param organizationId: string = '';
  @Local members: OrganizationMembersView | null = null;
  @Local loadError: string = '';
  @Local search: string = '';
  @Local filter: string = 'all';
  @Local email: string = '';
  @Local domain: string = '';
  @Local editingBudgetFor: string = '';
  @Local budgetAmount: string = '';
  /** The last invite's answer, for the result the success callback reports. */
  private invited: InviteResultView | null = null;
  private requestId: number = 0;
  private offStore: (() => void) | null = null;
  private offSignal: (() => void) | null = null;
  private offSpace: (() => void) | null = null;
  private offSession: (() => void) | null = null;
  private session: MemberSessionState = openMemberSession(-1);
  @Local change: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      const session = this.session;
      if (!this.canWrite()) return;
      const organizationId = this.targetId();
      const kind = String(input['kind'] ?? '');
      const target = String(input['target'] ?? '');
      if (kind === 'invite') {
        const decoded = decodeInviteResult(await send('organizations/invitations/createMany',
          invitationsBody(organizationId, invitationAddresses(target))));
        if (session !== this.session || !this.canWrite()) return;
        if (decoded === null) throw new RpcError('Unexpected response from the server');
        this.invited = decoded;
      } else if (kind === 'cancel') {
        await send('organizations/invitations/cancel', invitationCancelBody(organizationId, target));
      } else if (kind === 'removeMember') {
        await send('organizations/members/remove', memberTargetBody(organizationId, target));
      } else {
        await send('organizations/members/setRole',
          memberRoleBody(organizationId, target, String(input['role'] ?? '')));
      }
      // The member count shows on the Organization screen.
      if (session === this.session && this.live()) await organizationStore.refresh();
    },
    onSaved: (): void => {
      if (!this.live()) return;
      if (String(this.change.input?.['kind'] ?? '') === 'invite') this.reportInvited();
      void this.load();
    },
    onFailed: (error: RpcError): void => {
      if (this.rejected(error)) return;
      const kind = String(this.change.input?.['kind'] ?? '');
      this.notice(this.changeTitle(kind), errorText(error, t('Try again.')));
    },
  });
  @Local budget: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      if (!this.canWrite()) return;
      await send('organizations/members/setBudget', input);
    },
    onSaved: (): void => {
      this.editingBudgetFor = '';
      this.budgetAmount = '';
      void this.load();
    },
    onFailed: (error: RpcError): void => {
      if (this.rejected(error)) return;
      this.notice(t('Could not save budget'), errorText(error, t('Try again.')));
    },
  });
  @Local domains: SaveController = new SaveController({
    save: async (input: Record<string, Object>, send: SaveSend): Promise<void> => {
      if (!this.canWrite()) return;
      await send(String(input['kind'] ?? '') === 'addDomain'
        ? 'organizations/members/addAllowedDomain' : 'organizations/members/removeAllowedDomain',
        allowedDomainBody(this.targetId(), String(input['target'] ?? '')));
    },
    onSaved: (): void => {
      if (String(this.domains.input?.['kind'] ?? '') === 'addDomain') this.domain = '';
      void this.load();
    },
    onFailed: (error: RpcError): void => {
      if (this.rejected(error)) return;
      this.notice(t('Could not update allowed domains'), errorText(error, t('Try again.')));
    },
  });

  aboutToAppear(): void {
    this.session = openMemberSession(currentSessionGeneration());
    this.offSession = subscribeSession((): void => { this.close(true); });
    this.offSpace = subscribeSpaceSelection((): void => { this.close(true); });
    // Someone else's change to the members reaches this screen as a signal on the live stream.
    this.offSignal = followOrganizationChanges((): void => { void this.load(); });
    if (this.targetId()) {
      void this.load();
    } else {
      this.offStore = organizationStore.subscribe((): void => {
        if (this.targetId() && this.members === null) void this.load();
        else if (!this.targetId()) this.loadError = organizationStore.error;
      });
      void organizationStore.refresh();
    }
  }

  aboutToDisappear(): void {
    this.close(false);
  }

  private live(): boolean {
    return this.offSignal !== null && memberSessionTicket(this.session, currentSessionGeneration()) !== null;
  }

  private canWrite(): boolean {
    return this.live() && this.members?.canManage === true;
  }

  private close(exit: boolean): void {
    if (this.session.ended) return;
    this.session = endMemberSession(this.session);
    this.requestId += 1;
    this.offStore?.();
    this.offStore = null;
    this.offSignal?.();
    this.offSignal = null;
    this.offSession?.();
    this.offSession = null;
    this.offSpace?.();
    this.offSpace = null;
    this.members = null;
    this.invited = null;
    this.loadError = '';
    this.search = '';
    this.filter = 'all';
    this.email = '';
    this.domain = '';
    this.closeBudget();
    // reset() leaves pending inputs (including addresses) intact until the write settles.
    this.change.input = null;
    this.budget.input = null;
    this.domains.input = null;
    if (exit) this.stack.clear();
  }

  private rejected(error: RpcError): boolean {
    if (!this.live()) return true;
    if (error.status !== 401) return false;
    this.close(true);
    // A pinned write cannot recover authentication. Only an unpinned read may probe the
    // selected Space, then the session without it. Never send the mutation again.
    void this.checkAccess(currentSessionGeneration());
    return true;
  }

  private async checkAccess(session: number): Promise<void> {
    try {
      await rpc('spaces/list', {});
    } catch (err) {
      if (session === currentSessionGeneration() && !selectedSpaceId()) void app.loadMe();
    }
  }

  private targetId(): string {
    return this.organizationId || organizationStore.active()?.id || '';
  }

  private async load(): Promise<void> {
    const organizationId = this.targetId();
    if (this.offSignal === null || this.session.ended) return;
    if (!organizationId) {
      void organizationStore.refresh();
      return;
    }
    const ticket = memberSessionTicket(this.session, currentSessionGeneration());
    if (ticket === null) return;
    const requestId = ++this.requestId;
    this.loadError = '';
    try {
      const value = await rpc('organizations/members/list', organizationTargetBody(organizationId));
      if (!memberSessionAccepts(this.session, currentSessionGeneration(), ticket) || requestId !== this.requestId) return;
      const decoded = decodeOrganizationMembers(value);
      if (decoded === null) throw new RpcError('Unexpected response from the server');
      if (!decoded.canManage && (this.filter === 'guest' || this.filter === 'invited')) this.filter = 'all';
      this.members = decoded;
    } catch (err) {
      if (!memberSessionAccepts(this.session, currentSessionGeneration(), ticket) || requestId !== this.requestId) return;
      this.members = null;
      this.loadError = errorText(err instanceof RpcError ? err as RpcError : null, t('Could not load members'));
    }
  }

  /** Format visible usage once per filter, search or data change. */
  @Computed
  get view(): MemberScreenView {
    return organizationMemberView(this.members, this.search, this.filter, currentLocale());
  }

  private filterChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    for (const choice of this.view.filters) {
      choices.push({ key: choice.id, label: choice.title });
    }
    return choices;
  }

  private filterValue(): string {
    return this.view.selected?.title ?? '';
  }

  /** The name line of a member row; the address is repeated under it only when it adds something. */
  private memberLabel(member: OrganizationMemberView): string {
    return accountLabel(member.name, member.email, member.email);
  }

  private memberDetail(member: OrganizationMemberView): string {
    return this.memberLabel(member) === member.email ? '' : member.email;
  }

  private actionsLabel(name: string): string {
    const values: Record<string, string | number> = {};
    values['name'] = name;
    return t('Actions for {name}', values);
  }

  private changeTitle(kind: string): string {
    if (kind === 'invite') return t('Could not invite');
    if (kind === 'removeMember') return t('Could not remove member');
    return kind === 'cancel' ? t('Could not cancel invitation') : t('Could not change role');
  }

  /** A failure as the mobile screen reports it: what did not work, and what to do. */
  private notice(title: string, message: string): void {
    if (!this.live()) return;
    this.getUIContext().showAlertDialog({
      title: title,
      message: message,
      autoCancel: true,
      buttons: [
        { value: t('OK'), fontColor: appearance.tokens().foreground, action: (): void => {} },
      ],
    });
  }

  private invite(): void {
    if (invitationAddresses(this.email).length > 0 && !this.change.pending) void this.change.run(actionBody('invite', this.email, ''));
  }

  /** Which addresses went through, which to type again, and the links left to share by hand. */
  private reportInvited(): void {
    const invited = this.invited;
    if (invited === null) return;
    this.invited = null;
    this.email = invited.failed.join(', ');
    if (invited.failed.length > 0 || invited.manual.length > 1) {
      this.notice(invited.failed.length > 0 ? t('Could not invite the remaining addresses') : t('Invited'),
        invited.manual.length > 0 ? t('Share unsent links from Invited') : '');
    } else if (invited.manual.length === 1) {
      void this.shareInvite(invited.manual[0].email, invited.manual[0].url);
    }
  }

  private async shareInvite(email: string, url: string): Promise<void> {
    const ticket = memberSessionTicket(this.session, currentSessionGeneration());
    if (ticket === null || !this.canWrite()) return;
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await shareLink(context, url, email);
    } catch (err) {
      if (!memberSessionAccepts(this.session, currentSessionGeneration(), ticket)) return;
      const rpcError = err instanceof RpcError ? err as RpcError : null;
      this.notice(t('Could not share invite link'), errorText(rpcError, t('Try again.')));
    }
  }

  private confirmRemove(member: OrganizationMemberView): void {
    const values: Record<string, string | number> = {};
    values['name'] = this.memberLabel(member);
    this.getUIContext().showAlertDialog({
      title: t('Remove {name}?', values),
      message: t('They lose access to all spaces in this organization. Any spaces they own pass to another member or to you.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        {
          value: t('Remove'), fontColor: appearance.tokens().destructive, action: (): void => {
            void this.change.run(actionBody('removeMember', member.userId, ''));
          },
        },
      ],
    });
  }

  private changeRole(member: OrganizationMemberView): void {
    void this.change.run(actionBody('role', member.userId, member.role === 'admin' ? 'member' : 'admin'));
  }

  /** The budget as typed: cents, null for a blank field (no limit), undefined while invalid. */
  private budgetCents(): number | null | undefined {
    return parseCreditBudget(this.budgetAmount);
  }

  private editBudget(row: UsageRowView): void {
    this.budgetAmount = row.usage.budgetCents === null ? '' : String(row.usage.budgetCents / 100);
    this.editingBudgetFor = row.userId;
  }

  private closeBudget(): void {
    this.editingBudgetFor = '';
    this.budgetAmount = '';
  }

  private saveBudget(userId: string): void {
    const cents = this.budgetCents();
    if (cents === undefined || this.budget.pending) return;
    void this.budget.run(memberBudgetBody(this.targetId(), userId, cents));
  }

  private addDomain(): void {
    const added = this.domain.trim();
    if (added && !this.domains.pending) void this.domains.run(actionBody('addDomain', added, ''));
  }

  private removeDomain(removed: string): void {
    if (!this.domains.pending) void this.domains.run(actionBody('removeDomain', removed, ''));
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: t('Members'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 18 }) {
            if (this.loadError) {
              ErrorText({ message: this.loadError })
              ActionButton({
                label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); },
              })
            }
            if (this.members === null && !this.loadError) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
                Text(t('Loading…'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(24)
            }
            if (this.members !== null) {
              if (this.view.canManage) {
                Column() {
                  Field({
                    label: t('Email'),
                    placeholder: t('Emails separated by commas'),
                    value: this.email,
                    disabled: this.change.pending,
                    onChange: (value: string): void => { this.email = value; },
                    onSubmit: (): void => { this.invite(); },
                  })
                  ModelSettingsRow({
                    title: t('Invite'), tinted: true,
                    disabled: this.change.pending || invitationAddresses(this.email).length === 0,
                    onTap: (): void => { this.invite(); },
                  })
                }
                .width('100%')
                .clip(true)
                .borderRadius(12)
              }

              Column({ space: 6 }) {
                ModelSectionLabel({ label: t('Members') })
                Column({ space: 10 }) {
                  ModelSearchField({
                    value: this.search,
                    placeholder: t('Search members'),
                    onChange: (value: string): void => { this.search = value; },
                  })
                  ModelMenuRow({
                    label: t('Filter members'), value: this.filterValue(), choices: this.filterChoices(),
                    selected: this.filter, onSelect: (key: string): void => { this.filter = key; },
                  })
                  Column() {
                    ForEach(this.view.visible.members, (member: OrganizationMemberView): void => {
                      if (member.manageable && this.view.canManage) {
                        OrganizationActionRow({
                          title: this.memberLabel(member),
                          detail: this.memberDetail(member),
                          value: memberRoleLabel(member.role, member.guest),
                          moreLabel: this.actionsLabel(this.memberLabel(member)),
                          disabled: this.change.pending,
                          firstLabel: member.roleChangeable
                            ? (member.role === 'admin' ? t('Make member') : t('Make admin')) : t('Remove'),
                          firstDestructive: !member.roleChangeable,
                          secondLabel: member.roleChangeable ? t('Remove') : '',
                          secondDestructive: true,
                          onFirst: (): void => {
                            if (member.roleChangeable) this.changeRole(member);
                            else this.confirmRemove(member);
                          },
                          onSecond: (): void => { this.confirmRemove(member); },
                        })
                      } else {
                        ModelSettingsRow({
                          title: this.memberLabel(member),
                          detail: this.memberDetail(member),
                          value: memberRoleLabel(member.role, member.guest),
                          interactive: false,
                        })
                      }
                    }, (member: OrganizationMemberView): string => JSON.stringify(member))
                    ForEach(this.view.visible.invitations, (invitation: OrganizationInvitationView): void => {
                      OrganizationActionRow({
                        title: invitation.email,
                        value: t('Invited'),
                        moreLabel: this.actionsLabel(invitation.email),
                        disabled: this.change.pending,
                        firstLabel: t('Share invite link'),
                        secondLabel: t('Cancel invitation'),
                        secondDestructive: true,
                        onFirst: (): void => { void this.shareInvite(invitation.email, invitation.url); },
                        onSecond: (): void => {
                          void this.change.run(actionBody('cancel', invitation.id, ''));
                        },
                      })
                    }, (invitation: OrganizationInvitationView): string => invitation.id)
                    if (this.view.visible.members.length === 0 && this.view.visible.invitations.length === 0) {
                      ModelSettingsRow({ title: t('No matches'), interactive: false })
                    }
                  }
                  .width('100%')
                  .clip(true)
                  .borderRadius(12)
                }
                .width('100%')
              }

              if (this.view.usageRows.length > 0) {
                Column({ space: 6 }) {
                  ModelSectionLabel({ label: t('Usage this month (UTC)') })
                  Column() {
                    ForEach(this.view.usageRows, (row: UsageRowView): void => {
                      OrganizationDetailRow({
                        title: row.name,
                        detail: row.summary,
                        actionLabel: row.usage.editable && this.editingBudgetFor !== row.userId
                          ? t('Edit budget') : '',
                        disabled: this.budget.pending,
                        onTap: (): void => { this.editBudget(row); },
                      })
                      if (this.editingBudgetFor === row.userId && row.usage.editable) {
                        Field({
                          label: t('Monthly credit budget (USD)'),
                          placeholder: t('USD (blank for no limit)'),
                          value: this.budgetAmount, decimal: true,
                          disabled: this.budget.pending,
                          onChange: (value: string): void => { this.budgetAmount = value; },
                        })
                        ModelSettingsRow({
                          title: this.budgetAmount.trim() ? t('Save budget') : t('Remove budget'),
                          detail: this.budgetCents() === undefined
                            ? t('Enter a USD amount with up to two decimal places.') : '',
                          tinted: true,
                          disabled: this.budget.pending || this.budgetCents() === undefined,
                          onTap: (): void => { this.saveBudget(row.userId); },
                        })
                        ModelSettingsRow({
                          title: t('Cancel'), disabled: this.budget.pending,
                          onTap: (): void => { this.closeBudget(); },
                        })
                      }
                    }, (row: UsageRowView): string => JSON.stringify(row))
                  }
                  .width('100%')
                  .clip(true)
                  .borderRadius(12)
                }
                .width('100%')
              }

              if (this.view.canManage || this.members.allowedDomains.length > 0) {
                Column({ space: 6 }) {
                  ModelSectionLabel({ label: t('Allowed domains') })
                  Column() {
                    ForEach(this.members.allowedDomains, (allowed: string): void => {
                      if (this.view.canManage) {
                        OrganizationActionRow({
                          title: allowed,
                          moreLabel: this.actionsLabel(allowed),
                          disabled: this.domains.pending,
                          firstLabel: t('Remove'),
                          firstDestructive: true,
                          onFirst: (): void => { this.removeDomain(allowed); },
                        })
                      } else {
                        ModelSettingsRow({ title: allowed, interactive: false })
                      }
                    }, (allowed: string): string => allowed)
                    if (this.view.canManage) {
                      Field({
                        label: t('Allowed domain'),
                        placeholder: 'example.com',
                        value: this.domain,
                        disabled: this.domains.pending,
                        onChange: (value: string): void => { this.domain = value; },
                        onSubmit: (): void => { this.addDomain(); },
                      })
                      ModelSettingsRow({
                        title: t('Add domain'), tinted: true,
                        disabled: this.domains.pending || this.domain.trim().length === 0,
                        onTap: (): void => { this.addDomain(); },
                      })
                    }
                  }
                  .width('100%')
                  .clip(true)
                  .borderRadius(12)
                  if (this.members.allowedDomains.length > 0) {
                    Text(t('Only email addresses on these domains can join.'))
                      .fontSize(typeScale.secondary.fontSize)
                      .fontColor(appearance.tokens().mutedForeground)
                      .width('100%')
                  }
                }
                .width('100%')
              }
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
    .backgroundColor(appearance.tokens().background)
  }
}
