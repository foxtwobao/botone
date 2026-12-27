// B05 routine read/edit/create/copy. Read first; editing is an explicit mode like Expo.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { currentLocale, t } from '../../i18n/i18n';
import { errorText } from '../../net/errors';
import type { RoutineView } from '../../contract/decode-routines';
import {
  ModelMenuRow,
  ModelPageHeader,
  ModelSectionLabel,
  ModelSettingsRow,
  ModelToggleRow,
} from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import { integrationSender } from '../integrations/catalog/integration-transport';
import type { ThreadRoute } from '../chat/thread-route';
import { RoutinesController } from './routine-controller';
import type { RoutinesState } from './routine-controller';
import { RoutineScheduleEditor } from './RoutineScheduleEditor';
import {
  addRoutineTrigger,
  draftFromRoutine,
  draftWebTriggers,
  emptyRoutineDraft,
  formatRoutineEnd,
  removeRoutineTrigger,
  RoutineEditSession,
  routineCanEnd,
  routineCopy,
  routineDefaultEndDay,
  routineDraftChanged,
  routineDraftWith,
  routineDraftEventTriggered,
  routineFilter,
  routineSaveRequest,
  routineScheduleLocked,
  routineTextValue,
  routineTriggerRows,
  routineWebTriggerKeys,
} from './routine-rules';
import type { MobileRoutineDraft, RoutineSaveRequest } from './routine-rules';
import { parseBotEmailName, suggestedEmailName } from './routine-email-rules';
import { routineCronLabels, routineTranslate, routineWebTriggerLabel } from './routine-presenters';
import { cronFromPreset, deviceTimeZone } from './routine-schedule';
import type { CronPreset } from './routine-schedule';

@ComponentV2
export struct RoutinePage {
  @Param stack: NavPathStack = new NavPathStack();
  @Param botId: string = '';
  @Param botName: string = '';
  @Param routineId: string = '';
  @Param origin: string = '';
  @Param copyOf: string = '';
  @Param spaceId: string = '';
  @Local revision: number = 0;
  @Local editing: boolean = false;
  @Local saving: boolean = false;
  @Local saveError: string = '';
  @Local savedRoutineId: string = '';
  @Local zone: string = 'UTC';
  @Local emailName: string = '';
  @Local claiming: boolean = false;
  @Local claimError: string = '';
  @Local draft: MobileRoutineDraft = emptyRoutineDraft();
  private prepared: boolean = false;
  private active: boolean = false;
  private editSession: RoutineEditSession = new RoutineEditSession();
  private controller: RoutinesController = new RoutinesController(integrationSender(this.spaceId), this.botId);
  private off: (() => void) | null = null;

  aboutToAppear(): void {
    this.active = true;
    this.zone = deviceTimeZone();
    if (!this.emailName) this.emailName = suggestedEmailName(this.botName);
    if (this.off === null) {
      this.off = this.controller.subscribe((): void => {
        if (!this.active) return;
        this.revision += 1;
        this.prepareNew();
      });
    }
    this.controller.start();
    this.prepareNew();
    void this.controller.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.off?.();
    this.off = null;
    this.controller.cancel();
  }

  private state(): RoutinesState {
    void this.revision;
    return this.controller.snapshot();
  }

  private currentId(): string {
    return this.savedRoutineId || this.routineId;
  }

  private routine(): RoutineView | null {
    void this.revision;
    return this.controller.routine(this.currentId());
  }

  private copySource(): RoutineView | null {
    if (!this.copyOf) return null;
    return this.controller.routine(this.copyOf);
  }

  private template(): RoutineView | null {
    const source = this.copySource();
    if (source === null) return null;
    return routineCopy(source, t('{name} (copy)', routineTextValue('name', source.name)), Date.now());
  }

  private creating(): boolean {
    return Boolean(this.botId) && !this.currentId() && (!this.copyOf || this.template() !== null);
  }

  private prepareNew(): void {
    if (this.prepared || this.currentId()) return;
    if (this.copyOf && this.template() === null) return;
    const template = this.template();
    this.draft = template !== null ? draftFromRoutine(template) : emptyRoutineDraft();
    this.prepared = true;
    this.editing = true;
    void this.controller.loadAuxiliary();
  }

