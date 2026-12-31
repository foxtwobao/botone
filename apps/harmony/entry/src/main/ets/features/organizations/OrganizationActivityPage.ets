// OrganizationActivityPage (B13, mobile (settings)/organization/activity.tsx): the organization's
// audit log, newest first, behind filters for who acted, what action, the outcome and a calendar
// range. Pages are asked for one at a time with the cursor the previous one ended on, and the same
// filter exports the whole log to the system share sheet. The log is read when the screen opens and
// when the app returns to the foreground — never on a timer.
import type { common } from '@kit.AbilityKit';
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { ActionButton, ErrorText, Field } from '../../uikit/controls';
import { currentLocale, t } from '../../i18n/i18n';
import { ModelMenuChoice, ModelMenuRow, ModelPageHeader, ModelSettingsRow } from '../models/ui/model-controls';
import { CreationLock } from '../../query/save-controller';
import { rpc } from '../../net/rpc';
import { RequestCancellation } from '../../net/request-cancellation';
import { currentScope } from '../../query/query-cache';
import { subscribeSpaceSelection } from '../../net/session';
import { RpcError, errorText } from '../../net/errors';
import { decodeAuditEvents } from '../../contract/decode-organizations';
import type { AuditEventView } from '../../contract/decode-organizations';
import { foreground } from '../../realtime/foreground';
import { OrganizationDetailRow } from './organization-rows';
import { auditEventsBody, auditFilter, auditFilterActive, localDateKey } from './organization-rules';
import type { AuditFilterDraft, AuditFilterView } from './organization-rules';
import { auditEventDetail, calendarDayLabel } from './organization-presenter';
import { shareAuditExport } from './audit-export';

const PAGE_SIZE = 50;
const ACTOR_MAX = 200;
const ACTION_MAX = 128;

@ComponentV2
export struct OrganizationActivityPage {
  @Param stack: NavPathStack = new NavPathStack();
  /** The controls as the person fills them in; they narrow the log only once applied. */
  @Local actorLabel: string = '';
  @Local action: string = '';
  /** '' is every outcome. */
  @Local outcome: string = '';
  @Local from: string = '';
  @Local through: string = '';
  /** The filter the list and the export were last asked with. */
  @Local filter: AuditFilterView = {};
  @Local filtersOpen: boolean = false;
  /** The cursor each page after the first was asked with; the last one is the current page's. */
  @Local cursors: string[] = [];
  @Local events: AuditEventView[] = [];
  @Local nextCursor: string = '';
  @Local loadError: string = '';
  @Local loaded: boolean = false;
  @Local exporting: CreationLock = new CreationLock();
  @Local exportError: string = '';
  private requestId: number = 0;
  private download: RequestCancellation | null = null;
  private offSpace: (() => void) | null = null;
  private offForeground: (() => void) | null = null;

  aboutToAppear(): void {
    this.offSpace = subscribeSpaceSelection((): void => {
      this.download?.cancel();
      this.events = [];
      this.clear();
    });
    this.offForeground = foreground.subscribe((active: boolean): void => {
      if (active) void this.load();
    });
    void this.load();
  }

  aboutToDisappear(): void {
    this.download?.cancel();
    this.requestId += 1;
    this.offSpace?.();
    this.offSpace = null;
    this.offForeground?.();
    this.offForeground = null;
  }

  private async load(): Promise<void> {
    const requestId = ++this.requestId;
    this.loadError = '';
    const scope = currentScope();
    const cursor = this.cursors.length > 0 ? this.cursors[this.cursors.length - 1] : '';
    try {
      const decoded = decodeAuditEvents(await rpc('audit/events', auditEventsBody(this.filter, cursor, PAGE_SIZE)));
      if (decoded === null) throw new RpcError('Unexpected response from the server');
      if (requestId !== this.requestId || scope !== currentScope()) return;
      this.events = decoded.events;
      this.nextCursor = decoded.nextCursor;
      this.loaded = true;
    } catch (err) {
      if (requestId !== this.requestId || scope !== currentScope()) return;
      this.loadError = errorText(err instanceof RpcError ? err as RpcError : null);
    }
  }

  /** A from day after the through day would match nothing, so Apply waits. */
  private rangeInverted(): boolean {
    return this.from.length > 0 && this.through.length > 0 && this.from > this.through;
  }

  private apply(): void {
    const draft: AuditFilterDraft = {};
    draft.actorLabel = this.actorLabel;
    draft.action = this.action;
    draft.outcome = this.outcome;
    draft.from = this.from;
    draft.through = this.through;
    this.filter = auditFilter(draft);
    this.cursors = [];
    this.loaded = false;
    this.exportError = '';
    this.filtersOpen = false;
    void this.load();
  }

  private clear(): void {
    this.actorLabel = '';
    this.action = '';
    this.outcome = '';
    this.from = '';
    this.through = '';
    this.apply();
  }

  private outcomeChoices(): ModelMenuChoice[] {
    const choices: ModelMenuChoice[] = [];
    choices.push({ key: 'all', label: t('All') });
    choices.push({ key: 'success', label: t('Success') });
    choices.push({ key: 'denied', label: t('Denied') });
    choices.push({ key: 'failure', label: t('Failure') });
    return choices;
  }

