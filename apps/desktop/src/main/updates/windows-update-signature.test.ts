import { generateKeyPairSync, sign } from "node:crypto";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";
import { expect, it } from "vitest";
import { sha512File } from "./linux-update-signature.js";
import { verifyDownloadedWindowsUpdate } from "./windows-update-signature.js";

it("verifies the executable under the bundled key and binds the signature to the release version", async () => {
  const { privateKey, publicKey } = generateKeyPairSync("ed25519");
  const directory = await mkdtemp(path.join(tmpdir(), "windows-update-test-"));
  try {
    const downloadedFile = path.join(directory, "installer.exe");
    const publicKeyPath = path.join(directory, "trusted.pem");
    await writeFile(downloadedFile, "fake installer");
    await writeFile(publicKeyPath, publicKey.export({ type: "spki", format: "pem" }));
    const version = "1.2.3";
    const digest = await sha512File(downloadedFile);
    const signature = sign(
      null,
      Buffer.from(`botone-windows-update-v1\n${version}\n${digest}\n`),
      privateKey,
    ).toString("base64");
    await verifyDownloadedWindowsUpdate({ version, downloadedFile, signature }, publicKeyPath);
    await expect(
      verifyDownloadedWindowsUpdate({ version: "1.2.4", downloadedFile, signature }, publicKeyPath),
    ).rejects.toThrow("signature is invalid");
  } finally {
    await rm(directory, { recursive: true, force: true });
  }
});
