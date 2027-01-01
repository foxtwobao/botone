import { findLinkedOidcAccount } from "@rakazo/auth/identity";
import { runAsSystem } from "@rakazo/db";
import type { RouterDeps } from "../router.js";

export function resolvePeripheralActor(
  { prisma, auth }: Pick<RouterDeps, "prisma" | "auth">,
  identity: { issuer: string; subject: string },
) {
  return runAsSystem("resolve a peripheral's linked account and its default Space", async () => {
    const account = await findLinkedOidcAccount(
      prisma,
      identity,
      (await auth.$context).secretConfig,
    );
    if (!account) return null;
    const space = await prisma.space.findFirst({
      where: {
        isDefault: true,
        createdByUserId: account.user.id,
        deletingAt: null,
        memberships: { some: { userId: account.user.id, role: "owner" } },
      },
      orderBy: [{ createdAt: "asc" }, { id: "asc" }],
      select: { id: true },
    });
    if (!space) return null;
    return {
      actor: {
        userId: account.user.id,
        email: account.user.email,
        spaceId: space.id,
        isDeploymentOwner: false,
      },
      accountId: account.id,
    };
  });
}
