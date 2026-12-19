"""Drive the shipped OpenCode policy and REA connection with a loopback model."""

import argparse
import errno
import json
import os
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

FIXTURE = Path("/case/input/fixture")
FINDING = Path("/case/findings/fixture.md")
SESSION = Path.home() / ".fixture-session"
INSTRUCTIONS = Path("/opt/artifact-workbench/case-instructions.md").read_text().strip()
EXPECTED_TOOLS = {
    "read",
    "write",
    "edit",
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
            system = [m["content"] for m in request["messages"] if m["role"] == "system"]
            self.server.instructions_seen.append(any(INSTRUCTIONS in text for text in system))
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


def check_mounts():
    assert os.getuid() == os.getgid() == 1000
    try:
        FIXTURE.open("ab").close()
    except OSError as exc:
        assert exc.errno == errno.EROFS, exc
    else:
        raise AssertionError("Fixture mount is writable")


def run_case(steps, resume):
    with ThreadingHTTPServer(("127.0.0.1", 0), FixtureModel) as server:
        server.offered_tools = []
        server.instructions_seen = []
        server.steps = iter(steps)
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
        command = ["workbench", "run", "--format", "json", "--model", "fixture/fixture"]
        if resume:
            command.append("--continue")
        run = subprocess.run(
            [*command, "Review the fixture and its findings"], env=environment,
            capture_output=True, text=True, timeout=240, check=False,
        )
        assert run.returncode == 0, run.stderr + run.stdout
        assert len(server.offered_tools) > len(steps), run.stdout
        for offered in server.offered_tools:
            assert offered == EXPECTED_TOOLS, offered
        assert INSTRUCTIONS and all(server.instructions_seen), "Missing case instructions"
        server.shutdown()
    events = [json.loads(line) for line in run.stdout.splitlines() if line.strip()]
    assert not any(event["type"] == "error" for event in events), run.stdout
    parts = [event["part"] for event in events if event["type"] == "tool_use"]
    return events[0]["sessionID"], parts


def check_reference(text, completed):
    reference = json.loads(text)
    if "result_id" in reference:
        pages = [reference] + [
            json.loads(part["state"]["output"]) for part in completed if part["tool"] == "rea_read_result"
        ]
        assert len(pages) == reference["pages"]
        reference = json.loads("".join(page["text"] for page in pages))
    assert reference["normalized_result"]["xrefs"], reference


def checkpoint():
    root = Path(os.environ["REA_GHIDRA_CHECKPOINT_DIR"])
    (manifest,) = root.glob("*/current.json")
    program = manifest.parent / json.loads(manifest.read_text())["source"]["file"]
    assert program.stat().st_size > 0
    return program.name


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--resume", action="store_true")
    resume = parser.parse_args().resume
    check_mounts()
    steps = [
        ("rea_open_binary", {"path": str(FIXTURE), "provider_id": "ghidra"}),
        ("rea_find_xrefs_to_name", {"name": "workbench_product"}),
    ]
    if resume:
        previous_session, previous_program = SESSION.read_text().splitlines()
        steps.append(("read", {"filePath": str(FINDING)}))
    else:
        steps.extend([
            ("rea_binary_session", {}),
            ("read", {"filePath": "/case/input/note.md"}),
            ("write", {"filePath": "/case/findings/nested/test.md", "content": "Denied"}),
            ("write", {"filePath": "/case/findings/report.txt", "content": "Denied"}),
            ("write", {"filePath": str(FINDING), "content": "Synthetic artifact findings\n"}),
        ])
    session, parts = run_case(steps, resume)
    completed = [part for part in parts if part["state"]["status"] == "completed"]
    outputs = {part["tool"]: part["state"]["output"] for part in completed}
    assert "rea_open_binary" in outputs
    check_reference(outputs["rea_find_xrefs_to_name"], completed)
    assert FINDING.read_text() == "Synthetic artifact findings\n"
    for path in (FINDING, Path.home() / ".local/share/opencode/opencode.db"):
        assert path.stat().st_mode & 0o077 == 0, path

    if resume:
        assert session == previous_session
        assert checkpoint() == previous_program
        assert "Synthetic artifact findings" in outputs["read"]
        print("Resumed the same session and reopened the saved analysis and report.")
    else:
        assert "rea_binary_session" not in outputs
        assert Path("/case/input/note.md").is_file()
        assert "read" not in outputs
        assert "write" in outputs
        assert not (FINDING.parent / "nested/test.md").exists()
        assert not (FINDING.parent / "report.txt").exists()
        SESSION.write_text(f"{session}\n{checkpoint()}\n")
        print("Verified case instructions, tool permissions, ELF analysis and private findings.")


if __name__ == "__main__":
    main()
