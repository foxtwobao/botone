import type { UserAccessCredential } from "@rakazo/adapters";
import { ApplicationCredentialError } from "@rakazo/adapters";
import type { Auth } from "@rakazo/auth";
import { readExternalAccountIdentity } from "@rakazo/auth/identity";
import type { PrismaClient } from "@rakazo/db";

import { appTokenReader } from "./connected-app-refresh.js";

/** Reuse the verified account and Better Auth's encrypted-token refresh path. */
export function userAppCredentialReader(prisma: PrismaClient, auth: Auth, issuer?: string) {
  const read = appTokenReader(prisma, auth);
  return async (userId: string): Promise<UserAccessCredential | null> => {
    const authSecret = (await auth.$context).secretConfig;
    const current = () => readExternalAccountIdentity(prisma, userId, issuer, authSecret);
    const identity = await current();
    if (!identity) return null;
    let lastRead: number | undefined;
    const token = async (refresh: boolean) => {
      const before = await current();
      if (before?.accountId !== identity.accountId || before.binding !== identity.binding)
        throw new ApplicationCredentialError("account_changed", 409);
      const force = refresh && (lastRead === undefined || lastRead === before.updatedAt.getTime());
      const result = await read(userId, before, force);
      const after = await current();
      if (after?.accountId !== identity.accountId || after.binding !== identity.binding)
        throw new ApplicationCredentialError("account_changed", 409);
      lastRead = after.updatedAt.getTime();
      return result;
    };
    return {
      accountId: identity.accountId,
      binding: identity.binding,
      updatedAt: identity.updatedAt,
      accessToken: () => token(false),
      refreshAccessToken: () => token(true),
    };
  };
}
