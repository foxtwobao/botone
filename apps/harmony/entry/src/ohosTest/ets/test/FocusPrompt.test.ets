import { afterEach, beforeEach, describe, expect, it } from '@ohos/hypium';
import {
  allowFocusPrompt,
  cancelFocusPrompt,
  FOCUS_PROMPT_DELAY_MS,
  focusPromptThreadActive,
  scheduleFocusPrompt,
  setFocusPromptTimers,
} from '../../../main/ets/thread/focus-prompt';
import type { FocusPromptTimers } from '../../../main/ets/thread/focus-prompt';

class FakeTimers {
  delays: number[] = [];
  private next: number = 0;
  private callbacks: Map<number, () => void> = new Map<number, () => void>();
  readonly timers: FocusPromptTimers = {
    set: (callback: () => void, delayMs: number): number => {
      const id = ++this.next;
      this.delays.push(delayMs);
      this.callbacks.set(id, callback);
      return id;
    },
    clear: (id: number): void => { this.callbacks.delete(id); },
  };

  size(): number {
    return this.callbacks.size;
  }

  fireAll(): void {
    const callbacks: (() => void)[] = [];
    for (const callback of this.callbacks.values()) callbacks.push(callback);
    this.callbacks.clear();
    for (const callback of callbacks) callback();
  }
}

export default function focusPromptTest(): void {
  describe('OnboardingFocusPrompt', () => {
    let fake: FakeTimers = new FakeTimers();
    let sent: string[] = [];
    const send = async (_procedure: string, input: Record<string, Object>): Promise<Object> => {
      sent.push(input['botId'] as string);
      const result: Record<string, Object> = {};
      return result;
    };

    beforeEach((): void => {
      fake = new FakeTimers();
      sent = [];
      setFocusPromptTimers(fake.timers);
    });

    afterEach((): void => {
      setFocusPromptTimers(null);
    });

    it('first_bot_is_immediate', 0, () => {
      allowFocusPrompt('bot-new');
      scheduleFocusPrompt('bot-new', true, send);
      expect(fake.size()).assertEqual(0);
      expect(sent.length).assertEqual(1);
      expect(sent[0]).assertEqual('bot-new');
    });

    it('later_bot_uses_the_injected_delay', 0, () => {
      allowFocusPrompt('bot-new');
      scheduleFocusPrompt('bot-new', false, send);
      expect(sent.length).assertEqual(0);
      expect(fake.delays.length).assertEqual(1);
      expect(fake.delays[0]).assertEqual(FOCUS_PROMPT_DELAY_MS);
      fake.fireAll();
      expect(sent.length).assertEqual(1);
      expect(sent[0]).assertEqual('bot-new');
    });

    it('switch_leave_and_late_start_cancel_the_prompt', 0, () => {
      allowFocusPrompt('bot-new');
      scheduleFocusPrompt('bot-new', false, send);
      focusPromptThreadActive('bot-other');
      expect(fake.size()).assertEqual(0);
      fake.fireAll();
      expect(sent.length).assertEqual(0);
      allowFocusPrompt('bot-new');
      cancelFocusPrompt('bot-new');
      scheduleFocusPrompt('bot-new', true, send);
      scheduleFocusPrompt('bot-new', false, send);
      expect(fake.size()).assertEqual(0);
      expect(sent.length).assertEqual(0);
    });
  });
}
