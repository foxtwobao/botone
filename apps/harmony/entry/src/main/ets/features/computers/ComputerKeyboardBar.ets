// Native remote keyboard bar. Text edits and special keys become the exact JS bridge commands
// used by Expo; Backspace's change/key-event pair is counted once.
import { appearance } from '../../uikit/theme';
import { typeScale } from '../../uikit/tokens.generated';
import { t } from '../../i18n/i18n';
import type { ComputerKeyName, ComputerKeyboardCommand } from './computer-rules';
import {
  commandsForKeyboardChange, computerKeyboardChanges, DELETE_KEY_PRESS_MS,
} from './computer-rules';

interface ComputerKeyButton {
  name: ComputerKeyName;
  label: string;
  accessibility: string;
}

@ComponentV2
export struct ComputerKeyboardBar {
  @Param active: boolean = true;
  @Event onCommand: (command: ComputerKeyboardCommand) => void = (_command: ComputerKeyboardCommand): void => {};
  @Local open: boolean = false;
  @Local controlLatched: boolean = false;
  private handled = '';
  private deletedAt = -1;
  private backspacePressed = false;
  private keepOpen = false;
  private control = false;

  aboutToDisappear(): void {
    this.keepOpen = false;
    this.control = false;
  }

  @Monitor('active')
  onActiveChange(): void {
    if (this.active) return;
    this.keepOpen = false;
    this.open = false;
    this.latch(false);
    this.getUIContext().getFocusController().clearFocus();
  }

  private latch(next: boolean): void {
    this.control = next;
    this.controlLatched = next;
  }

  private send(backspaces: number, text: string): void {
    if (!this.active) return;
    const commands = commandsForKeyboardChange({ backspaces: backspaces, text: text }, this.control);
    for (const command of commands) this.onCommand(command);
    if (this.control && commands.length > 0) this.latch(false);
  }

  private change(next: string): void {
    const changes = computerKeyboardChanges(this.handled, next);
    this.handled = next;
    if (changes.backspaces > 0) this.deletedAt = this.backspacePressed ? -1 : Date.now();
    this.backspacePressed = false;
    this.send(changes.backspaces, changes.text);
  }

  private keyPress(event: KeyEvent): void {
    if (!this.active || event.type !== KeyType.Down || event.keyCode !== 2055) return;
    const deleted = this.deletedAt;
    this.deletedAt = -1;
    if (deleted >= 0 && Date.now() - deleted < DELETE_KEY_PRESS_MS) return;
    if (this.handled) {
      this.backspacePressed = true;
      return;
    }
    this.send(1, '');
  }

  private toggle(): void {
    if (!this.active) return;
    if (this.open) {
      this.keepOpen = false;
      this.getUIContext().getFocusController().clearFocus();
      this.open = false;
      return;
    }
    this.keepOpen = true;
    focusControl.requestFocus('computer-keyboard-input');
  }

  private press(name: ComputerKeyName): void {
    if (!this.active) return;
    const command: ComputerKeyboardCommand = this.control
      ? { type: 'key', name: name, control: true } : { type: 'key', name: name };
    this.onCommand(command);
    if (this.control) this.latch(false);
  }

  @Builder
  keyButton(key: ComputerKeyButton) {
    Button(key.label, { type: ButtonType.Capsule })
      .layoutWeight(1)
      .constraintSize({ minWidth: 0, minHeight: 44 })
      .padding(0)
      .fontSize(typeScale.footnote.fontSize)
      .fontColor(appearance.tokens().foreground)
      .backgroundColor(appearance.tokens().muted)
      .accessibilityText(key.accessibility)
      .enabled(this.active)
      .onClick((): void => { this.press(key.name); })
  }

  build() {
    Row({ space: 4 }) {
      TextInput({ text: this.handled })
        .id('computer-keyboard-input')
        .accessibilityText(t('Computer keyboard'))
        .position({ x: 0, y: 0 })
        .width(1)
        .height(1)
        .opacity(0.02)
        .enableKeyboardOnFocus(true)
        .onChange((value: string): void => { this.change(value); })
        .onKeyEvent((event: KeyEvent): void => { this.keyPress(event); })
        .onFocus((): void => { this.open = true; })
        .onBlur((): void => {
          if (this.keepOpen && this.active) {
            focusControl.requestFocus('computer-keyboard-input');
          } else {
            this.open = false;
          }
        })
        .onSubmit((): void => { this.press('Return'); })
      Button('⌨', { type: ButtonType.Capsule })
        .width(40)
        .height(44)
        .fontColor(appearance.tokens().foreground)
        .backgroundColor(this.open ? appearance.tokens().accent : appearance.tokens().muted)
        .accessibilityText(this.open ? t('Hide keyboard') : t('Show keyboard'))
        .enabled(this.active)
        .onClick((): void => { this.toggle(); })
      this.keyButton({ name: 'Escape', label: 'Esc', accessibility: t('Escape') })
      this.keyButton({ name: 'Tab', label: 'Tab', accessibility: t('Tab') })
      Button('Ctrl', { type: ButtonType.Capsule })
        .layoutWeight(1)
        .constraintSize({ minWidth: 0, minHeight: 44 })
        .padding(0)
        .fontSize(typeScale.footnote.fontSize)
        .fontColor(appearance.tokens().foreground)
        .backgroundColor(this.controlLatched ? appearance.tokens().accent : appearance.tokens().muted)
        .accessibilityText(t('Control'))
        .enabled(this.active)
        .onClick((): void => { this.latch(!this.control); })
      this.keyButton({ name: 'ArrowLeft', label: '←', accessibility: t('Left') })
      this.keyButton({ name: 'ArrowDown', label: '↓', accessibility: t('Down') })
      this.keyButton({ name: 'ArrowUp', label: '↑', accessibility: t('Up') })
      this.keyButton({ name: 'ArrowRight', label: '→', accessibility: t('Right') })
    }
    .width('100%')
    .padding({ left: 8, right: 8, top: 8, bottom: 8 })
    .borderWidth({ top: 1 })
    .borderColor(appearance.tokens().border)
    .backgroundColor(appearance.tokens().background)
  }
}
