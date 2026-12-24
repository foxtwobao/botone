import { createHash } from "node:crypto";
import { createAdapterContext, supportsComputerExecution } from "@rakazo/adapter-kit";
import { personalComputerWhere, toComputerRef } from "@rakazo/adapters";
import type { Actor } from "@rakazo/contracts";
import { isUniqueViolation } from "@rakazo/db";
import type { RouterDeps } from "./router.js";

/** Provision only the selected, personally owned computer; never boot it to open settings. */
export async function ensureAutomaticExecution(
  deps: RouterDeps,
  actor: Actor,
  computerId: string | null,
) {
  if (!supportsComputerExecution(deps.sandbox) || !computerId) return;
  const computer = await deps.prisma.computer.findFirst({
    where: { id: computerId, ...personalComputerWhere(actor) },
  });
  if (!computer) return;
  const scope = { spaceId: actor.spaceId, userId: actor.userId, computerId };
  const plaintext = JSON.stringify(scope);
  const id = `managed-${createHash("sha256").update(plaintext).digest("hex")}`;
  const existing = await deps.prisma.executionConnection.findUnique({ where: { id } });
  if (existing?.revokedAt) return;
  const offline = { id, computerId, label: "Computer", online: false as const, profiles: [] };
  if (!computer.providerRef) return offline;
  const ref = toComputerRef(computer);
  if (computer.state === "running")
    await deps.sandbox.prepare(ref, createAdapterContext(actor, "", "execution-initialization"));
  const bound = existing && (await deps.secrets.load(existing.secretRef, id)) === plaintext;
  const client = await deps.sandbox.execution(
    { ...ref, id: computerId },
    createAdapterContext(actor, "", "execution-discovery"),
    existing?.identity,
  );
  if (!client) return;
  const description = await client.describe().catch(() => null);
  if (bound) return { id, secretRef: existing.secretRef, description };
  if (!description) return offline;
  // A lost journal is a different service, not permission to revive old dispatches.
  if (existing && existing.identity !== description.id) return;
  const secret = await deps.secrets.put(plaintext, createAdapterContext(actor, "", id), {
    recordId: id,
  });
  if (existing) {
    await deps.prisma.executionConnection.updateMany({
      where: { id, revokedAt: null, secretRef: existing.secretRef },
      data: { secretRef: secret.ref },
    });
  } else {
    try {
      const stored = await deps.prisma.executionConnection.upsert({
        where: { id },
        create: {
          id,
          ...scope,
          label: "Computer",
          identity: description.id,
          secretRef: secret.ref,
        },
        update: {},
      });
      return { id, secretRef: stored.secretRef, description };
    } catch (error) {
      if (!isUniqueViolation(error)) throw error;
      // A concurrent initializer inserted the same deterministic id first.
      const inserted = await deps.prisma.executionConnection.findUnique({ where: { id } });
      if (!inserted) throw error;
      return { id, secretRef: inserted.secretRef, description };
    }
  }
  return { id, secretRef: secret.ref, description };
}
