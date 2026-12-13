import { createHmac } from "node:crypto";
import { MAX_SIGNED_IN_ACCOUNTS } from "@rakazo/contracts";
import { betterAuth } from "better-auth";
import { memoryAdapter } from "better-auth/adapters/memory";
import { parseSetCookieHeader } from "better-auth/cookies";
import { bearer } from "better-auth/plugins";
import { afterEach, describe, expect, it, vi } from "vitest";
import { signedBearer } from "./account-security.js";
import { accountSwitching } from "./account-switching.js";

const origin = "https://app.example.test";
const secret = "offline-auth-secret-at-least-32-characters";

async function browser(bearerPlugin?: boolean) {
  const auth = betterAuth({
    baseURL: origin,
    secret,
    database: memoryAdapter({ user: [], session: [], account: [], verification: [] }),
    emailAndPassword: { enabled: true },
    plugins: [...(bearerPlugin ? [signedBearer] : []), accountSwitching()],
  });
  const jar = new Map<string, string>();
  const sessionCookieName = (await auth.$context).authCookies.sessionToken.name;
  // The signed bearer the sign-in handed back; the next call carries it unless overridden.
  let bearerToken: string | undefined;
  async function call(path: string, body?: unknown, extraHeaders: Record<string, string> = {}) {
    const response = await auth.handler(
      new Request(`${origin}/api/auth${path}`, {
        method: body === undefined ? "GET" : "POST",
        headers: {
          origin,
          "content-type": "application/json",
          cookie: [...jar].map(([name, value]) => `${name}=${value}`).join("; "),
          ...(bearerToken !== undefined && extraHeaders.authorization === undefined
            ? { authorization: `Bearer ${bearerToken}` }
            : {}),
          ...extraHeaders,
        },
        body: body === undefined ? undefined : JSON.stringify(body),
      }),
    );
    for (const [name, cookie] of parseSetCookieHeader(response.headers.get("set-cookie") ?? "")) {
      if (cookie["max-age"] === 0) jar.delete(name);
      else jar.set(name, cookie.value);
    }
    const token = response.headers.get("set-auth-token");
    if (token) bearerToken = decodeURIComponent(token);
    return { status: response.status, body: await response.json().catch(() => null) };
  }
  const signUp = (email: string) =>
    call("/sign-up/email", { email, password: "a-long-test-password", name: email });
  const signedInEmail = async () =>
    ((await call("/get-session")).body as { user?: { email: string } } | null)?.user?.email;
  const otherAccounts = async () =>
    ((await call("/account-switching/accounts")).body as { id: string; email: string }[]).map(
      (account) => account.email,
    );
  /** Signs out through the cookie path: no bearer rides along, and kept cookies stay in the jar. */
  const cookieSignOut = async () => {
    const token = bearerToken;
    bearerToken = undefined;
    const result = await call("/sign-out", {});
    bearerToken = token;
    return result;
  };
  /** Sends this Authorization header on the next call, in place of the current bearer. */
  const callWithBearer = async (authorization: string) => {
    const token = bearerToken;
    bearerToken = undefined;
    const result = await call("/sign-out", {}, { authorization });
    bearerToken = token;
    return result;
  };
  const signedOut = (value: string, key = secret) =>
    `${value}.${createHmac("sha256", key).update(value).digest("base64")}`;
  /** The kept account's session token: the _account- cookie holds the signed session token. */
  const keptSessionToken = (userId: string) => {
    const value = jar.get(`${sessionCookieName}_account-${userId}`);
    return value?.slice(0, value.lastIndexOf("."));
  };
  const sessionExists = async (token: string | undefined) =>
    Boolean(token && (await (await auth.$context).internalAdapter.findSession(token)));
  const sessionsOf = async (userId: string) =>
    (await auth.$context).internalAdapter.listSessions(userId);
  return {
    call,
    signUp,
    signedInEmail,
    otherAccounts,
    jar,
    cookieSignOut,
    callWithBearer,
    signedOut,
    keptSessionToken,
    sessionExists,
    sessionsOf,
  };
}

