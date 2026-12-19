import assert from "node:assert/strict";
import { createRequire } from "node:module";

const require = createRequire("/usr/local/lib/node_modules/rea-agents/package.json");
const { Client } = require("@modelcontextprotocol/client");
const { StdioClientTransport } = require("@modelcontextprotocol/client/stdio");
const { command: [command, ...args], environment } = require(process.env.OPENCODE_CONFIG).mcp.rea;

const client = new Client({ name: "case-test", version: "1" });
await client.connect(new StdioClientTransport({ command, args, env: { ...process.env, ...environment } }));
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
} finally {
  await client.close();
}
