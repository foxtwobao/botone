// New bot: reserve its illustrated identity, balance the untouched look against this Space's bots,
// and replace the form with the new chat so Back never returns to a completed create form.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { selectedSpaceId } from '../../net/session';
import { rosterStore } from '../../stores/roster-store';
import { spaceStore } from '../../stores/space-store';
import { spaceSwitcher } from '../spaces/space-switch-controller';
import { newClientNonce } from '../../thread/thread-send';
import type { SpaceSummaryView } from '../../contract/decode';
import type { ThreadRoute } from '../chat/thread-route';
import { ModelMenuRow, ModelPageHeader } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { BotManagementStore } from './bot-management-store';
import { BotLookAvatar, BotLookPicker } from './bot-look-view';
import {
  newBotLook,
  newBotLookInput,
  organicAvatarFamily,
  organicPreviewIdentities,
  ORGANIC_AVATAR_HEART_FAMILY,
  reseedBotLook,
  resolveAvatarSet,
} from './bot-look-rules';
import type { ExistingBotLook, NewBotLook } from './bot-look-rules';
import { BOT_NAME_MAX_LENGTH } from './bot-settings-rules';
import { CreationLock } from '../../query/save-controller';
import { cancelFocusPrompt } from '../../thread/focus-prompt';

function reservedBotId(): string {
  let id = '';
  do {
    id = `c${newClientNonce().replace(/-/g, '').slice(0, 24)}`;
  } while (organicAvatarFamily(id) === ORGANIC_AVATAR_HEART_FAMILY);
  return id;
}