describe("account switching", () => {
  afterEach(() => {
    vi.useRealTimers();
  });

  it("signs out of the account used longest ago when the browser is full", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    const { signUp, otherAccounts } = await browser();
    const emails = Array.from(
      { length: MAX_SIGNED_IN_ACCOUNTS + 1 },
      (_, index) => `user${index}@example.test`,
    );
    for (const [index, email] of emails.entries()) {
      vi.setSystemTime(Date.UTC(2026, 0, 1, 0, index));
      await signUp(email);
    }
    const kept = await otherAccounts();
    expect(kept).toHaveLength(MAX_SIGNED_IN_ACCOUNTS - 1);
    expect(kept).not.toContain(emails[0]);
    expect(kept[0]).toBe(emails.at(-2));
  });

  it("never signs out the account being left, even when it signed in longest ago", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    const { call, signUp, signedInEmail, otherAccounts } = await browser();
    const ids: string[] = [];
    for (let index = 0; index < MAX_SIGNED_IN_ACCOUNTS; index++) {
      vi.setSystemTime(Date.UTC(2026, 0, 1, 0, index));
      const created = (await signUp(`user${index}@example.test`)).body as { user: { id: string } };
      ids.push(created.user.id);
    }
    vi.setSystemTime(Date.UTC(2026, 0, 1, 1));
    await call("/account-switching/switch", { userId: ids[0] });
    vi.setSystemTime(Date.UTC(2026, 0, 1, 2));
    await call("/account-switching/remember", {});
    vi.setSystemTime(Date.UTC(2026, 0, 1, 3));
    await signUp("newest@example.test");

    expect(await signedInEmail()).toBe("newest@example.test");
    const kept = await otherAccounts();
    expect(kept).toContain("user0@example.test");
    expect(kept).not.toContain("user1@example.test");
  });

  it("keeps every account signed in and switches between them", async () => {
    const { call, signUp, signedInEmail, otherAccounts } = await browser();
    const first = (await signUp("first@example.test")).body as { user: { id: string } };
    await signUp("second@example.test");

    expect(await signedInEmail()).toBe("second@example.test");
    expect(await otherAccounts()).toEqual(["first@example.test"]);

    expect((await call("/account-switching/switch", { userId: first.user.id })).status).toBe(200);
    expect(await signedInEmail()).toBe("first@example.test");
    expect(await otherAccounts()).toEqual(["second@example.test"]);
  });

  it("never lists session tokens", async () => {
    const { call, signUp } = await browser();
    await signUp("first@example.test");
    await signUp("second@example.test");
    const [account] = (await call("/account-switching/accounts")).body as object[];
    expect(Object.keys(account ?? {}).sort()).toEqual(["email", "id", "image", "name"]);
  });

  it("refuses an account this browser is not signed in to", async () => {
    const { call, signUp, signedInEmail } = await browser();
    await signUp("first@example.test");
    const result = await call("/account-switching/switch", { userId: "someone-else" });
    expect(result.status).toBe(401);
    expect(await signedInEmail()).toBe("first@example.test");
  });

  it("signs out the accounts left behind when the session in use ended another way", async () => {
    const { call, signUp, otherAccounts, jar } = await browser();
    const first = (await signUp("first@example.test")).body as { user: { id: string } };
    await signUp("second@example.test");
    // The session in use expired or was revoked: the browser shows sign-in.
    for (const name of [...jar.keys()]) if (!name.includes("_account-")) jar.delete(name);

    expect((await call("/account-switching/switch", { userId: first.user.id })).status).toBe(401);
    await signUp("someone-else@example.test");
    expect(await otherAccounts()).toEqual([]);
  });

  it("keeps the other accounts when one changes its password", async () => {
    const { call, signUp, otherAccounts } = await browser();
    await signUp("first@example.test");
    await signUp("second@example.test");
    const changed = await call("/change-password", {
      currentPassword: "a-long-test-password",
      newPassword: "another-long-test-password",
      revokeOtherSessions: true,
    });
    expect(changed.status).toBe(200);
    expect(await otherAccounts()).toEqual(["first@example.test"]);
  });

  it("logs out of every account", async () => {
    const { call, signUp, signedInEmail } = await browser();
    const first = (await signUp("first@example.test")).body as { user: { id: string } };
    await signUp("second@example.test");
    await call("/sign-out", {});

    expect(await signedInEmail()).toBeUndefined();
    expect((await call("/account-switching/switch", { userId: first.user.id })).status).toBe(401);
  });

  it("keeps the remembered accounts when a native client signs out by bearer", async () => {
    const { call, signUp, signedInEmail, jar, keptSessionToken, sessionExists } =
      await browser(true);
    const first = (await signUp("first@example.test")).body as { user: { id: string } };
    await signUp("second@example.test");
    // A native client keeps no jar of its own; another account's kept cookie rode along.
    for (const name of [...jar.keys()]) if (!name.includes("_account-")) jar.delete(name);
    expect(await sessionExists(keptSessionToken(first.user.id))).toBe(true);

    await call("/sign-out", {});
    // The bearer caller's own session ended; the kept account is not the caller's to end.
    expect(await signedInEmail()).toBeUndefined();
    expect(await sessionExists(keptSessionToken(first.user.id))).toBe(true);
  });

  it("signs out of every remembered account when the sign-out goes through the cookie path", async () => {
    const { signUp, signedInEmail, keptSessionToken, sessionExists, cookieSignOut } =
      await browser(true);
    const first = (await signUp("first@example.test")).body as { user: { id: string } };
    await signUp("second@example.test");

    await cookieSignOut();
    expect(await signedInEmail()).toBeUndefined();
    expect(await sessionExists(keptSessionToken(first.user.id))).toBe(false);
  });

  it("signs out the remembered accounts when a bearer sign-out carries an invalid signature", async () => {
    const { signUp, jar, keptSessionToken, sessionExists, signedOut, callWithBearer } =
      await browser(true);
    const first = (await signUp("first@example.test")).body as { user: { id: string } };
    const second = (await signUp("second@example.test")).body as { user: { id: string } };
    // Capture both sessions before the sign-out, so the assertions read the database
    // and not just the cookies the sign-out itself expired.
    const remembered = [first.user.id, second.user.id].map(keptSessionToken);
    // A native client keeps no jar of its own; another account's kept cookie rode along.
    for (const name of [...jar.keys()]) if (!name.includes("_account-")) jar.delete(name);
    // The signature does not check out (signed with another key): the bearer plugin ignores
    // the header, so the request signs out through the cookie path like any browser, which
    // ends every account the jar holds, the caller's own remembered session included.
    await callWithBearer(
      `Bearer ${signedOut("forged-token", "another-secret-of-at-least-32-char")}`,
    );

    for (const token of remembered) {
      expect(await sessionExists(token)).toBe(false);
    }
  });

  it("logs out of every account when a bearer header it cannot use comes along", async () => {
    const { call, signUp, signedInEmail, sessionsOf } = await browser();
    const first = (await signUp("first@example.test")).body as { user: { id: string } };
    await signUp("second@example.test");
    await call("/sign-out", {}, { authorization: "Bearer not-a-signed-token" });

    expect(await signedInEmail()).toBeUndefined();
    expect(await sessionsOf(first.user.id)).toEqual([]);
  });
});
