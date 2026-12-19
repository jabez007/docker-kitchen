# Artifact workbench

Use this workbench for static analysis of vetted ELF and PE binaries that you have permission to inspect. OpenCode, REA and Ghidra run in one Docker container. OpenCode sends requests to your chosen hosted model.

## Run a case

Use Docker Compose on Linux amd64. Run these commands from `artifact-workbench/` and choose a new case directory outside the checkout. The example assumes your user and group IDs are both 1000. On other systems, grant container UID 1000 read access to the input and write access to the two private output directories.

```sh
export WORKBENCH_CASE=/absolute/path/to/case
(
  umask 077
  mkdir -p "$WORKBENCH_CASE/input" "$WORKBENCH_CASE/findings" "$WORKBENCH_CASE/state"
)
docker compose build
```

Copy the binary into `input/` as a regular file. Keep the files in place until the session ends. The container mounts this directory read-only.

Export only the key you intend to use, one of `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, or `OPENROUTER_API_KEY`. Compose passes every configured key on this list to OpenCode. Select a model available to your provider account when you start OpenCode.

```sh
docker compose run --rm workbench --model openai/gpt-4.1
```

Give OpenCode the full path, such as `/case/input/sample`. Ask it to save a report directly under `/case/findings/` with a `.md` extension. Add `--continue` to the command to resume the last conversation for that case. Reopen the artifact to reuse Ghidra's cached analysis from `state/`.

## Tool access and data

[`opencode.json`](opencode.json) limits the model's file access to Markdown reports and lists the permitted analysis tools. [The MCP adapter](bridge.mjs) checks tool arguments, rejects symlinks and paths outside `/case/input/`, and disables caller-specified snapshots. It removes provider keys from the analysis process environment. These rules apply to the workbench session. Running REA directly skips the adapter.

The adapter pages large results in memory. It keeps the four most recent paged results while the connection is open and rejects results over 32 MiB. Repeat a query if its pages have expired. Request less detail if a result exceeds the limit.

Keep each case private. The `state/` directory holds the full OpenCode home, including conversation history, tool output, logs, settings, and Ghidra checkpoints. Use a new directory for each case and only resume state you trust. Restrict access to older files before reusing a case.

Use a dedicated provider key. OpenCode and REA share one container, and the hosted provider receives whatever analysis evidence OpenCode includes in a request.

For more separation from your workstation, copy the vetted files into a disposable Linux VM, install Docker and Compose in the VM, and run the same commands there. Keep the case directories inside the VM and copy out only the findings you want to retain.

## Update the image

1. Review the Temurin digest and [Ubuntu archive snapshot](https://snapshot.ubuntu.com/) together in the [Dockerfile](Dockerfile). Refresh both to pick up operating system fixes. The build checks the `ubuntu` user and group IDs.
2. When upgrading Node.js or Ghidra, verify the new release checksums and update the archive names and SHA-256 values together.
3. For OpenCode, REA or MCP SDK changes, edit the exact versions in [package.json](package.json). Regenerate `package-lock.json` with `npm install --package-lock-only --ignore-scripts --engine-strict` using the image's Node.js version. Review the lockfile changes. The build runs only OpenCode's installation script, with networking disabled.
4. Run `docker compose build` with `WORKBENCH_CASE` set. Follow the [offline workflow](../.github/workflows/build-artifact-workbench.yml) to check interactive startup, both fixture formats, access restrictions and session recovery. Use a disposable case for these tests.