  @Monitor('routineId', 'copyOf')
  onRouteChange(): void {
    this.editSession.clear();
    this.editing = false;
    this.prepared = false;
    this.savedRoutineId = '';
    this.saveError = '';
    this.claimError = '';
    this.draft = emptyRoutineDraft();
    this.prepareNew();
  }

  private startEdit(): void {
    const routine = this.routine();
    if (routine === null) return;
    this.editSession.start(routine);
    this.draft = draftFromRoutine(this.editSession.value(routine.id)!);
    this.prepared = true;
    this.saveError = '';
    this.claimError = '';
    this.editing = true;
    this.controller.clearActionError();
    void this.controller.loadAuxiliary();
  }

  private cancel(): void {
    this.editSession.clear();
    this.claimError = '';
    if (this.creating()) this.stack.pop();
    else {
      this.editing = false;
      this.saveError = '';
    }
  }

  private showEditor(): boolean {
    return this.editing && Boolean(this.botId) && (this.creating() || this.routine() !== null)
      && (this.creating() || this.routine()?.editable !== false)
      && (!this.editSession.active() || this.editSession.matches(this.currentId()));
  }

  private editBase(): RoutineView | null {
    if (this.editSession.active()) return this.editSession.value(this.currentId());
    return this.routine();
  }

  private source(): RoutineView | null {
    return this.editBase() ?? this.template();
  }

  private dirty(): boolean {
    void this.revision;
    return routineDraftChanged(this.draft, this.editBase());
  }

  private awaitingAddress(): boolean {
    return Boolean(this.draft.emailSenders) && !this.editBase()?.emailSenders && !this.state().email?.address;
  }

  private canSave(): boolean {
    return this.dirty() && !this.saving && !this.awaitingAddress()
      && (!this.editSession.active() || this.editSession.matches(this.currentId()));
  }

  private localError(error: string): string {
    if (error === 'name') return t('Name this routine.');
    if (error === 'prompt') return t('Write what this routine should do.');
    if (error === 'cron') return t('Enter a valid five-field cron expression');
    return t('Add a trigger to run this routine.');
  }

  private async save(): Promise<void> {
    if (!this.canSave() || this.saving) return;
    const base = this.editBase();
    const template = this.template();
    const request: RoutineSaveRequest = routineSaveRequest(this.draft, base, this.botId, this.zone, template);
    if (request.kind === 'error') {
      this.saveError = this.localError(request.error);
      return;
    }
    this.saving = true;
    this.saveError = '';
    const result = await this.controller.save(this.draft, base, template, this.zone);
    if (!this.active) return;
    this.saving = false;
    if (!result.ok) {
      this.saveError = result.error === 'name' || result.error === 'prompt' || result.error === 'trigger'
        || result.error === 'cron' ? this.localError(result.error) : result.error;
      return;
    }
    this.editSession.clear();
    if (result.unchanged) {
      this.cancel();
      return;
    }
    if (result.routine !== null) this.savedRoutineId = result.routine.id;
    this.editing = false;
    this.revision += 1;
  }

