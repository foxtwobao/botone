// Bot access editor, including Space/selected people and private-chat organization distribution.
import { appearance } from '../../uikit/theme';
import { t } from '../../i18n/i18n';
import { ModelMenuRow, ModelSectionLabel, ModelSettingsRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { BotManagementStore } from './bot-management-store';
import type { BotAccessMemberView, BotAccessPersonView } from '../../contract/decode-bots';
import { addAccessMember, changeAccessMember } from './bot-settings-rules';

@ComponentV2
export struct BotSharingSection {
  @Param botId: string = '';
  @Param privateChats: boolean = false;
  @Param store: BotManagementStore = new BotManagementStore('');

  private roles(remove: boolean): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [{ key: 'user', label: t('Can use') }];
    if (!this.privateChats) choices.push({ key: 'editor', label: t('Can edit') });
    if (remove) choices.push({ key: 'remove', label: t('Remove'), destructive: true });
    return choices;
  }

  private accessChoices(): ModelMenuChoice[] {
    return [
      { key: 'space', label: t('Everyone in Space') },
      { key: 'selected', label: t('Selected people'), disabled: !!this.store.access?.canRestrictReason },
    ];
  }

  private addable(): BotAccessPersonView[] {
    const access = this.store.access;
    if (access === null) return [];
    return access.spaceMembers.filter((person: BotAccessPersonView): boolean =>
      !access.members.some((member: BotAccessMemberView): boolean => member.userId === person.userId));
  }

  private addableChoices(): ModelMenuChoice[] {
    return this.addable().map((person: BotAccessPersonView): ModelMenuChoice => ({
      key: person.userId, label: person.name || person.email,
    }));
  }

  private organizationChoices(): ModelMenuChoice[] {
    return (this.store.access?.organizationSharing?.people ?? []).map(
      (person: BotAccessPersonView): ModelMenuChoice => ({
        key: person.userId, label: person.name || person.email,
      }));
  }

  private baseBody(access: string): Record<string, Object> {
    const body: Record<string, Object> = {};
    body['expectedUpdatedAt'] = this.store.access?.updatedAt ?? '';
    body['access'] = access;
    return body;
  }

  private confirmScope(next: string): void {
    const access = this.store.access;
    if (access === null || next === access.access || this.store.pending) return;
    this.getUIContext().showAlertDialog({
      title: next === 'space' ? t('Share with everyone in this Space?') : t('Limit access to owners?'),
      autoCancel: true, message: '',
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Continue'), fontColor: appearance.tokens().foreground, action: (): void => {
          const body = this.baseBody(next);
          body['spaceRole'] = this.privateChats ? 'user' : access.spaceRole;
          body['members'] = [];
          void this.store.saveAccess(this.botId, body);
        } },
      ],
    });
  }

  private changeMember(person: BotAccessMemberView, role: string): void {
    const access = this.store.access;
    if (access === null || this.store.pending) return;
    const body = this.baseBody('selected');
    body['members'] = changeAccessMember(access.members, person.userId, role);
    void this.store.saveAccess(this.botId, body);
  }

  private addPerson(userId: string): void {
    const access = this.store.access;
    if (access === null || this.store.pending) return;
    const body = this.baseBody('selected');
    body['members'] = addAccessMember(access.members, userId);
    void this.store.saveAccess(this.botId, body);
  }

  private distribute(person: BotAccessPersonView): void {
    const access = this.store.access;
    const sharing = access?.organizationSharing;
    if (access === null || sharing === null || sharing === undefined || this.store.pending) return;
    this.getUIContext().showAlertDialog({
      title: t('Add {email} to {name}?', { 'email': person.email, 'name': sharing.spaceName }),
      message: t('They can use this bot in a private chat and access all shared content in this Space. Only owners can edit this bot.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Add to Space'), fontColor: appearance.tokens().foreground, action: (): void => {
          void this.store.distributeBot(this.botId, person.userId, access.updatedAt);
        } },
      ],
    });
  }

  private person(userId: string): BotAccessPersonView | null {
    return this.store.access?.organizationSharing?.people.find(
      (candidate: BotAccessPersonView): boolean => candidate.userId === userId) ?? null;
  }

  build() {
    if (this.store.accessLoaded) {
      ModelSectionLabel({ label: t('Share') })
      if (this.store.access === null) {
        ModelSettingsRow({ title: t('Could not load access'), value: t('Retry'), tinted: true,
          onTap: (): void => { void this.store.loadAccess(this.botId); } })
          .clip(true)
          .borderRadius(12)
      } else {
        Column() {
          ModelMenuRow({
            label: t('Who can use'), value: this.store.access!.access === 'space'
              ? t('Everyone in Space') : t('Selected people'),
            choices: this.accessChoices(), selected: this.store.access!.access,
            disabled: this.store.pending !== '',
            onSelect: (access: string): void => { this.confirmScope(access); },
          })
          if (this.store.access!.access === 'space' && !this.privateChats) {
            ModelMenuRow({
              label: t('Space members'), value: this.store.access!.spaceRole === 'editor'
                ? t('Can edit') : t('Can use'),
              choices: this.roles(false), selected: this.store.access!.spaceRole,
              disabled: this.store.pending !== '',
              onSelect: (role: string): void => {
                const body = this.baseBody('space');
                body['spaceRole'] = role;
                void this.store.saveAccess(this.botId, body);
              },
            })
          }
          if (this.store.access!.access === 'selected') {
            ForEach(this.store.access!.members, (member: BotAccessMemberView): void => {
              ModelMenuRow({
                label: member.name || member.email,
                value: this.privateChats || member.role === 'user' ? t('Can use') : t('Can edit'),
                choices: this.roles(true), selected: member.role,
                disabled: this.store.pending !== '',
                onSelect: (role: string): void => { this.changeMember(member, role); },
              })
            }, (member: BotAccessMemberView): string => member.userId)
            if (this.addable().length > 0) {
              ModelMenuRow({
                label: t('Space members'), value: t('Add person'), choices: this.addableChoices(),
                selected: '', disabled: this.store.pending !== '',
                onSelect: (userId: string): void => { this.addPerson(userId); },
              })
            }
          }
          if (this.privateChats && this.store.access!.organizationSharing !== null) {
            ModelMenuRow({
              label: t('Organization members'), value: t('Add to Space'),
              choices: this.organizationChoices(), selected: '', disabled: this.store.pending !== '',
              onSelect: (userId: string): void => {
                const person = this.person(userId);
                if (person !== null) this.distribute(person);
              },
            })
          }
        }
        .width('100%')
        .clip(true)
        .borderRadius(12)
      }
    }
  }
}
