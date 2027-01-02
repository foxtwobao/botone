import type { MessageBlock } from "@rakazo/contracts";
import { REDACTED_MARKER, reduceLiveMessageBlocks } from "@rakazo/core";
import { expect, it } from "vitest";
import { nativeOutput, outputFrames } from "./output.js";

const chunk = (text: string) => ({ type: "text" as const, text });

it("keeps replay, sequence gaps and tool calls outside fresh text batches", () => {
  const frames = [
    { sequence: 1, event: chunk("already sent") },
    { sequence: 2, event: chunk("a") },
    { sequence: 3, event: chunk("b") },
    { sequence: 5, event: chunk("c") },
    {
      sequence: 6,
      event: { type: "operation" as const, name: "read", id: "one", status: "running" as const },
    },
    { sequence: 7, event: chunk("d") },
  ];
  const batches = [...outputFrames(frames, 1)];
  expect(batches.map(({ firstSequence, sequence }) => [firstSequence, sequence])).toEqual([
    [1, 1],
    [2, 3],
    [5, 5],
    [6, 6],
    [7, 7],
  ]);
  expect(batches[1]?.event).toEqual(chunk("ab"));
});

it("restores overlapping matches and split UTF-16 across desktop syncs", () => {
  const secrets = ["first-half", "half-end"];
  const source = "🙂 first-half-end and a tail";
  for (let split = 1; split < source.length; split++) {
    const first = nativeOutput(secrets);
    const prefix = first.progress(chunk(source.slice(0, split)));
    const { text, state } = first.checkpoint();
    const resumed = nativeOutput(secrets, text, state);
    const updates = [
      prefix,
      resumed.progress(chunk(source.slice(split))),
      resumed.progress({ type: "completed" }),
    ];
    let blocks: MessageBlock[] = [];
    for (const payload of updates) {
      if (payload) blocks = reduceLiveMessageBlocks(blocks, { type: "progress", payload });
    }
    expect(resumed.reply()).toBe(`🙂 ${REDACTED_MARKER} and a tail`);
    expect(blocks).toEqual([{ kind: "progress", text: resumed.reply() }]);
  }
});

it("applies credentials registered by a tool to the held suffix", () => {
  const secrets = ["fixture-initial"];
  const output = nativeOutput(secrets);
  output.progress(chunk("Start newly-"));
  secrets.push("newly-registered");
  const live = output.progress(chunk("registered and more visible text"));
  expect(live).toMatchObject({ text: expect.stringContaining(REDACTED_MARKER) });
  expect(output.reply()).toBe(`Start ${REDACTED_MARKER} and more visible text`);
});

it("never emits the covered tail when the credential is removed between syncs", () => {
  const first = nativeOutput(["fixture-value"]);
  first.progress(chunk("Before fixture-value"));
  const { text, state } = first.checkpoint();
  const resumed = nativeOutput([], text, state);
  expect(resumed.progress(chunk(" after"))).toEqual({ delta: " after", streaming: true });
  expect(resumed.reply()).toBe(`Before ${REDACTED_MARKER} after`);
});

it("replaces legacy desktop progress when the first new frame completes a secret", () => {
  const output = nativeOutput(["fixture-value"], "Before fixture-");
  const live = output.progress(chunk("value and more visible text"));
  expect(live).toMatchObject({ text: expect.stringContaining(`Before ${REDACTED_MARKER}`) });
  expect(output.reply()).toBe(`Before ${REDACTED_MARKER} and more visible text`);
});
