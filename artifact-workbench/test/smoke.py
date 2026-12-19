"""Drive the shipped OpenCode policy and REA connection with a loopback model."""

import errno
import json
import os
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

FIXTURE = Path("/case/input/fixture")
FINDING = Path("/case/findings/fixture.md")
EXPECTED_REA_TOOLS = {
    "rea_close_binary",
    "rea_find_xrefs_to_name",
    "rea_inspect_native_exports",
    "rea_inspect_pe_imports",
    "rea_list_names",
    "rea_list_procedures",
    "rea_open_binary",
    "rea_read_result",
}


def next_page(message):
    if message["role"] != "tool" or not isinstance(message["content"], str):
        return None
    try:
        result = json.loads(message["content"])
    except json.JSONDecodeError:
        return None
    if isinstance(result, dict) and "result_id" in result and result["page"] < result["pages"]:
        return "rea_read_result", {"result_id": result["result_id"], "page": result["page"] + 1}
    return None


class FixtureModel(BaseHTTPRequestHandler):
    def do_POST(self):
        request = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        names = {tool["function"]["name"] for tool in request.get("tools", [])}
        call = None
        if names:
            self.server.offered_tools.append(names)
            call = next_page(request["messages"][-1]) or next(self.server.steps, None)

        if call:
            step = len(self.server.offered_tools)
            name, arguments = call
            delta = {"tool_calls": [{"index": 0, "id": f"call_{step}", "type": "function",
                                     "function": {"name": name, "arguments": json.dumps(arguments)}}]}
            reason = "tool_calls"
        else:
            delta, reason = {"content": "Synthetic artifact reviewed"}, "stop"

        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for choice in ({"delta": {"role": "assistant", **delta}, "finish_reason": None},
                       {"delta": {}, "finish_reason": reason}):
            response = {"id": "fixture", "model": "fixture", "object": "chat.completion.chunk",
                        "choices": [{"index": 0, **choice}]}
            self.wfile.write(f"data: {json.dumps(response)}\n\n".encode())
        self.wfile.write(b"data: [DONE]\n\n")


def main():
    assert os.getuid() != 0
    try:
        FIXTURE.open("ab").close()
    except OSError as exc:
        assert exc.errno == errno.EROFS, exc
    else:
        raise AssertionError("Fixture mount is writable")

    with ThreadingHTTPServer(("127.0.0.1", 0), FixtureModel) as server:
        server.offered_tools = []
        server.steps = iter([
            ("rea_open_binary", {"path": str(FIXTURE), "provider_id": "ghidra"}),
            ("rea_find_xrefs_to_name", {"name": "workbench_product"}),
            ("rea_binary_session", {}),  # Excluded by the client policy.
            ("write", {"filePath": "/case/findings/nested/test.md", "content": "Denied"}),
            ("write", {"filePath": "/case/findings/report.txt", "content": "Denied"}),
            ("write", {"filePath": str(FINDING), "content": "Synthetic artifact findings\n"}),
        ])
        threading.Thread(target=server.serve_forever, daemon=True).start()
        model = {
            "enabled_providers": ["fixture"],
            "provider": {"fixture": {
                "npm": "@ai-sdk/openai-compatible",
                "options": {"baseURL": f"http://127.0.0.1:{server.server_port}/v1", "apiKey": "fixture"},
                "models": {"fixture": {"name": "Fixture", "limit": {"context": 65536, "output": 8192}}},
            }},
        }
        environment = {**os.environ, "OPENCODE_CONFIG_CONTENT": json.dumps(model),
                       "OPENCODE_DISABLE_MODELS_FETCH": "1"}
        command = ["opencode", "run", "--pure", "--format", "json", "--model", "fixture/fixture"]
        run = subprocess.run([*command, "Review the fixture and save the findings"], env=environment,
                             capture_output=True, text=True, timeout=150)
        assert run.returncode == 0, run.stderr + run.stdout
        assert len(server.offered_tools) >= 5, run.stdout
        for offered in server.offered_tools:
            assert {name for name in offered if name.startswith("rea_")} == EXPECTED_REA_TOOLS, offered
            assert offered.isdisjoint({"bash", "webfetch", "websearch"}), offered

        events = [json.loads(line) for line in run.stdout.splitlines() if line.strip()]
        successful = {event["part"]["tool"]: event["part"]["state"] for event in events
                      if event["type"] == "tool_use" and event["part"]["state"]["status"] == "completed"}
        assert "rea_binary_session" not in successful, successful
        assert "rea_open_binary" in successful, run.stdout
        assert "write" in successful, run.stdout
        reference = json.loads(successful["rea_find_xrefs_to_name"]["output"])
        if "result_id" in reference:
            pages = [reference] + [
                json.loads(event["part"]["state"]["output"]) for event in events
                if event["type"] == "tool_use" and event["part"]["tool"] == "rea_read_result"
            ]
            assert len(pages) == reference["pages"]
            reference = json.loads("".join(page["text"] for page in pages))
        assert reference["normalized_result"]["xrefs"], reference
        assert FINDING.read_text() == "Synthetic artifact findings\n"
        assert not (FINDING.parent / "nested/test.md").exists()
        assert not (FINDING.parent / "report.txt").exists()
        assert any(Path(os.environ["REA_GHIDRA_CHECKPOINT_DIR"]).iterdir())

        resumed = subprocess.run([*command, "--continue", "Continue the fixture review"], env=environment,
                                 capture_output=True, text=True, timeout=30)
        assert resumed.returncode == 0, resumed.stderr + resumed.stdout
        resumed_events = [json.loads(line) for line in resumed.stdout.splitlines() if line.strip()]
        assert resumed_events and resumed_events[0]["sessionID"] == events[0]["sessionID"], resumed.stdout

    print("OpenCode used the static REA tools, rejected an unlisted call, saved findings, and resumed the case.")


if __name__ == "__main__":
    main()
