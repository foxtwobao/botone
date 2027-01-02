import type { HostExecution, PrismaClient } from "@rakazo/db";
import {
  ContentDecryptionError,
  ciphertextKeyId,
  contentEncryptionOf,
  decryptText,
  encryptText,
} from "@rakazo/db";
import type { OutputState } from "./output.js";

type PendingOutput = {
  state: OutputState;
  bytes: number;
  // compat-shim(after v0.50.0) An older server may append directly to resultText.
  publishedLength?: number;
  // A disconnected desktop cannot supply the grant again to finish redacting the tail.
  tail: string;
};

export function splitHostOutput(text: string, pending?: PendingOutput) {
  const boundary = pending?.publishedLength ?? text.length;
  return { published: text.slice(0, boundary), appended: text.slice(boundary) };
}

function location(saved: HostExecution) {
  return {
    table: "host_executions",
    column: "outputState",
    rowId: saved.runId,
    owner: saved.userId,
  };
}

/** Only published text goes in resultText. The matcher can still hold part of a credential. */
export async function sealPendingOutput(
  prisma: PrismaClient,
  saved: HostExecution,
  pending: PendingOutput,
) {
  const ring = contentEncryptionOf(prisma)?.ring;
  if (!ring) throw new Error("Host output encryption is unavailable");
  return encryptText(await ring.current(saved.spaceId), location(saved), JSON.stringify(pending));
}

export async function openPendingOutput(
  prisma: PrismaClient,
  saved: HostExecution,
): Promise<PendingOutput | undefined> {
  if (!saved.outputState) return;
  const id = ciphertextKeyId(saved.outputState);
  const ring = contentEncryptionOf(prisma)?.ring;
  if (!id || !ring) throw new ContentDecryptionError();
  const key = await ring.byId(id);
  if (key.spaceId !== saved.spaceId) throw new ContentDecryptionError();
  return JSON.parse(decryptText(key, location(saved), saved.outputState));
}
