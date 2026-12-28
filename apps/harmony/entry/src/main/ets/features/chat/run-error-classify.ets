// Faithful kind/status port of core normalizeRunError. Summary text is intentionally absent:
// translation and formatting never participate in core's classification branches.
import { asRecord } from '../../contract/decode';

export type HarmonyRunErrorKind = 'key' | 'credit' | 'spending' | 'rate' | 'auth' | 'access'
  | 'model' | 'context' | 'output';

export interface HarmonyRunError {
  kind?: HarmonyRunErrorKind;
  status?: number;
}

interface ProviderError {
  record: Record<string, Object>;
  payload: Record<string, Object>;
  message: string;
  status?: number;
}

const MODEL_IMAGE_INPUT_UNKNOWN = 'Image input is not configured for this model.';
const MODEL_IMAGE_INPUT_ERROR = 'This model cannot read images. Choose a model that supports images.';
const MODEL_IMAGE_LIMIT = /^This model's image limit is (\d+)\. Send fewer images or choose another model\.$/;
const MISSING_TOOL_FINAL_RESPONSE_ERROR =
  'The tools finished, but the model did not write a final answer. Rephrase the request and try again.';
const APPROVED_ACTION_NOT_RUN_ERROR = 'The model did not run the approved action. Try again.';
const MODEL_OUTPUT_LIMIT_ERROR = 'The model hit its output limit before writing a response.';
const MODEL_OUTPUT_CUT_ERROR = 'The model hit its output limit before finishing its reply.';
const MODEL_CONTEXT_TOO_SMALL_ERROR = 'This model\'s context window is too small. Choose another model.';
const MODEL_REQUIRED_CONTEXT_ERROR =
  'This request is too large for the model. Send less content or choose a model with a larger context window.';
const VERBATIM_TOOL_RESULT_TOO_LARGE_ERROR =
  'This server\'s tool result does not fit the model. Turn off Keep tool results whole for that server, or choose another model.';
const MODEL_REQUEST_LIMIT_ERROR = 'This connection\'s request limit is too small. Choose another model.';
const MISSING_MODEL_RUN_ERROR = 'Connect a model in Settings before running bots.';
const MODEL_SIGN_IN_EXPIRED_ERROR = 'The sign-in token expired or was revoked. Connect that model provider again.';
const HOSTED_MODEL_CREDITS_REQUIRED_ERROR =
  'Connect your own API key in Models or choose Rakazo credits in Billing.';
const MODEL_CREDITS_EXHAUSTED_ERROR =
  'Not enough model credits. Add credits in Billing or connect your own API key.';
const MODEL_UNPRICED_FOR_CREDITS_ERROR = 'This model has no reliable price. Connect your own API key to use it.';
const MODEL_CREDIT_CAP_REACHED_ERROR = 'Usage limit reached. Contact support to continue.';
const MODEL_ACCESS_REQUIRED_RUN_ERROR = 'Subscribe in Billing to keep running bots.';
const RUN_ORIGIN_UNAUTHORIZED_ERROR = 'The originating conversation no longer authorizes this task.';
const INTERNAL_RUN_ERROR = 'Internal server error';

const MODEL_OUTPUT_RUN_ERRORS: string[] = [MISSING_TOOL_FINAL_RESPONSE_ERROR, APPROVED_ACTION_NOT_RUN_ERROR];
const MODEL_CONNECTION_RUN_ERRORS: string[] = [MISSING_MODEL_RUN_ERROR, HOSTED_MODEL_CREDITS_REQUIRED_ERROR,
  MODEL_CREDITS_EXHAUSTED_ERROR, MODEL_UNPRICED_FOR_CREDITS_ERROR];
const APP_RUN_ERRORS: string[] = [...MODEL_OUTPUT_RUN_ERRORS, ...MODEL_CONNECTION_RUN_ERRORS,
  MODEL_ACCESS_REQUIRED_RUN_ERROR, MODEL_CREDIT_CAP_REACHED_ERROR,
  'Too many computer requests. Try again later.',
  'Computers are unavailable right now. Try again later.',
  'Your computer provider account needs an active plan or more credit.',
  'The computer stopped responding. Try again.',
  'The computer did not start or could not be set up. Try again.',
  'This computer\'s system is damaged. Recover the computer to rebuild it.',
  'This computer\'s files are too large for it to start. Recover the computer to start again from its last save.',
  'This computer stopped working. Recover the computer to rebuild it.',
  RUN_ORIGIN_UNAUTHORIZED_ERROR,
  'Stopped. This stayed queued without starting.',
  'Stopped. This was still waiting for you on the screen.',
  'Stopped. This was still waiting for an answer.',
];

