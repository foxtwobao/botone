import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  statSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const script = fileURLToPath(new URL("./sign-harmony-hap.mjs", import.meta.url));
const secrets = {
  HARMONY_KEYSTORE_BASE64: Buffer.from("fake-keystore").toString("base64"),
  HARMONY_KEYSTORE_PASSWORD: "fake-store-password",
  HARMONY_KEY_ALIAS: "fake-alias",
  HARMONY_KEY_PASSWORD: "fake-key-password",
  HARMONY_CERT_BASE64: Buffer.from("fake-certificate").toString("base64"),
  HARMONY_PROFILE_BASE64: Buffer.from("fake-profile").toString("base64"),
};

/**
 * Runs the script against a fake `java` that records its arguments, copies the signing files it
 * was handed, and exits with the given codes for sign-app and verify-app.
 */
function sign({ signExit = 0, verifyExit = 0, without = [] } = {}) {
  const root = mkdtempSync(join(tmpdir(), "harmony-sign-test-"));
  const bin = join(root, "bin");
  const runnerTemp = join(root, "runner-temp");
  const snapshot = join(root, "snapshot");
  const log = join(root, "java-args.log");
  for (const dir of [bin, runnerTemp, snapshot]) mkdirSync(dir);
  writeFileSync(
    join(bin, "java"),
    `#!/bin/sh
printf '%s\\n' "$@" >> "${log}"
previous=""
for argument in "$@"; do
  case "$previous" in
    -keystoreFile | -appCertFile | -profileFile) cp -p "$argument" "${snapshot}/$(basename "$argument")" ;;
  esac
  previous="$argument"
done
case "$3" in sign-app) exit ${signExit} ;; *) exit ${verifyExit} ;; esac
`,
    { mode: 0o755 },
  );
  const env = { PATH: `${bin}:${process.env.PATH}`, RUNNER_TEMP: runnerTemp };
  for (const [name, value] of Object.entries(secrets)) {
    if (!without.includes(name)) env[name] = value;
  }
  const result = spawnSync(
    process.execPath,
    [script, "hap-sign-tool.jar", "unsigned.hap", "signed.hap"],
    { env, encoding: "utf8" },
  );
  const args = existsSync(log) ? readFileSync(log, "utf8").trimEnd().split("\n") : [];
  return { ...result, args, runnerTemp, snapshot };
}

test("signs with the secret material, verifies the result, and removes the material", () => {
  const { status, stderr, args, runnerTemp, snapshot } = sign();
  assert.equal(status, 0, stderr);
  // The second `java -jar` starts the verification call.
  const verifyStart = args.indexOf("-jar", args.indexOf("sign-app"));
  const signArgs = args.slice(0, verifyStart);
  const verifyArgs = args.slice(verifyStart);
  assert.deepEqual(signArgs.slice(0, 3), ["-jar", "hap-sign-tool.jar", "sign-app"]);
  assert.deepEqual(signArgs.slice(3, 9), [
    "-mode",
    "localSign",
    "-keyAlias",
    "fake-alias",
    "-keyPwd",
    "fake-key-password",
  ]);
  for (const [option, value] of [
    ["-signAlg", "SHA256withECDSA"],
    ["-keystorePwd", "fake-store-password"],
    ["-inFile", "unsigned.hap"],
    ["-outFile", "signed.hap"],
  ]) {
    assert.equal(signArgs[signArgs.indexOf(option) + 1], value, option);
  }
  for (const [file, content] of [
    ["release.p12", "fake-keystore"],
    ["release.cer", "fake-certificate"],
    ["release.p7b", "fake-profile"],
  ]) {
    assert.equal(readFileSync(join(snapshot, file), "utf8"), content);
    assert.equal(statSync(join(snapshot, file)).mode & 0o777, 0o600, file);
  }
  assert.deepEqual(verifyArgs.slice(0, 3), ["-jar", "hap-sign-tool.jar", "verify-app"]);
  assert.equal(verifyArgs[verifyArgs.indexOf("-inFile") + 1], "signed.hap");
  assert.deepEqual(readdirSync(runnerTemp), []);
});

test("names every missing secret and never starts the signing tool", () => {
  const { status, stderr, args, runnerTemp } = sign({
    without: ["HARMONY_KEY_ALIAS", "HARMONY_PROFILE_BASE64"],
  });
  assert.notEqual(status, 0);
  assert.match(stderr, /HARMONY_KEY_ALIAS/);
  assert.match(stderr, /HARMONY_PROFILE_BASE64/);
  assert.deepEqual(args, []);
  assert.deepEqual(readdirSync(runnerTemp), []);
});

test("a failed signature or verification fails the script without printing passwords", () => {
  for (const failure of [{ signExit: 1 }, { verifyExit: 1 }]) {
    const { status, stdout, stderr, args, runnerTemp } = sign(failure);
    assert.notEqual(status, 0);
    assert.equal(args.includes("verify-app"), !("signExit" in failure));
    for (const password of [secrets.HARMONY_KEYSTORE_PASSWORD, secrets.HARMONY_KEY_PASSWORD]) {
      assert.ok(!stdout.includes(password), password);
      assert.ok(!stderr.includes(password), password);
    }
    assert.deepEqual(readdirSync(runnerTemp), []);
  }
});
