import { expect, it } from "vitest";
import { nativeLaunchArguments } from "./launch-arguments.js";
import { startRequest } from "./protocol.test-support.js";

it("uses each native protocol with the run's own MCP socket and no deployment credentials", () => {
  const request = startRequest({ model: "example-model" });
  const codex = nativeLaunchArguments("codex", request, "/tmp/run-a.sock");
  expect(codex.at(-1)).toBe("app-server");
  expect(codex.join(" ")).toContain("/tmp/run-a.sock");
  expect(codex.join(" ")).not.toContain("model_provider=");
  expect(codex).not.toContain("exec");
  const claude = nativeLaunchArguments("claude", request, "/tmp/run-b.sock");
  expect(claude).toContain("stream-json");
  expect(claude.at(-1)).toBe("example-model");
  expect(claude.join(" ")).toContain("/tmp/run-b.sock");
  expect(nativeLaunchArguments("deepseek", request, "/tmp/run-c.sock")).toEqual([
    "dsh",
    "--profile",
    "acp",
  ]);
});

it("delegates only platform-gated calls to the trusted Claude MCP server", () => {
  const args = nativeLaunchArguments("claude", startRequest(), "/tmp/run.sock");
  const option = (flag: string) => args[args.indexOf(flag) + 1]!;
  expect(args).toContain("--strict-mcp-config");
  expect(option("--permission-mode")).toBe("default");
  expect(option("--permission-prompt-tool")).toBe("mcp__permissions__approve");
  const { permissions } = JSON.parse(option("--settings"));
  expect(permissions.allow.toSorted()).toEqual([
    "mcp__platform__find_tool",
    "mcp__platform__message_bot",
    "mcp__platform__publish_file",
    "mcp__platform__use_tool",
  ]);
});
