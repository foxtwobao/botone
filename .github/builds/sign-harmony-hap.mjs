// biome-ignore-all lint/suspicious/noUndeclaredEnvVars: CI packaging runs directly, outside Turbo.
// Signs an unsigned HarmonyOS HAP with the release material in GitHub Secrets and verifies the
// result. hvigor cannot do this itself: it only reads DevEco's machine-bound encrypted passwords
// from build-profile.json5, so the package stays unsigned and the SDK's hap-sign-tool signs it.
// usage: node sign-harmony-hap.mjs <hap-sign-tool.jar> <unsigned.hap> <signed.hap>
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";

const [tool, input, output] = process.argv.slice(2);
if (!tool || !input || !output) {
  console.error("usage: node sign-harmony-hap.mjs <hap-sign-tool.jar> <unsigned.hap> <signed.hap>");
  process.exit(2);
}
const secrets = [
  "HARMONY_KEYSTORE_BASE64",
  "HARMONY_KEYSTORE_PASSWORD",
  "HARMONY_KEY_ALIAS",
  "HARMONY_KEY_PASSWORD",
  "HARMONY_CERT_BASE64",
  "HARMONY_PROFILE_BASE64",
];
const missing = secrets.filter((name) => !process.env[name]);
if (missing.length > 0) {
  console.error(`Missing signing secrets: ${missing.join(", ")}`);
  process.exit(1);
}

// spawnSync, not execFileSync: a failed command must never print its argv, which holds the passwords.
function hapSignTool(args) {
  const result = spawnSync("java", ["-jar", tool, ...args], { stdio: "inherit" });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(`hap-sign-tool ${args[0]} failed`);
}

const material = mkdtempSync(
  path.join(process.env.RUNNER_TEMP ?? tmpdir(), "botone-harmony-signing-"),
);
try {
  const write = (name, secret) => {
    const file = path.join(material, name);
    writeFileSync(file, Buffer.from(process.env[secret], "base64"), { mode: 0o600 });
    return file;
  };
  const keystore = write("release.p12", "HARMONY_KEYSTORE_BASE64");
  const cert = write("release.cer", "HARMONY_CERT_BASE64");
  const profile = write("release.p7b", "HARMONY_PROFILE_BASE64");
  hapSignTool([
    "sign-app",
    "-mode",
    "localSign",
    "-keyAlias",
    process.env.HARMONY_KEY_ALIAS,
    "-keyPwd",
    process.env.HARMONY_KEY_PASSWORD,
    "-appCertFile",
    cert,
    "-profileFile",
    profile,
    "-profileSigned",
    "1",
    "-inFile",
    input,
    // The key DevEco Studio generates for a release certificate is ECC; an RSA key needs SHA256withRSA here.
    "-signAlg",
    "SHA256withECDSA",
    "-keystoreFile",
    keystore,
    "-keystorePwd",
    process.env.HARMONY_KEYSTORE_PASSWORD,
    "-outFile",
    output,
  ]);
  hapSignTool([
    "verify-app",
    "-inFile",
    output,
    "-outCertChain",
    path.join(material, "chain.cer"),
    "-outProfile",
    path.join(material, "profile.p7b"),
  ]);
} finally {
  rmSync(material, { recursive: true, force: true });
}