const MODEL_OUTPUT_FAILURE =
  /^(?:Provider (?:finish_reason|stopped with): |Unhandled stop reason: |Provider returned an empty response\b|[Tt]ool call validation failed\b|Parsing failed\. The model generated output that could not be parsed\b|Upstream request failed: \[api_error\] Upstream response was not valid JSON\b|The model refused to complete the request\b|(?:Codex error: )?This content was flagged for possible cybersecurity risk\b|Cyber safeguards flagged this message\b|This request triggered cyber-related safeguards\b|(?:SAFETY|BLOCKLIST|PROHIBITED_CONTENT|SPII|RECITATION|IMAGE_(?:SAFETY|PROHIBITED_CONTENT|RECITATION))$|This request (?:triggered restrictions on [^\n.]{1,80} and )?was blocked (?:under|as it seems to violate) Anthropic's |(?:[\w.]+Error: )?unexpected tokens remaining in message header:|(?:Input|Output)(?: text| image)? data may contain inappropriate content\b)/;
const MALFORMED_TOOL_CALL_ARGUMENTS =
  /^(?:Model returned invalid JSON arguments for (?:function|tool)\b|Invalid JSON arguments for function call\b|invalid function arguments json string\b|Failed to parse (?:tool|function) call arguments\b|Failed to parse function arguments\b)/i;
const PROVIDER_ERROR_PREFIX = /^(?:[^\n():]{1,60} (?:API )?error \(\d{3}\):\s*|\d{3}(?:\s*:\s*|\s+))/i;
const MODEL_REQUEST_BLOCKED = /^(?:Codex error: )?Request blocked\.?$/i;
const MODEL_OUTPUT_LIMIT_REACHED = /\bcut ?off by max_(?:completion_|output_)?tokens\b/i;
const MALFORMED_KEY_HEADER =
  /^(?:TypeError: )?(?:Headers\.append: "[\s\S]*" is an invalid header value\.|Cannot convert argument to a ByteString because the character at index \d+ has a value of \d+ which is greater than 255\.)$/;
const MODEL_UNAVAILABLE =
  /^(?:unsupported|unknown|unrecognized)[ _-]model\b(?![ :]+(?:parameters?|fields?|options?|settings?)\b)|\bmodel\b(?:(?!\.\s)[\s\S]){0,80}?\b(?:not found|does not exist|unavailable|not available|not supported|isn['\u2019]t supported|(?:is|has been) deprecated|does(?: not|n['\u2019]t) support|requires the use of|requires [\w -]{1,30}\bregions?|is hosted outside\b|is not a chat model|only supports (?:the )?(?:\/|[\w ./-]{1,40}\b(?:endpoint|API)\b))|\bnot supported (?:with|by|for) (?:this|the) model\b|^feature 'tool calls' is not (?:currently )?supported\b|^Invalid inference request\. Check the model's supported parameters\b|\bDEGRADED function cannot be invoked\b/i;
const PROVIDER_CONTEXT_OVERFLOW =
  /context[_ -](?:length|size|window)|maximum context|exceeds the model context|prompt is too long|too many (?:tokens|images)|request too large/i;
const EXPLICIT_SIZE_REFUSAL =
  /^(?:context_(?:length|size|window)_(?:exceeded|overflow)|exceed_context_size_error|(?:input|prompt)_too_long|request_too_large|too_many_images)$/i;
const STATUSLESS_CONTEXT_REFUSAL = /^(?:the )?prompt is too long\b/i;
const PROVIDER_RATE_LIMIT =
  /rate[_ -]limit|too many requests|tokens? per (?:minute|second)|resource[_ ]?exhausted|request limit reached/i;
const PROVIDER_QUOTA_SIGNAL = /\b(?:quota|credits?|billing)\b|insufficient[_ ](?:quota|balance)/i;
const UNREACHABLE_MODEL_SERVER = /ECONNREFUSED|connection refused|ENOTFOUND|getaddrinfo|EHOSTUNREACH|ENETUNREACH|EAI_AGAIN/i;
const CONNECT_TIMEOUT = /\bUND_ERR_CONNECT_TIMEOUT\b/;
const PROVIDER_QUOTA_MIN_RESET_MS = 60 * 60_000;
const MAX_DATE_TIMESTAMP_MS = 8_640_000_000_000_000;

