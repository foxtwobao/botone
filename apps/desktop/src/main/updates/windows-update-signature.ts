import { createPublicKey, verify } from "node:crypto";
import { readFile } from "node:fs/promises";
import type { DownloadedUpdate } from "./auto-update.js";
import { sha512File } from "./linux-update-signature.js";

export async function verifyDownloadedWindowsUpdate(
  update: DownloadedUpdate,
  publicKeyPath: string,
) {
  if (!update.signature || !/^[A-Za-z0-9+/]{86}==$/.test(update.signature)) {
    throw new Error("Windows update signature is missing or invalid.");
  }
  const key = createPublicKey(await readFile(publicKeyPath));
  const digest = await sha512File(update.downloadedFile);
  const message = Buffer.from(`botone-windows-update-v1\n${update.version}\n${digest}\n`);
  if (
    key.asymmetricKeyType !== "ed25519" ||
    !verify(null, message, key, Buffer.from(update.signature, "base64"))
  ) {
    throw new Error("Windows update signature is invalid.");
  }
}
