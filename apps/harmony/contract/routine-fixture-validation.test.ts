import { RoutineSchema } from "@rakazo/contracts";
import { beforeEach, describe, expect, it } from "vitest";
import {
  CLAIMED_ADDRESS,
  CLAIMED_BOT_ID,
  CLAIMED_ROUTINE_ID,
  claimedEmailTriggerSaved,
} from "../scripts/routines/claim-predicate.mjs";
import {
  handleRoutinesControl,
  handleRoutinesRpc,
  installRoutineTemplate,
  resetRoutinesFixture,
} from "../scripts/routines/fixture.mjs";

const EMAIL_ROW = { kind: "email", senders: "owner" };

beforeEach(() => {
  resetRoutinesFixture();
  // What the market install creates for "Topic Watch".
  installRoutineTemplate(
    [{ name: "Weekly digest", prompt: "Send the digest.", crons: ["0 9 * * 1"] }],
    CLAIMED_BOT_ID,
  );
});

function invoke(url: string, input: Record<string, unknown>): Record<string, unknown> {
  const result: { status: number; body: string } = { status: 0, body: "" };
  const req = { url, headers: { authorization: "Bearer fake-token" } };
  const res = {
    writeHead(status: number): void {
      result.status = status;
    },
    end(body: string): void {
      result.body = body;
    },
  };
  expect(handleRoutinesRpc(req, res, JSON.stringify({ json: input }))).toBe(true);
  return { status: result.status, ...JSON.parse(result.body).json };
}

function control(url: string, input: Record<string, unknown> = {}): void {
  expect(
    handleRoutinesControl({ url }, { writeHead(): void {}, end(): void {} }, JSON.stringify(input)),
  ).toBe(true);
}

/** Everything the smoke step's `__routineState` read returns. */
function routineState(): Record<string, unknown> {
  let body = "";
  const res = {
    writeHead(): void {},
    end(value: string): void {
      body = value;
    },
  };
  expect(handleRoutinesControl({ url: "/__routineState" }, res, "")).toBe(true);
  return JSON.parse(body);
}

function savedRoutine(): Record<string, unknown> {
  const routines = routineState().routines as Record<string, unknown>[];
  return routines.find((row) => row.id === CLAIMED_ROUTINE_ID) ?? {};
}

/** The step's own sequence: reset the trigger, clear the address, claim, save. */
function claimStep(): Record<string, unknown> {
  invoke("/rpc/routines/update", { routineId: CLAIMED_ROUTINE_ID, subscriptions: [] });
  control("/__routineControl", { emailBotId: CLAIMED_BOT_ID, emailAddress: null });
  invoke("/rpc/bots/claimEmailAddress", { botId: CLAIMED_BOT_ID, name: "topic-watch" });
  // The body routineChanges() sends after "Add trigger > Email" on an existing routine.
  const saved = invoke("/rpc/routines/update", {
    routineId: CLAIMED_ROUTINE_ID,
    subscriptions: [EMAIL_ROW],
    expectedSubscriptions: [],
  });
  expect(saved.status).toBe(200);
  return routineState();
}

describe("Harmony routine fixture validation", () => {
  it("saves an added email trigger sent as a subscription row", () => {
    expect(savedRoutine()).toMatchObject({ subscriptions: [], emailSenders: null });
    claimStep();
    const saved = savedRoutine();
    expect(saved).toMatchObject({ subscriptions: [EMAIL_ROW], emailSenders: "owner" });
    expect(RoutineSchema.safeParse(saved).success).toBe(true);
  });

  it("ignores the pre-v0.50 top-level trigger fields", () => {
    expect(
      invoke("/rpc/routines/update", { routineId: CLAIMED_ROUTINE_ID, emailSenders: "owner" })
        .status,
    ).toBe(200);
    expect(savedRoutine()).toMatchObject({ subscriptions: [], emailSenders: null });
  });
});

