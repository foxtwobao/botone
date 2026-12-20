import { expect, it } from "vitest";
import { executionModelChoices, executionProfileChoices } from "./execution-choices.js";

it("disambiguates only ready profiles and never silently switches to a new revision", () => {
  const profile = {
    id: "agent",
    label: "Agent",
    revision: 2,
    engineVersion: "2",
    status: "ready" as const,
  };
  const first = { id: "a", computerId: "computer", label: "A", online: true, profiles: [profile] };
  const second = { ...first, id: "b", label: "B" };
  const saved = { connectionId: second.id, profileId: profile.id, revision: 1, model: null };
  const stale = executionProfileChoices([first, second], saved);
  expect(stale.options.map((option) => option.label)).toEqual(["A / Agent", "B / Agent"]);
  expect(stale.profile).toBeUndefined();
  expect(stale.value).not.toBe("");
  const ready = executionProfileChoices(
    [{ ...first, profiles: [{ ...profile, status: "stopped" }] }, second],
    stale.options[1]!.configuration,
  );
  expect(ready.needsRetry).toBe(true);
  expect(ready.options.map((option) => option.label)).toEqual(["Agent"]);
  expect(ready.profile).toEqual(profile);
});

it("keeps the saved model visible while hiding unknown device model identifiers", () => {
  const models = [{ id: "m1", label: "First" }];
  expect(executionModelChoices({ models, defaultModel: "m1" }, "m2", "Default")).toEqual([
    { key: "", label: "Default (First)" },
    { key: "m1", label: "First" },
    { key: "m2", label: "m2" },
  ]);
  expect(executionModelChoices({ models }, "m2", "Default", "Unavailable").at(-1)).toEqual({
    key: "m2",
    label: "Unavailable",
  });
});
