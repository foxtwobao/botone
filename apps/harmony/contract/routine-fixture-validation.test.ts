import { RoutineSchema } from "@rakazo/contracts";
import { beforeEach, describe, expect, it } from "vitest";
import {
  handleRoutinesControl,
  handleRoutinesRpc,
  installRoutineTemplate,
  resetRoutinesFixture,
} from "../scripts/routines/fixture.mjs";

const ROUTE_ID = "market-routine-market-topic-watch-1";
const EMAIL_ROW = { kind: "email", senders: "owner" };

beforeEach(() => {
  resetRoutinesFixture();
  // What the market install creates for "Topic Watch".
  installRoutineTemplate(
    [{ name: "Weekly digest", prompt: "Send the digest.", crons: ["0 9 * * 1"] }],
    "market-topic-watch",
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

function savedRoutine(): Record<string, unknown> {
  let body = "";
  handleRoutinesControl(
    { url: "/__routineState" },
    {
      writeHead(): void {},
      end(value: string): void {
        body = value;
      },
    },
    "",
  );
  const routines = JSON.parse(body).routines as Record<string, unknown>[];
  return routines.find((row) => row.id === ROUTE_ID) ?? {};
}

describe("Harmony routine fixture validation", () => {
  it("saves an added email trigger sent as a subscription row", () => {
    // The body routineChanges() sends after "Add trigger > Email" on an existing routine.
    const saved = invoke("/rpc/routines/update", {
      routineId: ROUTE_ID,
      subscriptions: [EMAIL_ROW],
      expectedSubscriptions: [],
    });
    expect(saved.status).toBe(200);
    expect(RoutineSchema.safeParse(saved).success).toBe(true);
    expect(savedRoutine()).toMatchObject({ subscriptions: [EMAIL_ROW], emailSenders: "owner" });
  });

  it("ignores the pre-v0.50 top-level trigger fields", () => {
    expect(
      invoke("/rpc/routines/update", { routineId: ROUTE_ID, emailSenders: "owner" }).status,
    ).toBe(200);
    expect(savedRoutine()).toMatchObject({ subscriptions: [], emailSenders: null });
  });
});