  private confirmDelete(): void {
    const target = this.editBase();
    if (target === null || this.state().deleting) return;
    const title = target.name.trim() ? t('Delete "{name}"?', routineTextValue('name', target.name)) : t('Delete this routine?');
    this.getUIContext().showAlertDialog({
      title: title, message: t('This permanently deletes the routine and its run history.'), autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Delete'), fontColor: appearance.tokens().destructive, action: (): void => {
          void this.controller.remove(target.id).then((removed: boolean): void => {
            if (removed && this.active) this.stack.pop();
          });
        } },
      ],
    });
  }

  private runNow(): void {
    const routine = this.routine();
    if (routine !== null) void this.controller.runNow(routine.id);
  }

  private openRuns(): void {
    const route: ThreadRoute = {
      botId: this.botId, groupId: '', title: this.botName, botName: this.botName,
      routineId: this.currentId(), spaceId: this.spaceId || undefined,
    };
    this.stack.pushPathByName('routineRuns', route);
  }

  private openConversation(): void {
    const route: ThreadRoute = {
      botId: this.botId, groupId: '', title: this.botName || t('Bot'), spaceId: this.spaceId || undefined,
    };
    this.stack.pushPathByName('chat', route);
  }

  private makeCopy(): void {
    const routine = this.routine();
    if (routine === null) return;
    const route: ThreadRoute = {
      botId: this.botId, groupId: '', title: this.botName, botName: this.botName,
      copyOf: routine.id, spaceId: this.spaceId || undefined,
    };
    this.stack.pushPathByName('routine', route);
  }

  private triggers(): string[] {
    const routine = this.routine();
    if (routine === null) return [];
    return routineTriggerRows(routine, this.zone, currentLocale(), routineTranslate, routineCronLabels());
  }

  private nextRun(): string {
    const routine = this.routine();
    if (routine === null || !routine.active || routine.nextRunAt === null) return '';
    if (routine.scheduleDelayed === true) return t('Schedule delayed');
    return new Date(routine.nextRunAt).toLocaleString(currentLocale(), {
      weekday: 'short', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit',
    });
  }

  private endLabel(): string {
    const routine = this.routine();
    return routine?.endsAt ? formatRoutineEnd(routine.endsAt, routine.timezone, currentLocale(), new Date()) : '';
  }

  private kept() {
    return draftWebTriggers(this.source(), this.draft);
  }

  private repeats(): boolean {
    const kept = this.kept();
    return !routineScheduleLocked(this.editBase()) && routineCanEnd(this.draft.schedules.map(cronFromPreset),
      kept.watch !== null, routineDraftEventTriggered(this.draft, this.source()));
  }

  private addChoices(): ModelMenuChoice[] {
    const kept = this.kept();
    const choices: ModelMenuChoice[] = [];
    if (kept.watch === null) choices.push({ key: 'schedule', label: t('On a schedule') });
    if (this.state().email !== null && !this.draft.emailSenders) {
      choices.push({ key: 'email', label: t('Email') });
    }
    if (!kept.messageProvider) {
      for (const provider of this.state().chatApps) {
        choices.push({ key: `chat:${provider}`, label: routineWebTriggerLabel('messageProvider', provider) });
      }
    }
    if (!kept.webhookEnabled) choices.push({ key: 'webhook', label: t('Webhook') });
    return choices;
  }

  private removeTriggerChoices(label: string): ModelMenuChoice[] {
    const choice: ModelMenuChoice = {
      key: 'remove', label: t('Remove {name}', routineTextValue('name', label)), destructive: true,
    };
    return [choice];
  }

  private emailSenderChoices(): ModelMenuChoice[] {
    const owner: ModelMenuChoice = { key: 'owner', label: t('Only me') };
    const domain: ModelMenuChoice = {
      key: 'domain', label: t('Anyone at @{domain}', routineTextValue('domain', this.state().ownerDomain)),
    };
    return [owner, domain];
  }

  private removeWebTrigger(key: string): void {
    const apply = (): void => {
      this.draft = removeRoutineTrigger(this.draft, key);
      this.saveError = '';
      this.revision += 1;
    };
    const source = this.source();
    if (key !== 'messageProvider' || source === null || routineFilter(source, 'chat') === undefined) {
      apply();
      return;
    }
    const label = routineWebTriggerLabel(key, source.messageProvider ?? '');
    this.getUIContext().showAlertDialog({
      title: t('Remove {name}?', routineTextValue('name', label)), message: t('This also removes its message filter.'),
      autoCancel: true,
      buttons: [
        { value: t('Cancel'), fontColor: appearance.tokens().mutedForeground, action: (): void => {} },
        { value: t('Remove'), fontColor: appearance.tokens().destructive, action: apply },
      ],
    });
  }

  private toggleEnd(on: boolean): void {
    this.draft = routineDraftWith(this.draft,
      { endsOn: on ? routineDefaultEndDay(this.draft, new Date(), this.zone) : '' });
    this.revision += 1;
  }

  private pickEndDate(): void {
    const selected = this.draft.endsOn ? new Date(`${this.draft.endsOn}T12:00:00`) : new Date();
    this.getUIContext().showDatePickerDialog({
      start: new Date(),
      end: new Date(2100, 11, 31),
      selected: selected,
      onDateAccept: (value: Date): void => {
        const month = String(value.getMonth() + 1).padStart(2, '0');
        const day = String(value.getDate()).padStart(2, '0');
        this.draft = routineDraftWith(this.draft, { endsOn: `${value.getFullYear()}-${month}-${day}` });
        this.revision += 1;
      },
    });
  }

  private claimAddressLabel(): string {
    const domain = this.state().email?.domain ?? '';
    const address = `${this.emailName.trim().toLowerCase()}@${domain}`;
    return t('Claim {address}', routineTextValue('address', address));
  }

  private claimProblem(problem: string): string {
    if (problem === 'length') return t('Use 2 to 64 characters');
    if (problem === 'taken') return t("That address isn't available");
    return t('Use letters, numbers, dots, dashes or underscores');
  }

  private async claimEmail(): Promise<void> {
    if (this.claiming || !this.state().email?.domain) return;
    const parsed = parseBotEmailName(this.emailName);
    if (parsed.problem) {
      this.claimError = this.claimProblem(parsed.problem);
      return;
    }
    this.claiming = true;
    this.claimError = '';
    try {
      await this.controller.claimEmailAddress(parsed.name);
      this.claimError = '';
    } catch (error) {
      this.claimError = errorText(error, t("That address isn't available"));
    } finally {
      this.claiming = false;
      this.revision += 1;
    }
  }

  private showComputer(): boolean {
    const base = this.editBase();
    return base?.useComputer !== undefined && !base.inChat && this.kept().watch === null
      && !routineDraftEventTriggered(this.draft, this.source());
  }

  @Builder
  readView(routine: RoutineView) {
    Column({ space: 14 }) {
      ModelToggleRow({
        label: t('Active'), value: routine.active,
        onChange: (active: boolean): void => { void this.controller.setActive(routine, active); },
      })
      if (routine.runsAs && !routine.runsAs.isViewer) {
        ModelSettingsRow({ title: t('Owner'), value: routine.runsAs.name, interactive: false })
      }
      Column({ space: 7 }) {
        ModelSectionLabel({ label: t('Instruction') })
        Text(routine.prompt)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .width('100%')
          .padding(16)
          .backgroundColor(appearance.tokens().card)
          .borderRadius(12)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      ModelSectionLabel({ label: t('When to run') })
      ForEach(this.triggers(), (trigger: string): void => {
        ModelSettingsRow({ title: trigger, interactive: false })
      }, (trigger: string): string => trigger)
      if (this.nextRun()) {
        ModelSettingsRow({ title: t('Next run'), value: this.nextRun(), interactive: false })
      }
      if (this.endLabel()) {
        ModelSettingsRow({ title: t('Ends'), value: this.endLabel(), interactive: false })
      }
      ModelSettingsRow({
        title: t('Run history'), chevron: true,
        onTap: (): void => { this.openRuns(); },
      })
      if (this.origin !== 'profile') {
        ModelSettingsRow({
          title: t('Open conversation'), chevron: true,
          onTap: (): void => { this.openConversation(); },
        })
      }
      if (routine.editable !== false) {
        ModelSettingsRow({ title: t('Edit routine'), tinted: true, onTap: (): void => { this.startEdit(); } })
      } else if (!routineScheduleLocked(routine)) {
        ModelSettingsRow({ title: t('Make a copy'), tinted: true, onTap: (): void => { this.makeCopy(); } })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  editorView() {
    Column({ space: 14 }) {
      Field({
        label: t('Name'), placeholder: t('Name'), value: this.draft.name, maxLength: 80,
        onChange: (name: string): void => {
          this.draft = routineDraftWith(this.draft, { name: name });;
          this.saveError = '';
          this.revision += 1;
        },
      })
      Column({ space: 6 }) {
        ModelSectionLabel({ label: t('Instruction') })
        TextArea({ text: this.draft.prompt, placeholder: t('Instruction') })
          .width('100%')
          .height(120)
          .padding(14)
          .fontSize(typeScale.body.fontSize)
          .fontColor(appearance.tokens().foreground)
          .placeholderColor(appearance.tokens().faintForeground)
          .backgroundColor(appearance.tokens().card)
          .borderRadius(12)
          .accessibilityText(t('Instruction'))
          .onChange((prompt: string): void => {
            this.draft = routineDraftWith(this.draft, { prompt: prompt });;
            this.saveError = '';
            this.revision += 1;
          })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      if (!routineScheduleLocked(this.editBase()) || routineWebTriggerKeys(this.kept()).length > 0) {
        ModelSectionLabel({ label: t('When to run') })
        if (!routineScheduleLocked(this.editBase())) {
          ForEach(this.draft.schedules, (schedule: CronPreset, index: number): void => {
            RoutineScheduleEditor({
              value: schedule,
              onChange: (next: CronPreset): void => {
                this.draft = routineDraftWith(this.draft, {
                  schedules: this.draft.schedules.map((item: CronPreset, at: number): CronPreset => at === index ? next : item),
                });
                this.saveError = '';
                this.revision += 1;
              },
              onRemove: (): void => {
                this.draft = routineDraftWith(this.draft, {
                  schedules: this.draft.schedules.filter((_item: CronPreset, at: number): boolean => at !== index),
                });
                this.revision += 1;
              },
            })
          }, (schedule: CronPreset, index: number): string => `${index}:${schedule.freq}:${schedule.cron}`)
        }
        ForEach(routineWebTriggerKeys(this.kept()), (key: string): void => {
          ModelMenuRow({
            label: routineWebTriggerLabel(key, this.kept().messageProvider ?? ''), value: '', selected: '',
            choices: this.removeTriggerChoices(routineWebTriggerLabel(key, this.kept().messageProvider ?? '')),
            onSelect: (_key: string): void => { this.removeWebTrigger(key); },
          })
        }, (key: string): string => key)
        if (this.repeats()) {
          ModelToggleRow({
            label: t('End date'), value: Boolean(this.draft.endsOn),
            onChange: (on: boolean): void => { this.toggleEnd(on); },
          })
          if (this.draft.endsOn) {
            ModelSettingsRow({
              title: t('Ends'), value: this.draft.endsOn, chevron: true,
              onTap: (): void => { this.pickEndDate(); },
            })
          }
        }
        if (!routineScheduleLocked(this.editBase()) && this.addChoices().length > 0) {
          ModelMenuRow({
            label: t('Add trigger'), value: '', selected: '', choices: this.addChoices(),
            onSelect: (key: string): void => {
              this.draft = addRoutineTrigger(this.draft, key);
              this.saveError = '';
              this.revision += 1;
            },
          })
        }
      }
      if (this.draft.emailSenders) {
        ModelSectionLabel({ label: t('When an email arrives') })
        if (this.state().email?.address) {
          ModelSettingsRow({ title: this.state().email!.address!, interactive: false })
        } else if (this.state().email?.domain) {
          Field({
            label: t('Email address'), placeholder: t('Email address'), value: this.emailName,
            email: true, disabled: this.claiming,
            onChange: (name: string): void => {
              this.emailName = name;
              this.claimError = '';
              this.revision += 1;
            },
            onSubmit: (): void => { void this.claimEmail(); },
          })
          ModelSettingsRow({
            title: this.claimAddressLabel(), tinted: true,
            disabled: this.claiming || !this.emailName.trim(),
            onTap: (): void => { void this.claimEmail(); },
          })
          ErrorText({ message: this.claimError })
        }
        if (this.state().email?.domain && this.state().ownerDomain) {
          ModelMenuRow({
            label: t('Who can start it'),
            value: this.draft.emailSenders === 'domain'
              ? t('Anyone at @{domain}', routineTextValue('domain', this.state().ownerDomain)) : t('Only me'),
            selected: this.draft.emailSenders ?? 'owner',
            choices: this.emailSenderChoices(),
            onSelect: (key: string): void => {
              this.draft = routineDraftWith(this.draft, { emailSenders: key });;
              this.revision += 1;
            },
          })
        }
        ModelSettingsRow({
          title: t('Remove email trigger'), destructive: true,
          onTap: (): void => {
            this.draft = removeRoutineTrigger(this.draft, 'email');
            this.revision += 1;
          },
        })
      }
      if (this.state().messagingApp) {
        ModelToggleRow({
          label: t('Also send replies to {messagingApp}', routineTextValue('messagingApp', this.state().messagingApp)),
          value: this.draft.sendToMessagingApp ?? true,
          onChange: (sendToMessagingApp: boolean): void => {
            this.draft = routineDraftWith(this.draft, { sendToMessagingApp: sendToMessagingApp });;
            this.revision += 1;
          },
        })
      }
      if (!(this.draft.useComputer ?? this.editBase()?.useComputer)) {
        ModelToggleRow({
          label: t('Remember reported and skipped items'), value: Boolean(this.draft.rememberItems),
          onChange: (rememberItems: boolean): void => {
            this.draft = routineDraftWith(this.draft, { rememberItems: rememberItems });;
            this.revision += 1;
          },
        })
      }
      if (this.showComputer()) {
        ModelToggleRow({
          label: t('Use my computer'), value: this.draft.useComputer ?? this.editBase()!.useComputer!,
          onChange: (useComputer: boolean): void => {
            this.draft = routineDraftWith(this.draft, { useComputer: useComputer });;
            this.revision += 1;
          },
        })
      }
      if (this.routine() !== null) {
        ModelSettingsRow({ title: t('Delete routine'), destructive: true, onTap: (): void => { this.confirmDelete(); } })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  private headerTitle(): string {
    if (this.showEditor()) return this.routine() !== null ? t('Edit routine') : t('New routine');
    return this.routine()?.name ?? t('Routine');
  }

  private missingError(): string {
    if (!this.botId) return t('Routine link is incomplete');
    if (this.state().error && this.routine() === null) return this.state().error;
    if (this.state().readSinceShown && !this.creating() && this.routine() === null) {
      return t('This routine no longer exists');
    }
    return '';
  }

  build() {
    NavDestination() {
      Column({ space: 12 }) {
        ModelPageHeader({
          title: this.headerTitle(),
          actionLabel: this.showEditor() ? t('Save') : this.routine() !== null ? t('Run now') : '',
          actionBusy: this.saving || this.state().running,
          actionEnabled: this.showEditor() ? this.canSave() : !this.state().running,
          onBack: (): void => { if (this.showEditor()) this.cancel(); else this.stack.pop(); },
          onAction: (): void => { if (this.showEditor()) void this.save(); else this.runNow(); },
        })
        ErrorText({ message: this.saveError || this.state().actionError || this.state().auxiliaryError })
        if (this.showEditor()) {
          Scroll() {
            Column() {
              this.editorView()
            }
            .width('100%')
            .padding({ bottom: 32 })
          }
          .layoutWeight(1)
          .align(Alignment.Top)
          .scrollBar(BarState.Auto)
        } else if (this.routine() !== null) {
          Scroll() {
            Column() {
              this.readView(this.routine()!)
            }
            .width('100%')
            .padding({ bottom: 32 })
          }
          .layoutWeight(1)
          .align(Alignment.Top)
        } else if (this.missingError()) {
          Column({ space: 16 }) {
            ErrorText({ message: this.missingError() })
            if (this.state().error) {
              ActionButton({ label: t('Try again'), kind: 'secondary', onTap: (): void => { void this.controller.load(); } })
            }
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding(24)
        } else {
          Row() {
            LoadingProgress().width(30).height(30).color(appearance.tokens().foreground)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16, top: 12 })
      .backgroundColor(appearance.tokens().background)
    }
    .hideTitleBar(true)
    .backgroundColor(appearance.tokens().background)
    .onBackPressed((): boolean => {
      if (this.showEditor()) {
        this.cancel();
        return true;
      }
      return false;
    })
  }
}
