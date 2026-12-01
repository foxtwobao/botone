// Expo applies expo-apple-authentication's config plugin whenever the package is installed, which
// adds the Sign In with Apple entitlement. This app signs in through its own provider, and its
// provisioning profile has no Sign In with Apple capability, so the archive fails to sign with it.
// Remove this plugin if the app turns on Sign In with Apple and its profile includes it.
const { withEntitlementsPlist } = require("expo/config-plugins");

const APPLE_SIGN_IN = "com.apple.developer.applesignin";

function removeAppleSignIn(entitlements) {
  delete entitlements[APPLE_SIGN_IN];
  return entitlements;
}

function withoutAppleSignIn(config) {
  return withEntitlementsPlist(config, (cfg) => {
    removeAppleSignIn(cfg.modResults);
    return cfg;
  });
}

module.exports = withoutAppleSignIn;
module.exports.removeAppleSignIn = removeAppleSignIn;
