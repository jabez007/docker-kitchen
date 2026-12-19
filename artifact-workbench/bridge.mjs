// Use the same MCP SDK as the pinned REA distribution.
import { randomUUID } from "node:crypto";
import { createRequire } from "node:module";
import config from "./opencode.json" with { type: "json" };

const require = createRequire("/usr/local/lib/node_modules/rea-agents/package.json");
const { Client } = require("@modelcontextprotocol/client");
const { StdioClientTransport } = require("@modelcontextprotocol/client/stdio");
const { Server } = require("@modelcontextprotocol/server");
const { StdioServerTransport } = require("@modelcontextprotocol/server/stdio");

const readResult = {
  name: "read_result",
  description: "Read a numbered page of a large result from this session. Pages start at 1.",
  inputSchema: {
    type: "object",
    properties: { result_id: { type: "string" }, page: { type: "integer", minimum: 1 } },
    required: ["result_id", "page"],
    additionalProperties: false,
  },
};

// Keep the four most recent large results in memory. Never accept a filename
// from the caller or expose the rest of the OpenCode state directory.
const results = new Map();

function reply(text, isError = false) {
  return { content: [{ type: "text", text }], isError };
}

function readPage({ result_id, page }) {
  const parts = results.get(result_id);
  if (!parts || !Number.isSafeInteger(page) || page < 1 || page > parts.length) {
    return reply("Unknown result or page. Repeat the original request if it expired.", true);
  }
  return reply(JSON.stringify({ result_id, page, pages: parts.length, text: parts[page - 1] }));
}

function pageResult(result) {
  const text = result.content.map(part => part.text).join("\n");
  if (text.length <= 4096) return result;
  if (Buffer.byteLength(text) > 32 * 1024 * 1024) {
    return reply("Result exceeds 32 MiB. Request less detail.", true);
  }
  const result_id = randomUUID();
  if (results.size === 4) results.delete(results.keys().next().value);
  // Use Unicode code points so a page never splits a surrogate pair.
  results.set(result_id, text.match(/.{1,4096}/gsu));
  return readPage({ result_id, page: 1 });
}

const identity = { name: "artifact-workbench", version: "1" };
const client = new Client(identity);
await client.connect(new StdioClientTransport({
  command: "rea", args: ["mcp"], env: process.env,
}));
const catalog = await client.listTools();
const tools = catalog.tools
  .filter(tool => config.permission["rea_" + tool.name] === "allow")
  // Large calls return a page instead of the upstream structured result.
  .map(({ name, description, inputSchema }) => ({ name, description, inputSchema }));

const server = new Server(identity, { capabilities: { tools: {} } });
server.setRequestHandler("tools/list", async () => ({ tools: [...tools, readResult] }));
server.setRequestHandler("tools/call", async (request, context) => {
  const { name, arguments: args = {} } = request.params;
  if (name === readResult.name) return readPage(args);
  if (!tools.some(tool => tool.name === name)) return reply("Tool unavailable.", true);
  const result = await client.callTool({ name, arguments: args }, {
    signal: context.signal, timeout: 120000,
  });
  return pageResult(result);
});
server.onclose = () => client.close();
await server.connect(new StdioServerTransport());