describe("the routine email claim smoke predicate", () => {
  // The assertion smoke.mjs shipped until the v0.50 sync: the top-level field of the last write.
  function assertionBeforeV050(state: Record<string, unknown>): unknown {
    const writes = state.writes as { procedure: string; input: Record<string, unknown> }[];
    const update = writes.filter((row) => row.procedure === "/rpc/routines/update").at(-1);
    return (
      (state.emails as Record<string, { address: string | null }>)[CLAIMED_BOT_ID]?.address ===
        CLAIMED_ADDRESS && update?.input.emailSenders === "owner"
    );
  }

  it("passes on the state the step waits for, where the pre-v0.50 assertion could not", () => {
    const state = claimStep();
    expect(assertionBeforeV050(state)).toBeFalsy();
    expect(claimedEmailTriggerSaved(state)).toBe(true);
  });

  it("fails before the trigger is saved, and on a legacy-only state", () => {
    invoke("/rpc/routines/update", { routineId: CLAIMED_ROUTINE_ID, subscriptions: [] });
    control("/__routineControl", { emailBotId: CLAIMED_BOT_ID, emailAddress: null });
    invoke("/rpc/bots/claimEmailAddress", { botId: CLAIMED_BOT_ID, name: "topic-watch" });
    // Claimed, but nothing saved yet.
    expect(claimedEmailTriggerSaved(routineState())).toBeFalsy();
    // Saved, but the address is not claimed.
    expect(
      claimedEmailTriggerSaved({ ...claimStep(), emails: { [CLAIMED_BOT_ID]: { address: null } } }),
    ).toBeFalsy();
    // The top-level field alone is not a saved trigger any more.
    const routine = (state: Record<string, unknown>): Record<string, unknown> => {
      const routines = state.routines as Record<string, unknown>[];
      return routines.find((row) => row.id === CLAIMED_ROUTINE_ID) ?? {};
    };
    const state = claimStep();
    const legacy = { ...routine(state), subscriptions: [] };
    expect(
      claimedEmailTriggerSaved({
        ...state,
        routines: (state.routines as Record<string, unknown>[]).map((row) =>
          row.id === CLAIMED_ROUTINE_ID ? legacy : row,
        ),
      }),
    ).toBeFalsy();
  });
});

describe("Harmony routine fixture update precondition", () => {
  const FILTERED = { kind: "email", senders: "owner", where: { to: ["ada@example.com"] } };

  it("accepts a save against the subscriptions the editor opened with", () => {
    expect(
      invoke("/rpc/routines/update", {
        routineId: CLAIMED_ROUTINE_ID,
        subscriptions: [FILTERED],
      }).status,
    ).toBe(200);
    const saved = invoke("/rpc/routines/update", {
      routineId: CLAIMED_ROUTINE_ID,
      subscriptions: [{ kind: "git" }],
      expectedSubscriptions: [FILTERED],
    });
    expect(saved.status).toBe(200);
    expect(savedRoutine()).toMatchObject({ subscriptions: [{ kind: "git" }] });
  });

  it("compares subscriptions regardless of key order", () => {
    invoke("/rpc/routines/update", {
      routineId: CLAIMED_ROUTINE_ID,
      subscriptions: [FILTERED],
    });
    const saved = invoke("/rpc/routines/update", {
      routineId: CLAIMED_ROUTINE_ID,
      subscriptions: [],
      expectedSubscriptions: [
        { where: { to: ["ada@example.com"] }, senders: "owner", kind: "email" },
      ],
    });
    expect(saved.status).toBe(200);
    expect(savedRoutine()).toMatchObject({ subscriptions: [] });
  });

  it("rejects a save against subscriptions the routine no longer has", () => {
    invoke("/rpc/routines/update", {
      routineId: CLAIMED_ROUTINE_ID,
      subscriptions: [FILTERED],
    });
    const stale = invoke("/rpc/routines/update", {
      routineId: CLAIMED_ROUTINE_ID,
      subscriptions: [],
      expectedSubscriptions: [],
    });
    expect(stale.status).toBe(409);
    expect(stale).toMatchObject({ code: "CONFLICT" });
    // Rejected before any change: the trigger is still there.
    expect(savedRoutine()).toMatchObject({ subscriptions: [FILTERED] });
  });

  it("does not check a save that states no expectation", () => {
    invoke("/rpc/routines/update", {
      routineId: CLAIMED_ROUTINE_ID,
      subscriptions: [FILTERED],
    });
    // What smoke.mjs sends to reset the trigger: no expectedSubscriptions at all.
    expect(
      invoke("/rpc/routines/update", {
        routineId: CLAIMED_ROUTINE_ID,
        subscriptions: [],
      }).status,
    ).toBe(200);
    expect(savedRoutine()).toMatchObject({ subscriptions: [] });
  });
});
