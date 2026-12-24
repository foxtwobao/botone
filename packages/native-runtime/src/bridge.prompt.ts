const pageInstructions =
  'For native Pages, find save_page and use it with {"help":true} for the Page Kit before saving.';

export const platformToolInstructions = `The platform MCP server provides find_tool and use_tool. If deferred, look them up in the mcp__platform namespace. ${pageInstructions}`;

export const deviceToolInstructions = `Use find_tool and use_tool for platform actions. ${pageInstructions}`;
