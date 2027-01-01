import type { Auth } from "@rakazo/auth";
import type { Actor } from "@rakazo/contracts";
import type { PrismaClient } from "@rakazo/db";
import { beforeEach, expect, it, vi } from "vitest";
import { userAppCredentialReader } from "./connected-app-credentials.js";

const { identity } = vi.hoisted(() => ({ identity: vi.fn() }));
vi.mock("@rakazo/auth/identity", () => ({ readExternalAccountIdentity: identity }));
const grant = { refreshToken: "sealed", refreshTokenExpiresAt: null };
const prisma = {
  $queryRaw: async () => [{ fence: 1n }],
  account: {
    findFirst: vi.fn(async () => grant as typeof grant | null),
    updateMany: vi.fn(async () => ({ count: 1 })),
  },
};
const actor: Actor = {
  userId: "user-a",
  spaceId: "space-a",
  email: "demo@example.test",
  isDeploymentOwner: false,
};
const binding = {
  accountId: "account-a",
  binding: "binding-a",
  updatedAt: new Date(1000),
  accessTokenExpiresAt: new Date(0),
  issuer: "https://identity.example.test",
  subject: "subject-a",
};
function authFixture() {
  const getAccessToken = vi.fn(async () => ({
    accessToken: "fake-user-access",
    accessTokenExpiresAt: new Date(Date.now() + 60_000),
  }));
  const refreshToken = vi.fn(async () => ({
    accessToken: "fake-refreshed-access",
    accessTokenExpiresAt: new Date(Date.now() + 60_000),
  }));
  const auth = {
    $context: Promise.resolve({ secretConfig: "fake-encryption-key" }),
    api: { getAccessToken, refreshToken },
  } as unknown as Auth;
  return {
    auth,
    getAccessToken,
    refreshToken,
    read: userAppCredentialReader(prisma as unknown as PrismaClient, auth, binding.issuer),
  };
}
beforeEach(() => {
  vi.clearAllMocks();
  identity.mockResolvedValue({ ...binding });
});
it("gets and refreshes the exact user's stored account through the existing auth API", async () => {
  const f = authFixture();
  const credential = await f.read(actor.userId);
  expect(credential).toMatchObject({
    accountId: "account-a",
    binding: "binding-a",
  });
  expect(f.getAccessToken).not.toHaveBeenCalled();
  expect(await credential!.accessToken()).toBe("fake-user-access");
  expect(f.getAccessToken).toHaveBeenCalledWith({
    body: { userId: "user-a", accountId: "account-a" },
  });
  expect(await credential!.refreshAccessToken!()).toBe("fake-refreshed-access");
  expect(f.refreshToken).toHaveBeenCalledWith({
    body: { userId: "user-a", accountId: "account-a" },
  });
});
it("does not obtain credentials without a verified binding", async () => {
  const f = authFixture();
  identity.mockResolvedValue(null);
  expect(await f.read(actor.userId)).toBeNull();
  expect(f.getAccessToken).not.toHaveBeenCalled();
});
it("stops if the bound account changes while obtaining or refreshing its token", async () => {
  const f = authFixture();
  identity
    .mockResolvedValueOnce(binding)
    .mockResolvedValueOnce(binding)
    .mockResolvedValueOnce({ ...binding, binding: "replaced" });
  await expect(
    f.read(actor.userId).then((credential) => credential!.accessToken()),
  ).rejects.toMatchObject({ code: "account_changed" });
  identity.mockResolvedValue(binding);
  const credential = await f.read(actor.userId);
  identity.mockResolvedValue({ ...binding, accountId: "account-b" });
  await expect(credential!.refreshAccessToken!()).rejects.toMatchObject({
    code: "account_changed",
  });
  expect(f.refreshToken).not.toHaveBeenCalled();
});
it("separates invalid authentication from temporary failures without exposing provider errors", async () => {
  const f = authFixture();
  f.getAccessToken.mockRejectedValueOnce({ body: { code: "ACCOUNT_NOT_FOUND" } });
  await expect(
    f.read(actor.userId).then((credential) => credential!.accessToken()),
  ).rejects.toMatchObject({
    code: "authentication_required",
    status: 401,
  });
  f.getAccessToken.mockRejectedValueOnce(new Error("fake-sensitive-provider-detail"));
  await expect(
    f.read(actor.userId).then((credential) => credential!.accessToken()),
  ).rejects.toMatchObject({
    code: "authentication_unavailable",
    status: 503,
    message: "Application credential: authentication_unavailable",
  });
  identity.mockResolvedValue({ ...binding, updatedAt: new Date(2000) });
  f.getAccessToken.mockResolvedValueOnce({
    accessToken: "expired-access",
    accessTokenExpiresAt: new Date(0),
  });
  await expect(
    f.read(actor.userId).then((credential) => credential!.accessToken()),
  ).rejects.toMatchObject({ code: "authentication_required" });
});

