// One schedule editor: native menus for every preset, a text field only for Advanced cron.
import { Field, ErrorText } from '../../uikit/controls';
import { t } from '../../i18n/i18n';
import { ModelMenuRow } from '../models/ui/model-controls';
import type { ModelMenuChoice } from '../models/ui/model-controls';
import {
  clampIntervalAmount,
  cronFromPreset,
  cronIntervalAmounts,
  CRON_FREQS,
  localizedClock,
  presetWith,
  routineScheduleTimes,
  routineScheduleUsesTime,
  validCronExpression,
} from './routine-schedule';
import type { CronPreset } from './routine-schedule';
import { currentLocale } from '../../i18n/i18n';

@ComponentV2
export struct RoutineScheduleEditor {
  @Param value: CronPreset = { freq: 'Every day', n: 3, unit: 'minutes', time: '9:00 AM', cron: '' };
  @Event onChange: (value: CronPreset) => void = (_value: CronPreset): void => {};
  @Event onRemove: () => void = (): void => {};

  private frequencyLabel(freq: string): string {
    if (freq === 'Every hour') return t('Every hour');
    if (freq === 'Every day') return t('Every day');
    if (freq === 'Weekdays') return t('Weekdays');
    if (freq === 'Every week') return t('Every Monday');
    if (freq === 'Every month') return t('Monthly on the 1st');
    if (freq === 'Interval') return t('Interval');
    return t('Advanced');
  }

  private frequencyChoices(): ModelMenuChoice[] {
    const choices = CRON_FREQS.map((freq: string): ModelMenuChoice => {
      const choice: ModelMenuChoice = { key: freq, label: this.frequencyLabel(freq) };
      return choice;
    });
    choices.push({ key: 'remove', label: t('Remove schedule'), destructive: true });
    return choices;
  }

  private amountChoices(): ModelMenuChoice[] {
    return cronIntervalAmounts(this.value.unit, this.value.n).map((n: number): ModelMenuChoice => {
      const choice: ModelMenuChoice = { key: String(n), label: String(n) };
      return choice;
    });
  }

  private unitChoices(): ModelMenuChoice[] {
    return [
      { key: 'minutes', label: t('minutes') },
      { key: 'hours', label: t('hours') },
      { key: 'days', label: t('days') },
    ];
  }

  private unitLabel(): string {
    if (this.value.unit === 'hours') return t('hours');
    if (this.value.unit === 'days') return t('days');
    return t('minutes');
  }

  private timeChoices(): ModelMenuChoice[] {
    return routineScheduleTimes(this.value.time).map((time: string): ModelMenuChoice => {
      const choice: ModelMenuChoice = {
        key: time, label: localizedClock(time, currentLocale()),
      };
      return choice;
    });
  }

  private selectFrequency(key: string): void {
    if (key === 'remove') {
      this.onRemove();
      return;
    }
    const next = presetWith(this.value, key);
    if (key === 'Advanced') next.cron = cronFromPreset(this.value);
    this.onChange(next);
  }

  build() {
    Column({ space: 0 }) {
      ModelMenuRow({
        label: t('How often'), value: this.frequencyLabel(this.value.freq), selected: this.value.freq,
        choices: this.frequencyChoices(),
        onSelect: (key: string): void => { this.selectFrequency(key); },
      })
      if (this.value.freq === 'Interval') {
        ModelMenuRow({
          label: t('Every'), value: String(this.value.n), selected: String(this.value.n),
          choices: this.amountChoices(),
          onSelect: (key: string): void => { this.onChange(presetWith(this.value, undefined, Number(key))); },
        })
        ModelMenuRow({
          label: t('Unit'), value: this.unitLabel(), selected: this.value.unit, choices: this.unitChoices(),
          onSelect: (key: string): void => {
            this.onChange(presetWith(this.value, undefined, clampIntervalAmount(this.value.n, key), key));
          },
        })
      }
      if (routineScheduleUsesTime(this.value.freq)) {
        ModelMenuRow({
          label: t('Time of day'), value: localizedClock(this.value.time, currentLocale()),
          selected: this.value.time, choices: this.timeChoices(),
          onSelect: (key: string): void => { this.onChange(presetWith(this.value, undefined, undefined, undefined, key)); },
        })
      }
      if (this.value.freq === 'Advanced') {
        Field({
          label: t('Cron expression'), placeholder: '*/3 * * * *', value: this.value.cron,
          onChange: (cron: string): void => { this.onChange(presetWith(this.value, undefined, undefined, undefined, undefined, cron)); },
        })
        if (!validCronExpression(cronFromPreset(this.value))) {
          ErrorText({ message: t('Enter a valid five-field cron expression') })
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
