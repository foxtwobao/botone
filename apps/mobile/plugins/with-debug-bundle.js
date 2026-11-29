// Keeps the JS bundle embedded in debug installs so a debug APK runs standalone
// without Metro (the gradle plugin skips bundling for debuggable variants).
const { withAppBuildGradle } = require("expo/config-plugins");

const TEMPLATE_COMMENT = '// debuggableVariants = ["liteDebug", "prodDebug"]';
const EMBED_COMMENT =
  "// This debug APK is a standalone install (no Metro), so embed the JS bundle.";
const EMBED_LINE = `${EMBED_COMMENT}\n    debuggableVariants = []`;

module.exports = function withDebugBundle(config) {
  return withAppBuildGradle(config, (cfg) => {
    const { contents } = cfg.modResults;
    if (contents.includes("debuggableVariants = []")) return cfg;
    if (!contents.includes(TEMPLATE_COMMENT))
      throw new Error("The React Native gradle template changed: find where debuggableVariants is set.");
    cfg.modResults.contents = contents.replace(TEMPLATE_COMMENT, EMBED_LINE);
    return cfg;
  });
};
