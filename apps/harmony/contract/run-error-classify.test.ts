import { normalizeRunError as coreNormalizeRunError } from "@rakazo/core";
import { describe, expect, it } from "vitest";
import { recovery, runError } from "./model-account-port-loader";

const NOW = Date.UTC(2026, 0, 15, 12);

// Inputs only: both classifiers see every sample, and core remains the sole expected-value source.
const samples: string[] = [
  "401: Invalid API key",
  "401: Anthropic API error: This request was blocked under Anthropic's Usage Policy.",
  '401: {"error":{"message":"This request was blocked under Anthropic\'s Usage Policy."}}',
  '401: {"error":{"message":"Invalid output parameter","param":"max_tokens"}}',
  '401: {"error":{"message":"Invalid output parameter","param":"max_completion_tokens"}}',
  '401: {"error":{"message":"Content rejected","code":"data_inspection_failed"}}',
  "401: Model returned invalid JSON arguments for function call",
  '401: {"error":{"message":"Failed to parse tool call arguments: unexpected token"}}',
  "401: The model hit its output limit before writing a response.",
  "401: Provider finish_reason: MAX_TOKENS",
  "401: Provider returned an empty response",
  "401: Request blocked.",
  "401: Codex error: Request blocked",
  "401: This content was flagged for possible cybersecurity risk",
  "401: Output text data may contain inappropriate content",
  "403: Invalid API key",
  "403: authentication_error: incorrect api-key",
  "403: OpenRouter weekly key limit exceeded",
  "403: model_terms_required",
  '400: {"error":{"code":"model_terms_required","message":"Accept the model terms"}}',
  "AccessDeniedException: Invalid API Key format",
  "Your authentication token has expired. Please try refreshing it.",
  "Provided authentication token is expired.",
  "Encountered invalidated oauth token for user, failing request",
  "400: Personal Access Tokens are not supported for this endpoint",
  "503: Personal Access Tokens are not supported for this endpoint",
  'Headers.append: "[Redacted]" is an invalid header value.',
  "The sign-in token expired or was revoked. Connect that model provider again.",
  "429: Too many requests",
  "429: Rate limit reached for rpm; billing is available",
  "429: insufficient_quota",
  "429: Monthly spending limit exceeded",
  '429: {"error":{"message":"Rate limited","resets_at":"1767900000"}}',
  '429: {"error":{"message":"Rate limited","retry-after":"7200"}}',
  '429: {"error":{"message":"Rate limited","retry-after":"30"}}',
  "402: Payment required",
  "402: Monthly spending limit exceeded",
  "402: OpenRouter key limit exceeded; metadata limit_source=key_limit",
  "402: insufficient quota, add credits",
  "404: Model not found",
  "410: The model has been deprecated",
  '400: {"error":{"message":"Cannot serve it","param":"model"}}',
  "400: model_not_found: fake-model",
  "500: model not found",
  "529: Provider overloaded",
  "503: Service unavailable",
  "502: Bad gateway",
  "instance is draining; retry against the next instance",
  "408: Request timed out",
  "504: Gateway timeout",
  "Connection error.",
  "ECONNREFUSED 127.0.0.1:1234",
  "UND_ERR_CONNECT_TIMEOUT",
  "400: Prompt is too long",
  "The prompt is too long for this model",
  "413: Request entity too large",
  '400: {"error":{"code":"context_length_exceeded","message":"Too large"}}',
  '422: {"error":{"type":"request_too_large","message":"Too large"}}',
  '400: {"error":{"param":"max_output_tokens","message":"Bad value"}}',
  '400: {"error":{"message":"Too large","metadata":{"raw":{"error":{"param":"max_completion_tokens"}}}}}',
  '{"error":{"message":"Wrapped","metadata":{"raw":"prompt is too long"}}}',
  '400: {"error":{"message":"This model\'s image limit is 8. Send fewer images or choose another model."}}',
  "This model's image limit is 8. Send fewer images or choose another model.",
  "This model cannot read images. Choose a model that supports images.",
  "Image input is not configured for this model.",
  "This model's context window is too small. Choose another model.",
  "This request is too large for the model. Send less content or choose a model with a larger context window.",
  "Required context exceeds the model context budget",
  "The model hit its output limit before finishing its reply.",
  "The tools finished, but the model did not write a final answer. Rephrase the request and try again.",
  "The model did not run the approved action. Try again.",
  "No computer hours left. Add hours in Billing.",
  "Internal server error",
  "Stopped. This stayed queued without starting.",
  "Stopped. This was still waiting for an answer.",
  '401: {"error":{"message":"HTTP 503 unavailable","details":{"reason":"service unavailable"}}}',
  '401: {"error":{"message":"Nested auth","details":{"code":"invalid_api_key"}}}',
  '{"status":401,"error":{"message":"Missing Authentication header"}}',
  '{"code":"401","message":"Invalid bearer token"}',
  'OpenAI API error (401): {"error":{"message":"Invalid API key"}}',
  'OpenAI API error (429): {"error":{"message":"Too many requests"}}',
  '401: {"message":"{"error":{"message":"Request blocked."}}"}',
  '401: {"message":"{"error":{"message":"Invalid API key","type":"authentication_error"}}"}',
  '400: {"error":{"type":"invalid_request_error","message":"Invalid effort level for model"}}',
  '400: {"error":{"message":"Provider returned error","metadata":{"provider_name":"Fake upstream"}}}',
  "400: The response was cut off by max_completion_tokens",
  "500: The response was cut off by max_output_tokens",
  JSON.stringify({
    modelFallbackVersion: 1,
    primaryError: "401: Invalid API key",
    backups: [{ provider: "fake", modelId: "other", status: "skipped", reason: "unused" }],
  }),
  JSON.stringify({
    modelFallbackVersion: 1,
    primaryError: '401: {"error":{"message":"Content rejected","code":"data_inspection_failed"}}',
    backups: [
      { provider: "fake", modelId: "other", status: "failed", reason: "402: Payment required" },
    ],
  }),
  JSON.stringify({
    modelFallbackVersion: 1,
    primaryError: "401: Invalid API key",
    backups: [],
  }),
  "plain text 401 without an HTTP prefix",
  "",
  "Something else entirely",
];

describe("Harmony run-error classification", () => {
  it(`matches real core normalizeRunError across ${samples.length} priority-crossing samples`, () => {
    for (const [index, details] of samples.entries()) {
      const expected = coreNormalizeRunError(details, undefined, "en-US", NOW);
      const actual = runError.normalizeRunError(details, NOW);
      expect(actual.kind, `kind sample ${index}: ${details}`).toBe(expected.kind);
      expect(actual.status, `status sample ${index}: ${details}`).toBe(expected.status);
      expect(
        recovery.runErrorPresentation(details, true).managed,
        `presentation sample ${index}: ${details}`,
      ).toBe(expected.kind === "auth");
    }
  });
});