function result(kind?: HarmonyRunErrorKind, status?: number): HarmonyRunError {
  const value: HarmonyRunError = {};
  if (kind !== undefined) value.kind = kind;
  if (status !== undefined) value.status = status;
  return value;
}

function record(value: Object | null | undefined): Record<string, Object> {
  return asRecord(value) ?? {};
}

function parseJson(value: string): Object | null {
  try {
    return JSON.parse(value) as Object;
  } catch (err) {
    return null;
  }
}

function diagnosticSignal(value: Object | undefined): string {
  try {
    return JSON.stringify(value) ?? '';
  } catch (err) {
    if (err instanceof RangeError) return '';
    throw err as Error;
  }
}

function isOutputLimitParam(value: Object | undefined): boolean {
  return typeof value === 'string' && /^max_(?:completion_|output_)?tokens$/.test(value);
}

function isMalformedToolCallArguments(details: string): boolean {
  const text = details.trim().replace(PROVIDER_ERROR_PREFIX, '');
  if (MALFORMED_TOOL_CALL_ARGUMENTS.test(text)) return true;
  const parsed = record(parseJson(text));
  const message = record(parsed['error'])['message'] ?? parsed['message'];
  return typeof message === 'string' && MALFORMED_TOOL_CALL_ARGUMENTS.test(message);
}

function fallbackPrimary(details: string): string | undefined {
  const value = record(parseJson(details));
  const backups = value['backups'];
  if (value['modelFallbackVersion'] !== 1 || typeof value['primaryError'] !== 'string'
    || !Array.isArray(backups) || backups.length === 0) return undefined;
  for (const item of backups as Object[]) {
    const backup = record(item);
    if (typeof backup['provider'] !== 'string' || typeof backup['modelId'] !== 'string'
      || typeof backup['reason'] !== 'string'
      || (backup['status'] !== 'failed' && backup['status'] !== 'skipped')) return undefined;
  }
  return value['primaryError'] as string;
}

function readProviderError(trimmed: string): ProviderError {
  const prefix = trimmed.match(
    /^(?:[^\n():]{1,60} API error \((\d{3})\):\s*|(?:HTTP\s+)?(\d{3})(?:\s*:\s*|\s+|$))/i);
  const body = trimmed.slice(prefix?.[0].length ?? 0);
  const top = record(parseJson(body));
  const error = record(top['error']);
  let payload = Object.keys(error).length > 0 ? error : top;
  const rawMessage = payload['message'];
  let wrapped: Record<string, Object> = {};
  if (typeof rawMessage === 'string') wrapped = record(record(parseJson(rawMessage))['error']);
  if (Object.keys(wrapped).length > 0) payload = wrapped;
  const message = typeof payload['message'] === 'string' ? payload['message'] as string : body;
  const parsed: ProviderError = { record: top, payload: payload, message: message };
  const candidates: (Object | undefined)[] = [prefix?.[1], prefix?.[2], top['status'], top['code'],
    error['status'], payload['status'], payload['code'], payload['httpCode']];
  for (const candidate of candidates) {
    if (typeof candidate !== 'string' && typeof candidate !== 'number') continue;
    const value = Number(candidate);
    if (Number.isInteger(value) && value >= 100 && value <= 599) {
      parsed.status = value;
      break;
    }
  }
  if (parsed.status === undefined && /^AccessDeniedException\b/.test(trimmed)) parsed.status = 403;
  return parsed;
}

function providerRequestLimit(parsed: ProviderError): string | undefined {
  if (parsed.status === 413) return 'request';
  if (parsed.status !== undefined && parsed.status !== 400 && parsed.status !== 422) return undefined;
  const raw = record(parsed.payload['metadata'] ?? parsed.record['metadata'])['raw'];
  const upstream = record(raw);
  const diagnostics: Record<string, Object>[] = [parsed.payload, upstream, record(upstream['error'])];
  for (const item of diagnostics) {
    if (isOutputLimitParam(item['param'])) return 'output';
  }
  const codes: string[] = [];
  for (const item of diagnostics) {
    const code = item['code'];
    const type = item['type'];
    if (typeof code === 'string') codes.push(code);
    if (typeof type === 'string') codes.push(type);
  }
  for (const code of codes) {
    if (EXPLICIT_SIZE_REFUSAL.test(code)) return 'context';
  }
  const messages: string[] = [parsed.message];
  if (typeof raw === 'string') messages.push(raw);
  for (const item of diagnostics) {
    const message = item['message'];
    if (typeof message === 'string') messages.push(message);
  }
  for (const message of messages) {
    if (MALFORMED_TOOL_CALL_ARGUMENTS.test(message)) return undefined;
  }
  for (const value of [...codes, ...messages]) {
    if (PROVIDER_RATE_LIMIT.test(value) || PROVIDER_QUOTA_SIGNAL.test(value)) return undefined;
  }
  const pattern = parsed.status === undefined ? STATUSLESS_CONTEXT_REFUSAL : PROVIDER_CONTEXT_OVERFLOW;
  for (const message of messages) {
    if (pattern.test(message)) return 'context';
  }
  return undefined;
}

