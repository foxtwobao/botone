// B13 shared test helpers: the fixture routes with the contract path each validates with, and the
// fake request/response objects the offline fixture tests call them with.
import { expect } from "vitest";

import {
  handleOrganizationsControl,
  handleOrganizationsHttp,
} from "../scripts/organizations/fixture.mjs";

interface ZodLike {
  safeParse(value: unknown): { success: boolean; data?: unknown };
  parse(value: unknown): unknown;
}

export const AUTH = { authorization: "Bearer fake-token" };
/** Signed in, with the first Space selected: the scope the organization reads use. */
export const AT_HOME = { ...AUTH, "x-rakazo-space-id": "space-fake" };

export interface Answer {
  status: number;
  body: string;
  handled: boolean;
}

/** The two methods of a node response the fixture uses. */
export function respond(result: Answer): {
  writeHead(status: number): void;
  end(body: string): void;
} {
  return {
    writeHead(status: number): void {
      result.status = status;
    },
    end(body: string): void {
      result.body = body;
    },
  };
}

export function json<T>(answer: Answer): T {
  return JSON.parse(answer.body) as T;
}

export function control(input: Record<string, unknown>): void {
  const result: Answer = { status: 0, body: "", handled: false };
  expect(
    handleOrganizationsControl(
      { url: "/__organizationControl" },
      respond(result),
      JSON.stringify(input),
    ),
  ).toBe(true);
}

export function http(url: string, headers: Record<string, string> = AT_HOME): Answer {
  const result: Answer = { status: 0, body: "", handled: false };
  result.handled = handleOrganizationsHttp({ method: "GET", url, headers }, respond(result));
  return result;
}

/** A contract schema, read off the real appContract by dotted path. */
export function contractSchema(
  appContract: unknown,
  path: string,
  kind: "input" | "output",
): ZodLike | undefined {
  const node = path
    .split(".")
    .reduce<Record<string, unknown>>(
      (current, key) => current[key] as Record<string, unknown>,
      appContract as Record<string, unknown>,
    );
  return (node["~orpc"] as Record<string, ZodLike> | undefined)?.[`${kind}Schema`];
}
