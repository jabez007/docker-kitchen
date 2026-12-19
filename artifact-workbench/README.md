# Artifact workbench

OpenCode and REA run in one Docker container. REA uses Ghidra for live static analysis of vetted ELF and PE binaries. OpenCode connects to REA locally and uses the network to reach the hosted model you choose.

## Run a case

Use Docker Compose on Linux amd64. Run these commands from `artifact-workbench/` and choose a case path outside the checkout.

```sh
export WORKBENCH_CASE=/absolute/path/to/case
umask 077
mkdir -p "$WORKBENCH_CASE/input" "$WORKBENCH_CASE/findings" "$WORKBENCH_CASE/state"
chmod 700 "$WORKBENCH_CASE" "$WORKBENCH_CASE"/input "$WORKBENCH_CASE"/findings "$WORKBENCH_CASE"/state
docker compose build
```

Put a binary you are authorized to inspect in `input/`. The container runs as UID and GID 1000, which need read access to `input/` and write access to `findings/` and `state/`.

Set `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, or `OPENROUTER_API_KEY` in your environment. Select a model available to your provider account when you start OpenCode.

```sh
docker compose run --rm workbench --model openai/gpt-4.1
```

Ask about a file under `/case/input/`. To keep the result, ask OpenCode to write a Markdown file under `/case/findings/`. Add `--continue` to the command to resume the last conversation for that case. Reopen the artifact in the new session to reuse Ghidra's cached analysis from `state/`.

## Tool access and data

`opencode.json` lists the REA tools that OpenCode can call. OpenCode enforces the list for the model session. REA itself still has a broader catalog if you start it directly. The case input mount is read-only, and the container runs as a regular user with no published ports.

Keep each case private. The `state/` directory holds the full OpenCode home, including conversation history, tool output, logs, settings, and Ghidra checkpoints. Use a new directory for each case and only resume state you trust. Restrict access to older files before reusing a case.

Use a dedicated provider key. OpenCode and REA share one container, and the hosted provider receives whatever analysis evidence OpenCode includes in a request.

For more separation from your workstation, copy the vetted files into a disposable Linux VM, install Docker and Compose in the VM, and run the same commands there. Keep the case directories inside the VM and copy out only the findings you want to retain.
