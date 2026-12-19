"""Exercise the real Compose entrypoint with a pseudo-terminal and no network."""

import os
import select
import subprocess
import time


def main():
    command = "stty rows 40 cols 125; docker compose run --rm workbench --model openai/gpt-4.1"
    with subprocess.Popen(
        ["script", "-qefc", command, "/dev/null"],
        env={**os.environ, "TERM": "xterm-256color"},
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
    ) as terminal:
        output = bytearray()
        deadline = time.monotonic() + 60
        try:
            while time.monotonic() < deadline:
                if not select.select([terminal.stdout], [], [], 1)[0]:
                    continue
                chunk = os.read(terminal.stdout.fileno(), 8192)
                if not chunk:
                    break
                output.extend(chunk)
                if b"GPT-4.1" in output and b"Ask anything" in output:
                    print("OpenCode rendered the interactive prompt and selected model.")
                    return
            raise AssertionError(output[-1500:].decode(errors="replace"))
        finally:
            if terminal.poll() is None:
                try:
                    terminal.communicate(b"\x03\x03", timeout=10)
                except subprocess.TimeoutExpired:
                    terminal.kill()


if __name__ == "__main__":
    main()
