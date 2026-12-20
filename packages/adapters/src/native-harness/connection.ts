import type { SandboxProvider, SecretStore } from "@rakazo/adapter-kit";
import { createAdapterContext, supportsComputerExecution } from "@rakazo/adapter-kit";
import type { ExecutionConnection, PrismaClient } from "@rakazo/db";
import { executionOwnerSchema } from "@rakazo/native-runtime/managed-configuration";
import { toComputerRef } from "../computers/screens/computer-support.js";

export async function executionConnectionClient(
  {
    secrets,
    sandbox,
    prisma,
  }: { secrets: SecretStore; sandbox?: SandboxProvider; prisma: PrismaClient },
  connection: ExecutionConnection,
) {
  if (connection.revokedAt) throw new Error("execution_connection_revoked");
  if (!supportsComputerExecution(sandbox)) throw new Error("computer_execution_unavailable");
  const saved = executionOwnerSchema.parse(
    JSON.parse(await secrets.load(connection.secretRef, connection.id)),
  );
  if (
    saved.computerId !== connection.computerId ||
    saved.spaceId !== connection.spaceId ||
    saved.userId !== connection.userId
  )
    throw new Error("execution_scope_mismatch");
  const computer = await prisma.computer.findFirstOrThrow({
    where: { id: saved.computerId, spaceId: saved.spaceId, userId: saved.userId },
  });
  const client = await sandbox.execution(
    { ...toComputerRef(computer), id: computer.id },
    createAdapterContext(saved, "", "native-execution"),
    connection.identity,
  );
  if (!client) throw new Error("computer_execution_unavailable");
  return client;
}
