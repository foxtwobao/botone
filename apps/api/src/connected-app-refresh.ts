import { ApplicationCredentialError } from "@rakazo/adapters";
import type { Auth } from "@rakazo/auth";
import { jitterMs } from "@rakazo/core";
import type { PrismaClient } from "@rakazo/db";
import { withLease } from "@rakazo/db";

type Account = {
  accountId: string;
  binding: string;
  updatedAt: Date;
  accessTokenExpiresAt: Date | null;
};

const required = () => new ApplicationCredentialError("authentication_required", 401);
const unavailable = () => new ApplicationCredentialError("authentication_unavailable", 503);

function rejectedGrant(error: unknown) {
  const cause = error instanceof Error ? error.cause : undefined;
  return (
    typeof cause === "object" &&
    cause !== null &&
    "status" in cause &&
    (cause.status === 400 || cause.status === 401 || cause.status === 403) &&
    "error" in cause &&
    cause.error === "invalid_grant"
  );
}

/** Share refreshes across app requests, never across account revisions or sign-ins. */
export function appTokenReader(prisma: PrismaClient, auth: Auth) {
  const active = new Map<string, Promise<string>>();
  const failures = new Map<string, { delay: number; until: number }>();

  return async (userId: string, account: Account, force: boolean) => {
    const { accountId, binding, updatedAt, accessTokenExpiresAt } = account;
    const input = { body: { userId, accountId } };
    const key = JSON.stringify([userId, accountId, binding, updatedAt.getTime()]);
    const pending = active.get(key);
    if (pending) return pending;

    const read = async (refresh?: string) => {
      const result = await (force
        ? auth.api.refreshToken(input)
        : auth.api.getAccessToken(input)
      ).catch(async (error: unknown) => {
        if (refresh && rejectedGrant(error)) {
          // A concurrent login or rotation must keep its new grant.
          const cleared = await prisma.account.updateMany({
            where: {
              id: accountId,
              userId,
              providerId: "oidc",
              accountId: binding,
              updatedAt,
              refreshToken: refresh,
            },
            data: { refreshToken: null, refreshTokenExpiresAt: null },
          });
          if (!cleared.count) throw unavailable();
          throw required();
        }
        const code = (error as { body?: { code?: string } })?.body?.code;
        if (
          code &&
          ["ACCOUNT_NOT_FOUND", "REFRESH_TOKEN_NOT_FOUND", "INVALID_TOKEN"].includes(code)
        )
          throw required();
        throw unavailable();
      });
      if (
        !result.accessToken ||
        (result.accessTokenExpiresAt &&
          new Date(result.accessTokenExpiresAt).getTime() <= Date.now())
      )
        throw required();
      return result.accessToken;
    };

    // Better Auth refreshes automatically within five seconds of expiry.
    if (!force && (!accessTokenExpiresAt || accessTokenExpiresAt.getTime() > Date.now() + 10_000))
      return read();
    const previous = failures.get(key);
    if (previous && previous.until > Date.now()) throw unavailable();
    const work = withLease(
      prisma,
      `connected-app-refresh:${accountId}`,
      { ttlMs: 30_000 },
      async () => {
        const row = await prisma.account.findFirst({
          where: { id: accountId, userId, providerId: "oidc", accountId: binding, updatedAt },
          select: { refreshToken: true, refreshTokenExpiresAt: true },
        });
        if (!row) throw unavailable();
        if (
          !row.refreshToken ||
          (row.refreshTokenExpiresAt && row.refreshTokenExpiresAt.getTime() <= Date.now())
        )
          throw required();
        try {
          const token = await read(row.refreshToken);
          failures.delete(key);
          return token;
        } catch (error) {
          if (error instanceof ApplicationCredentialError && error.status === 503) {
            const delay = Math.min((previous?.delay ?? 15_000) * 2, 15 * 60_000);
            failures.delete(key);
            failures.set(key, { delay, until: Date.now() + jitterMs(delay) });
            if (failures.size > 4096) failures.delete(failures.keys().next().value!);
          }
          throw error;
        }
      },
    )
      .catch((error: unknown) => {
        throw error instanceof ApplicationCredentialError ? error : unavailable();
      })
      .finally(() => active.delete(key));
    active.set(key, work);
    return work;
  };
}