function providerQuotaResetAt(text: string, now: number): number | undefined {
  const epoch = text.match(
    /\b(?:x-ratelimit-reset|resets?_at)\\?"?\s*[:=]\s*\\?"?(\d{10,13})(?!\d)/i)?.[1];
  const delay = text.match(
    /\b(?:retry-after|resets_in_seconds|reset_after_seconds)\\?"?\s*[:=]\s*\\?"?(\d+)(?![\d.])/i)?.[1];
  const resetAt = epoch !== undefined ? Number(epoch) * (epoch.length > 10 ? 1 : 1000)
    : delay !== undefined ? now + Number(delay) * 1000 : undefined;
  if (resetAt === undefined || Math.abs(resetAt) > MAX_DATE_TIMESTAMP_MS || resetAt <= now
    || resetAt - now <= PROVIDER_QUOTA_MIN_RESET_MS) return undefined;
  return resetAt;
}

export function normalizeRunError(details: string, now: number = Date.now()): HarmonyRunError {
  const trimmed = details.trim();
  if (trimmed === MODEL_IMAGE_INPUT_ERROR || trimmed === MODEL_IMAGE_INPUT_UNKNOWN) return result('model');
  if (MODEL_IMAGE_LIMIT.test(trimmed)) return result('context');
  const primary = fallbackPrimary(trimmed);
  if (primary !== undefined) return normalizeRunError(primary, now);
  if (trimmed.startsWith('No computer hours left.')) return result();
  if (trimmed === MODEL_SIGN_IN_EXPIRED_ERROR) return result();
  if (APP_RUN_ERRORS.includes(trimmed)) {
    return MODEL_OUTPUT_RUN_ERRORS.includes(trimmed) ? result('output') : result();
  }
  if (trimmed === INTERNAL_RUN_ERROR) return result();
  if (trimmed === MODEL_OUTPUT_CUT_ERROR) return result('output');
  if (trimmed === MODEL_CONTEXT_TOO_SMALL_ERROR || trimmed === MODEL_REQUEST_LIMIT_ERROR
    || trimmed === VERBATIM_TOOL_RESULT_TOO_LARGE_ERROR) return result('context');
  if (trimmed === MODEL_REQUIRED_CONTEXT_ERROR
    || trimmed === 'Required context exceeds the model context budget') return result('context');
  if (MALFORMED_KEY_HEADER.test(trimmed)) return result('auth');

  const parsed = readProviderError(trimmed);
  const payload = parsed.payload;
  const message = parsed.message;
  const status = parsed.status;
  if (providerRequestLimit(parsed) !== undefined) return result('context', status);
  if (MODEL_REQUEST_BLOCKED.test(message)) return result('output', status);
  const malformedToolCall = isMalformedToolCallArguments(message)
    || (message !== trimmed && isMalformedToolCallArguments(trimmed));
  if (trimmed === MODEL_OUTPUT_LIMIT_ERROR || MODEL_OUTPUT_FAILURE.test(trimmed)
    || MODEL_OUTPUT_FAILURE.test(message) || malformedToolCall
    || payload['code'] === 'data_inspection_failed') return result('output', status);

  const metadata = record(payload['metadata'] ?? parsed.record['metadata']);
  const signalsParts: string[] = [message, diagnosticSignal(metadata), diagnosticSignal(payload['details'])];
  const signalKeys: string[] = ['type', 'code', 'status', 'param'];
  for (const key of signalKeys) {
    const value = payload[key];
    if (typeof value === 'string' || typeof value === 'number') signalsParts.push(String(value));
  }
  const signals = signalsParts.join(' ');
  const financialQuota =
    /insufficient[_ ](?:quota|balance)|(?<![a-z])current[_ ]quota|credits?|funds|spend|budget|billing|openrouter_key_limit/i.test(signals);
  const quotaResetAt = status === 429 ? providerQuotaResetAt(trimmed, now) : undefined;
  if (status === 409 && /\bendpoint is paused\b/i.test(message)) return result('model', status);
  if (quotaResetAt === undefined && (status === 429 || PROVIDER_RATE_LIMIT.test(signals))
    && (!financialQuota || /\b(?:rpm|tpm)\b/i.test(signals))) return result('rate', status);
  if (status === 402 || quotaResetAt !== undefined
    || /\b(?:daily|weekly|monthly|usage)[\s\S]{0,30}limit|(?<![a-z])current[_ ]quota|\b(?:quota|insufficient[_ ](?:quota|credits?|funds|balance)|credit[_ ]balance|(?:no|out of|more|any) credits?)\b|(?:key|credit|spend|spending|budget|billing)[\s\S]{0,40}(?:limit|exceed|exhaust|insufficient)|(?:limit|insufficient)[\s\S]{0,30}(?:credit|spend|budget)|\blimit exceeded\b[\s\S]{0,120}\bupgrade to a paid account\b/i.test(signals)) {
    const rawLimitSource = metadata['limit_source'];
    const limitSource = typeof rawLimitSource === 'string' ? rawLimitSource : '';
    const keyLimit = limitSource.length > 0 ? /key_limit/.test(limitSource)
      : /key[_ ]limit|\bkey\b[^.]{0,30}\blimit\b/i.test(signals);
    if (keyLimit) return result('key', status);
    return /credit|insufficient_quota|free[_ -]tier/i.test(signals)
      ? result('credit', status) : result('spending', status);
  }
  if (isOutputLimitParam(payload['param'])) return result('context', status);
  if (PROVIDER_CONTEXT_OVERFLOW.test(signals)) return result('context', status);
  if (status === 429) return result('rate', status);
  if (status === 401 || (!(status !== undefined && status >= 500)
    && /\bpersonal access tokens are not supported\b/i.test(signals))
    || ((status === 403
      || /(?:invalid|incorrect)[_ -](?:api[_ -])?key|api[_ -]?key[_ -](?:invalid|expired)|authentication_error|\bauthentication token (?:has|is) expired\b|\binvalidated oauth token\b|\bapi key is not scoped to a workspace\b/i.test(signals))
      && /auth|unauthorized|invalid|key/i.test(signals))) return result('auth', status);
  if (status === 403 || payload['code'] === 'model_terms_required'
    || (status === 400 && /^Model \S+ (?:is not|isn['’]t) included in /i.test(message))
    || (!(status !== undefined && status >= 500)
      && /\b(?:trains?|training) on (?:request|prompt|user|your) data\b/i.test(message))) return result('access', status);
  if (status === 404 || status === 410 || payload['param'] === 'model'
    || /model[_ -]not[_ -](?:found|supported)/i.test(signals)
    || (!(status !== undefined && status >= 500) && MODEL_UNAVAILABLE.test(message))) return result('model', status);
  if (status === 502 || status === 503 || status === 529
    || (status === undefined && /instance is draining[;,.:]? retry against the next instance/i.test(signals))
    || /overload|over capacity|temporarily unavailable|service unavailable/i.test(signals)) return result(undefined, status);
  if (/^connection error\.?$/i.test(message.trim()) || UNREACHABLE_MODEL_SERVER.test(signals)
    || (status === undefined && CONNECT_TIMEOUT.test(signals))) return result(undefined, status);
  if (status === 408 || status === 504
    || /timed?[_ -]?out|timeout|ETIMEDOUT|stream ended|\bterminated\b|socket hang up|ECONNRESET|connection reset|fetch failed|network error/i.test(signals)) {
    return result(undefined, status);
  }
  if (status === 400 && payload['type'] === 'invalid_request_error'
    && /^Invalid effort level\b/i.test(message)) return result(undefined, status);
  if (status === 400 && message === 'Provider returned error'
    && typeof metadata['provider_name'] === 'string'
    && (metadata['provider_name'] as string).trim().length > 0) return result(undefined, status);
  if (MODEL_OUTPUT_LIMIT_REACHED.test(message)) return result('output', status);
  return result(undefined, status);
}