it("shares one automatic refresh across independently initialized apps for the same account", async () => {
  const f = authFixture();
  const readers = await Promise.all(Array.from({ length: 5 }, () => f.read(actor.userId)));
  const tokens = await Promise.all(readers.map((reader) => reader!.accessToken()));
  expect(tokens).toEqual(Array(5).fill("fake-user-access"));
  expect(f.getAccessToken).toHaveBeenCalledOnce();
});

it.each([false, true])(
  "retires only the rejected grant and stops until login (forced %s)",
  async (force) => {
    const f = authFixture();
    const call = force ? f.refreshToken : f.getAccessToken;
    call.mockRejectedValueOnce(
      new Error("wrapped", { cause: { status: 400, error: "invalid_grant" } }),
    );
    const read = async () => {
      const credential = (await f.read(actor.userId))!;
      return force ? credential.refreshAccessToken!() : credential.accessToken();
    };
    await expect(read()).rejects.toMatchObject({ status: 401 });
    expect(prisma.account.updateMany).toHaveBeenCalledWith({
      where: {
        id: binding.accountId,
        accountId: binding.binding,
        userId: actor.userId,
        providerId: "oidc",
        updatedAt: binding.updatedAt,
        refreshToken: grant.refreshToken,
      },
      data: { refreshToken: null, refreshTokenExpiresAt: null },
    });
    prisma.account.findFirst.mockResolvedValueOnce({ ...grant, refreshToken: "" });
    await expect(read()).rejects.toMatchObject({ status: 401 });
    expect(call).toHaveBeenCalledOnce();
    identity.mockResolvedValue({ ...binding, updatedAt: new Date(2000) });
    await expect(read()).resolves.toBeTruthy();
  },
);

it("does not clear a rotated grant or back off the next login after a stale rejection", async () => {
  const f = authFixture();
  f.getAccessToken.mockRejectedValueOnce(
    new Error("wrapped", { cause: { status: 400, error: "invalid_grant" } }),
  );
  prisma.account.updateMany.mockResolvedValueOnce({ count: 0 });
  const credential = (await f.read(actor.userId))!;
  await expect(credential.accessToken()).rejects.toMatchObject({ status: 503 });
  identity.mockResolvedValue({ ...binding, updatedAt: new Date(3000) });
  await expect(credential.accessToken()).resolves.toBe("fake-user-access");
});

it("backs off temporary failures without revoking credentials and resets after success", async () => {
  vi.useFakeTimers();
  try {
    const f = authFixture();
    const read = async () => (await f.read(actor.userId))!.accessToken();
    f.getAccessToken
      .mockRejectedValueOnce(
        new Error("wrapped", { cause: { status: 503, error: "invalid_grant" } }),
      )
      .mockRejectedValueOnce(new Error("timeout"));
    await expect(read()).rejects.toMatchObject({ status: 503 });
    await expect(read()).rejects.toMatchObject({ status: 503 });
    expect(f.getAccessToken).toHaveBeenCalledOnce();
    await vi.advanceTimersByTimeAsync(30_001);
    await expect(read()).rejects.toMatchObject({ status: 503 });
    await vi.advanceTimersByTimeAsync(29_999);
    await expect(read()).rejects.toMatchObject({ status: 503 });
    expect(f.getAccessToken).toHaveBeenCalledTimes(2);
    await vi.advanceTimersByTimeAsync(30_002);
    await expect(read()).resolves.toBe("fake-user-access");
    await expect(read()).resolves.toBe("fake-user-access");
    expect(prisma.account.updateMany).not.toHaveBeenCalled();
  } finally {
    vi.useRealTimers();
  }
});
