// The organization fixture's one mount point in spike-sse-server.mjs: its controls, its HTTP export,
// the spaces/list answer for a Space an organization created, and its RPCs — in the order the server
// chain needs, since those routes run before the Space and model fixtures that own their siblings.
import {
  handleOrganizationSpaces,
  handleOrganizationsControl,
  handleOrganizationsHttp,
  handleOrganizationsRpc,
} from "./fixture.mjs";

export { resetOrganizationsFixture } from "./fixture.mjs";

// The server records requests before dispatch, including invalid bodies. Never log a key form.
export function isKeyWrite(path) {
  return path.split("?")[0] === "/rpc/models/organizationConnections/create";
}

/** True when an organization route answered. */
export function handleOrganizationsSpike(req, res, body, sendSignal) {
  if (handleOrganizationsControl(req, res, body, sendSignal)) return true;
  if (handleOrganizationsHttp(req, res)) return true;
  if (handleOrganizationSpaces(req, res, body)) return true;
  return handleOrganizationsRpc(req, res, body, sendSignal);
}
