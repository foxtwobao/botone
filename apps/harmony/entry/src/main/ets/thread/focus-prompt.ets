// Creation's focus-choice card follows the new bot into its chat. A first bot prompts at once;
// later bots wait, and leaving or switching the thread cancels work that has not fired yet.
export const FOCUS_PROMPT_DELAY_MS: number = 10000;

export interface FocusPromptTimers {
  set: (callback: () => void, delayMs: number) => number;
  clear: (timer: number) => void;
}

export type FocusPromptSend = (procedure: string, input: Record<string, Object>) => Promise<Object>;

const systemTimers: FocusPromptTimers = {
  set: (callback: () => void, delayMs: number): number => setTimeout(callback, delayMs),
  clear: (timer: number): void => clearTimeout(timer),
};
let timers: FocusPromptTimers = systemTimers;
let pendingTimer: number = -1;
let pendingBotId: string = '';
let eligibleBotId: string = '';

export function setFocusPromptTimers(next: FocusPromptTimers | null): void {
  cancelFocusPrompt();
  timers = next ?? systemTimers;
}

export function allowFocusPrompt(botId: string): void {
  eligibleBotId = botId;
}

export function cancelFocusPrompt(botId?: string): void {
  if (!botId || eligibleBotId === botId) eligibleBotId = '';
  if (botId && pendingBotId && pendingBotId !== botId) return;
  if (pendingTimer >= 0) timers.clear(pendingTimer);
  pendingTimer = -1;
  pendingBotId = '';
}

export function focusPromptThreadActive(botId: string): void {
  if (eligibleBotId && eligibleBotId !== botId) cancelFocusPrompt(eligibleBotId);
  if (pendingBotId && pendingBotId !== botId) cancelFocusPrompt(pendingBotId);
}

export function scheduleFocusPrompt(botId: string, immediate: boolean, send: FocusPromptSend): void {
  if (eligibleBotId !== botId) return;
  if (pendingTimer >= 0) timers.clear(pendingTimer);
  pendingTimer = -1;
  pendingBotId = '';
  const body: Record<string, Object> = {};
  body['botId'] = botId;
  if (immediate) {
    // Guidance is best-effort; the bot and its onboarding greeting already exist.
    void send('onboarding/promptFocus', body).then((): void => undefined, (): void => undefined);
    return;
  }
  pendingBotId = botId;
  pendingTimer = timers.set((): void => {
    pendingTimer = -1;
    pendingBotId = '';
    if (eligibleBotId !== botId) return;
    void send('onboarding/promptFocus', body).then((): void => undefined, (): void => undefined);
  }, FOCUS_PROMPT_DELAY_MS);
}
