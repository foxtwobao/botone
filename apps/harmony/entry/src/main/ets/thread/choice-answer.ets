// What a choice card's tap sends (mobile ChoiceCard): the onboarding RPC that records the answer.
// Pure, so the contract tests can replay it.

/** The answer id the server stores when the focus card is dismissed without a choice. */
export const DISMISSED_CHOICE_ANSWER_ID = '_dismissed';

export interface ChoiceRequest {
  proc: string;
  body: Record<string, Object>;
}

/** The request a tapped option sends, or null when there is no bot or option to answer for. */
export function choiceRequest(botId: string, optionId: string): ChoiceRequest | null {
  if (botId === '' || optionId === '') {
    return null;
  }
  const body: Record<string, Object> = {};
  body['botId'] = botId;
  if (optionId === DISMISSED_CHOICE_ANSWER_ID) {
    return { proc: 'onboarding/dismissFocus', body: body };
  }
  body['optionId'] = optionId;
  return { proc: 'onboarding/choose', body: body };
}