  private outcomeLabel(): string {
    for (const choice of this.outcomeChoices()) {
      if (choice.key === (this.outcome || 'all')) return choice.label;
    }
    return t('All');
  }

  /** The native calendar picks a day; an unset row starts from today. */
  private pickDay(which: string): void {
    const current = which === 'from' ? this.from : this.through;
    this.getUIContext().showDatePickerDialog({
      selected: current ? new Date(`${current}T12:00:00`) : new Date(),
      onDateAccept: (value: Date): void => {
        if (which === 'from') this.from = localDateKey(value);
        else this.through = localDateKey(value);
      },
    });
  }

  private dayValue(day: string): string {
    return day ? calendarDayLabel(day, currentLocale()) : t('Any date');
  }

  /** The server records an export as an event, so the list is read again either way. */
  private async exportNow(): Promise<void> {
    await this.exporting.run(async (): Promise<void> => {
      this.exportError = '';
      const download = new RequestCancellation();
      this.download = download;
      const scope = currentScope();
      try {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        await shareAuditExport(context, this.filter, download);
      } catch (err) {
        if (scope === currentScope() && this.offForeground !== null) this.exportError = t('Could not export the log.');
      } finally {
        this.download = null;
        if (this.offForeground !== null) void this.load();
      }
    });
  }

  private newer(): void {
    if (!this.loaded || !this.cursors.length) return;
    this.loaded = false;
    this.cursors = this.cursors.slice(0, -1);
    void this.load();
  }

  private older(): void {
    if (!this.loaded || !this.nextCursor) return;
    this.loaded = false;
    this.cursors = [...this.cursors, this.nextCursor];
    void this.load();
  }

  build() {
    NavDestination() {
      Column({ space: 18 }) {
        ModelPageHeader({
          title: t('Activity log'),
          onBack: (): void => { this.stack.pop(); },
        })
        Scroll() {
          Column({ space: 18 }) {
            Column() {
              ModelSettingsRow({
                title: auditFilterActive(this.filter) ? t('Edit filters') : t('Filters'),
                chevron: true,
                onTap: (): void => { this.filtersOpen = !this.filtersOpen; },
              })
              if (this.filtersOpen) {
                Field({
                  label: t('Actor'), placeholder: t('Actor'), value: this.actorLabel, maxLength: ACTOR_MAX,
                  onChange: (value: string): void => { this.actorLabel = value; },
                })
                Field({
                  label: t('Action'), placeholder: t('Action'), value: this.action, maxLength: ACTION_MAX,
                  onChange: (value: string): void => { this.action = value; },
                })
                ModelMenuRow({
                  label: t('Outcome'), value: this.outcomeLabel(), choices: this.outcomeChoices(),
                  selected: this.outcome || 'all',
                  onSelect: (key: string): void => { this.outcome = key === 'all' ? '' : key; },
                })
                ModelSettingsRow({
                  title: t('From'), value: this.dayValue(this.from), chevron: true,
                  onTap: (): void => { this.pickDay('from'); },
                })
                ModelSettingsRow({
                  title: t('Through'), value: this.dayValue(this.through), chevron: true,
                  onTap: (): void => { this.pickDay('through'); },
                })
                ModelSettingsRow({
                  title: t('Apply'), tinted: true, disabled: this.rangeInverted(),
                  onTap: (): void => { this.apply(); },
                })
                ModelSettingsRow({ title: t('Clear'), onTap: (): void => { this.clear(); } })
              }
            }
            .width('100%')
            .clip(true)
            .borderRadius(12)

            if (this.loadError) {
              ErrorText({ message: this.loadError })
              ActionButton({ label: t('Retry'), kind: 'secondary', onTap: (): void => { void this.load(); } })
            } else if (!this.loaded) {
              Row({ space: 10 }) {
                LoadingProgress().width(24).height(24).color(appearance.tokens().foreground)
                Text(t('Loading…'))
                  .fontSize(typeScale.secondary.fontSize)
                  .fontColor(appearance.tokens().mutedForeground)
              }
              .width('100%')
              .justifyContent(FlexAlign.Center)
              .padding(24)
            } else {
              Column() {
                ForEach(this.events, (event: AuditEventView): void => {
                  OrganizationDetailRow({
                    title: event.action,
                    detail: auditEventDetail(event, currentLocale()),
                    value: event.outcome,
                  })
                }, (event: AuditEventView): string => event.id)
                if (this.events.length === 0) {
                  ModelSettingsRow({ title: t('No matching events'), interactive: false })
                }
              }
              .width('100%')
              .clip(true)
              .borderRadius(12)

              Column() {
                if (this.cursors.length > 0) {
                  ModelSettingsRow({ title: t('Newer events'), onTap: (): void => { this.newer(); } })
                }
                if (this.nextCursor) {
                  ModelSettingsRow({ title: t('Older events'), onTap: (): void => { this.older(); } })
                }
                ModelSettingsRow({
                  title: t('Export'), disabled: this.exporting.pending,
                  onTap: (): void => { void this.exportNow(); },
                })
                if (this.exportError) {
                  ModelSettingsRow({ title: this.exportError, interactive: false })
                }
              }
              .width('100%')
              .clip(true)
              .borderRadius(12)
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
