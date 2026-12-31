// Strict fixture boundary: responses must satisfy the same schemas as the real backend.
import { tsImport } from "tsx/esm/api";
import { json, rpcError } from "../fixture-http.mjs";

const { appContract } = await tsImport("@rakazo/contracts/app-contract", import.meta.url);
const { userDeviceListSchema } = await tsImport("@rakazo/contracts", import.meta.url);

function contractSchema(path, kind) {
  const procedure = path.split(".").reduce((current, key) => current[key], appContract);
  return procedure["~orpc"][`${kind}Schema`];
}

export function outputJson(res, path, value) {
  json(res, 200, { json: contractSchema(path, "output").parse(value) });
}

export function parseInput(path, value) {
  return contractSchema(path, "input").parse(value);
}

export function validInput(path, value) {
  const schema = contractSchema(path, "input");
  return schema ? schema.safeParse(value).success : Object.keys(value).length === 0;
}

/** Parse before dispatch so transformed inputs and defaults reach the fixture just as on the server. */
export function requestInput(res, path, body) {
  const schema = contractSchema(path, "input");
  try {
    const envelope = JSON.parse(body || "{}");
    if (typeof envelope !== "object" || envelope === null || Array.isArray(envelope))
      throw new TypeError("bad envelope");
    let input = null;
    if (Object.hasOwn(envelope, "json")) {
      input = envelope.json;
    } else if (Object.keys(envelope).length === 0) {
      input = {};
    } else {
      throw new TypeError("missing json");
    }
    if (schema) return schema.parse(input);
    if (
      input !== null &&
      typeof input === "object" &&
      !Array.isArray(input) &&
      !Object.keys(input).length
    )
      return {};
  } catch (error) {
    if (
      !(error instanceof SyntaxError) &&
      error.name !== "ZodError" &&
      !(error instanceof TypeError)
    )
      throw error;
  }
  rpcError(res, 400, "BAD_REQUEST", "Input validation failed");
  return null;
}

export function pairedDevicesJson(res, value) {
  json(res, 200, userDeviceListSchema.parse(value));
}
