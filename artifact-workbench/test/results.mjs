import assert from "node:assert/strict";
import { copyFileSync, existsSync, mkdtempSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";

const require = createRequire("/opt/artifact-workbench/package.json");
const { Client } = require("@modelcontextprotocol/client");
const { StdioClientTransport } = require("@modelcontextprotocol/client/stdio");
const { command: [command, ...args], environment } = require(process.env.OPENCODE_CONFIG).mcp.rea;

const client = new Client({ name: "case-test", version: "1" });
// Observe only the presence of synthetic credentials, never their values.
const bin = mkdtempSync("/run/opencode/check-rea-");
writeFileSync(`${bin}/rea`, `#!/bin/sh
if env | grep -qE '^(OPENAI_API_KEY|ANTHROPIC_API_KEY|OPENROUTER_API_KEY|OPENCODE_CONFIG_CONTENT)='; then
  touch /tmp/unexpected-credentials
fi
touch /tmp/checked-environment
exec /opt/artifact-workbench/node_modules/.bin/rea "$@"
`, { mode: 0o700 });
const env = { ...process.env, ...environment, PATH: bin + ":" + process.env.PATH,
  OPENCODE_CONFIG_CONTENT: "fixture" };
await client.connect(new StdioClientTransport({ command, args, env }));
try {
  const imports = await client.callTool({
    name: "inspect_pe_imports",
    arguments: { path: "/case/input/fixture.exe" },
  });
  assert.ok(!imports.isError, imports.content[0].text.slice(0, 200));
  const first = JSON.parse(imports.content[0].text);
  assert.ok(first.pages > 1, "Expected a paged import table");
  let text = first.text;
  for (let page = 2; page <= first.pages; page++) {
    const response = await client.callTool({
      name: "read_result",
      arguments: { result_id: first.result_id, page },
    });
    assert.ok(!response.isError);
    const part = JSON.parse(response.content[0].text);
    assert.equal(part.page, page);
    assert.equal(part.result_id, first.result_id);
    text += part.text;
  }
  const report = JSON.parse(text);
  assert.equal(report.subject.format, "pe");
  assert.match(JSON.stringify(report.normalized_result), /kernel32\.dll/i);
  for (const page of [0, first.pages + 1]) {
    const invalid = await client.callTool({
      name: "read_result", arguments: { result_id: first.result_id, page },
    });
    assert.equal(invalid.isError, true);
  }
  console.log("Reassembled the PE imports from %d pages.", first.pages);

  const outside = "/tmp/fixture.exe";
  copyFileSync("/case/input/fixture.exe", outside);
  for (const [name, parameters] of [
    ["inspect_pe_imports", { path: outside }],
    ["inspect_native_exports", { path: outside }],
    ["open_binary", { path: outside }],
    ["open_binary", { path: "/case/input/fixture.exe", snapshot_path: outside }],
    ["close_binary", { snapshot_path: "/tmp/snapshot" }],
  ]) {
    const denied = await client.callTool({ name, arguments: parameters });
    assert.equal(denied.isError, true, name);
    assert.match(denied.content[0].text, /case policy/i);
  }
  assert.ok(existsSync("/tmp/checked-environment"));
  assert.ok(!existsSync("/tmp/unexpected-credentials"));
  console.log("Rejected out-of-case files and snapshots. REA received no credentials.");
} finally {
  await client.close();
}
