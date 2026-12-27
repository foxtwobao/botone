// Strict fixture boundary: responses must satisfy the same schemas as the real backend.
import { tsImport } from "tsx/esm/api";
import { json } from "../fixture-http.mjs";

const { appContract } = await tsImport("@rakazo/contracts", import.meta.url);

function contractSchema(path, kind) {
  const procedure = path.split(".").reduce((current, key) => current[key], appContract);
  return procedure["~orpc"][`${kind}Schema`];
}

export function outputJson(res, path, value) {
  json(res, 200, { json: contractSchema(path, "output").parse(value) });
}

export function validInput(path, value) {
  return contractSchema(path, "input").safeParse(value).success;
}
