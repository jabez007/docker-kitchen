// Use the same MCP SDK as the pinned REA distribution.
import { randomUUID } from "node:crypto";
import { realpathSync, statSync } from "node:fs";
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

// Hide snapshot, overwrite and alternate document inputs. The same set of
// fields controls both the advertised schema and every incoming request.
const fields = new Map([
  ["open_binary", ["path", "provider_id"]],
  ["close_binary", []],
  ["list_names", ["address", "detail"]],
  ["list_procedures", ["detail"]],
  ["find_xrefs_to_name", ["name"]],
  ["inspect_native_exports", ["path", "detail"]],
  ["inspect_pe_imports", ["path", "max_dlls", "max_functions"]],
]);

function caseTool({ name, description, inputSchema }) {
  const properties = Object.fromEntries(
    Object.entries(inputSchema.properties).filter(([key]) => fields.get(name).includes(key)),
  );
  if (name === "open_binary") properties.provider_id = { type: "string", enum: ["ghidra"] };
  const schema = { type: "object", properties, additionalProperties: false };
  if (inputSchema.required) schema.required = inputSchema.required;
  return { name, description, inputSchema: schema };
}

function isCaseFile(path) {
  if (typeof path !== "string" || !path.startsWith("/case/input/")) return false;
  try {
    // Require a canonical path so a symlink cannot redirect a tool call.
    return realpathSync.native(path) === path && statSync(path).isFile();
  } catch {
    return false;
  }
}

function accepts(tool, args) {
  const { properties } = tool.inputSchema;
  if (Object.keys(args).some(key => !Object.hasOwn(properties, key))) return false;
  if (Object.hasOwn(properties, "path") && !isCaseFile(args.path)) return false;
  return !Object.hasOwn(args, "provider_id") || args.provider_id === "ghidra";
}

const identity = { name: "artifact-workbench", version: "1" };
const client = new Client(identity);
const { GHIDRA_INSTALL_DIR, JAVA_HOME, REA_GHIDRA_CHECKPOINT_DIR, REA_MCP_TOOL_FAMILIES } = process.env;
await client.connect(new StdioClientTransport({
  command: "rea", args: ["mcp"],
  env: { GHIDRA_INSTALL_DIR, JAVA_HOME, REA_GHIDRA_CHECKPOINT_DIR, REA_MCP_TOOL_FAMILIES },
}));
const catalog = await client.listTools();
const tools = catalog.tools
  .filter(({ name }) => fields.has(name) && config.permission["rea_" + name] === "allow")
  .map(caseTool);

const server = new Server(identity, { capabilities: { tools: {} } });
server.setRequestHandler("tools/list", async () => ({ tools: [...tools, readResult] }));
server.setRequestHandler("tools/call", async (request, context) => {
  const { name, arguments: args = {} } = request.params;
  if (name === readResult.name) return readPage(args);
  const tool = tools.find(tool => tool.name === name);
  if (!tool || !accepts(tool, args)) {
    return reply("Case policy requires an allowed tool and regular files under /case/input/. Snapshots are disabled.", true);
  }
  if (name === "open_binary") args.provider_id = "ghidra";
  const result = await client.callTool({ name, arguments: args }, {
    signal: context.signal, timeout: 120000,
  });
  return pageResult(result);
});
server.onclose = () => client.close();
await server.connect(new StdioServerTransport());