@ComponentV2
export struct NewBotPage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param spaceId: string = '';
  @Local selectedSpace: string = this.spaceId || selectedSpaceId();
  @Local store: BotManagementStore = new BotManagementStore(this.selectedSpace);
  @Local creation: CreationLock = new CreationLock();
  @Local name: string = '';
  @Local avatarSet: string = 'organic';
  @Local look: NewBotLook = newBotLook([], (): number => Math.random(), reservedBotId());
  @Local ready: boolean = false;
  @Local botsLocked: boolean = false;
  @Local targetMissing: boolean = false;
  private active: boolean = false;
  private picked: boolean = false;
  private preparing: number = 0;
  private modelRedirected: boolean = false;
  private identities: string[] = organicPreviewIdentities();

  aboutToAppear(): void {
    this.active = true;
    void this.prepare();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.preparing += 1;
  }

  private spaceChoices(): ModelMenuChoice[] {
    return spaceStore.spaces.map((space: SpaceSummaryView): ModelMenuChoice => ({
      key: space.id, label: space.name,
    }));
  }

  private selectedSpaceName(): string {
    return spaceStore.spaces.find((space: SpaceSummaryView): boolean => space.id === this.selectedSpace)?.name
      ?? t('Select');
  }

  private async prepare(): Promise<void> {
    const generation = ++this.preparing;
    const spaceId = this.selectedSpace;
    this.ready = false;
    this.targetMissing = false;
    const gate = await this.store.firstBotGate(spaceId);
    if (!this.active || generation !== this.preparing || spaceId !== this.selectedSpace) return;
    this.avatarSet = resolveAvatarSet(gate.avatarSet);
    this.botsLocked = gate.botsLocked;
    this.ready = true;
    if (gate.needsModel) {
      this.openModels(gate.modelSpaceId);
      return;
    }
    if (!this.picked) {
      const existing: ExistingBotLook[] = gate.bots.map((bot): ExistingBotLook => ({
        id: bot.id, color: bot.color, avatarSet: bot.avatarSet,
      }));
      this.look = reseedBotLook(this.look, existing, (): number => Math.random());
    }
  }

  private openModels(modelSpaceId: string): void {
    if (this.modelRedirected) return;
    this.modelRedirected = true;
    const route: ThreadRoute = {
      botId: '', groupId: '', title: '', spaceId: modelSpaceId || undefined,
    };
    this.stack.replacePathByName('models', route);
  }

  private chooseSpace(spaceId: string): void {
    if (this.creation.pending || spaceId === this.selectedSpace) return;
    if (!spaceStore.spaces.some((space: SpaceSummaryView): boolean => space.id === spaceId)) {
      this.targetMissing = true;
      return;
    }
    this.selectedSpace = spaceId;
    this.store = new BotManagementStore(spaceId);
    void this.prepare();
  }

  private async createBot(): Promise<void> {
    await this.creation.run(async (): Promise<void> => { await this.performCreate(); });
  }

  private async performCreate(): Promise<void> {
    const name = this.name.trim();
    if (!name || !this.ready || this.botsLocked || this.store.pending) return;
    const spaceId = this.selectedSpace;
    const gate = await this.store.firstBotGate(spaceId);
    if (!this.active || spaceId !== this.selectedSpace) return;
    if (gate.needsModel) {
      this.openModels(gate.modelSpaceId);
      return;
    }
    const appearance = newBotLookInput(this.avatarSet, this.look);
    const body: Record<string, Object> = {};
    body['name'] = name;
    body['color'] = appearance.color;
    body['notifyOnFinish'] = true;
    if (appearance.id !== undefined) body['id'] = appearance.id;
    if (appearance.avatarFamily !== undefined) body['avatarFamily'] = appearance.avatarFamily;
    const bot = await this.store.createBot(body, gate.firstBot);
    if (!this.active || bot === null) {
      if (bot !== null) cancelFocusPrompt(bot.id);
      return;
    }
    if (selectedSpaceId() !== spaceId) await spaceSwitcher.switchTo(spaceId);
    if (selectedSpaceId() !== spaceId) {
      // The bot exists, but a failed Space proof cannot open a chat under the old Space's scope.
      cancelFocusPrompt(bot.id);
      this.stack.clear();
      return;
    }
    await rosterStore.load();
    if (!this.active) {
      cancelFocusPrompt(bot.id);
      return;
    }
    const route: ThreadRoute = {
      botId: bot.id, groupId: '', title: bot.name, name: bot.name, spaceId: spaceId,
    };
    this.stack.replacePathByName('chat', route);
  }

  build() {
    NavDestination() {
      Column() {
        ModelPageHeader({ title: t('New bot'), onBack: (): void => {
          if (!this.creation.pending) this.stack.pop();
        } })
        Scroll() {
          Column({ space: 20 }) {
            Row() {
              BotLookAvatar({
                color: this.look.color,
                identity: this.avatarSet === 'organic' ? this.look.identity : this.look.id,
                avatarSet: this.avatarSet, diameter: 96,
              })
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .margin({ top: 8, bottom: 4 })
            if (spaceStore.spaces.length > 1 || this.targetMissing) {
              ModelMenuRow({
                label: t('Space'), value: this.selectedSpaceName(), choices: this.spaceChoices(),
                selected: this.selectedSpace, disabled: this.creation.pending,
                onSelect: (spaceId: string): void => { this.chooseSpace(spaceId); },
              })
              .clip(true)
              .borderRadius(12)
            }
            TextInput({ text: this.name, placeholder: t('Name your Bot') })
              .width('100%')
              .height(56)
              .maxLength(BOT_NAME_MAX_LENGTH)
              .fontSize(22)
              .fontWeight(FontWeight.Medium)
              .textAlign(TextAlign.Center)
              .fontColor(appearance.tokens().foreground)
              .placeholderColor(appearance.tokens().mutedForeground)
              .backgroundColor(appearance.tokens().card)
              .borderRadius(12)
              .accessibilityText(t('Name'))
              .enabled(!this.creation.pending)
              .onChange((value: string): void => { this.name = value; })
              .onSubmit((): void => { void this.createBot(); })
            BotLookPicker({
              value: this.look.color, identity: this.look.identity, avatarSet: this.avatarSet,
              organicIdentities: this.identities, disabled: this.creation.pending,
              onChange: (value: string, identity: string): void => {
                this.picked = true;
                this.look = { id: this.look.id, color: value, identity: identity };
              },
            })
            if (this.targetMissing) ErrorText({ message: t('Could not switch spaces') })
            ErrorText({ message: this.store.actionError })
            ActionButton({
              label: this.creation.pending ? t('Creating…') : t('Create'),
              busy: this.creation.pending,
              disabled: this.creation.pending || !this.name.trim() || !this.ready || this.botsLocked,
              onTap: (): void => { void this.createBot(); },
            })
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 12, bottom: 32 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .padding({ top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onBackPressed((): boolean => this.creation.onBackPressed())
  }
}
