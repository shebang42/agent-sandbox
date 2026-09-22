# Architecture

How `agent-sandbox` works. For install and daily use, see the
[README](../README.md).

## Goal

Run a terminal coding agent (Claude Code or Pi) so that it can read and write
one project directory and nothing else on the Mac. The agent is treated as
untrusted: it may try to read secrets or write outside its project.

The scope is **filesystem isolation**. Network egress is not restricted.

## Why Apple `container`

Apple's `container` runs each container in its own lightweight Linux VM. The
guest sees no host files except the paths that are bind-mounted into it. So
"the agent cannot see my home dir" is the default state, not something the
wrapper has to lock down.

```mermaid
flowchart LR
    subgraph host["macOS host (your account)"]
        home["~ home directory<br/>(keys, secrets, .claude.json, history)"]
        proj["~/code/myproject"]
        state["~/.config/agent-sandbox/{claude,pi}<br/>(logins, agent state)"]
        stage["~/.config/agent-sandbox/inherit<br/>(staged config files)"]
        hostcfg["~/.claude, ~/.pi<br/>(allowlisted items only)"]
    end

    subgraph vm["Lightweight VM (Apple container)"]
        agent["claude / pi"]
        work["/work"]
        cfg["~/.claude  ~/.pi"]
        inh["~/.inherit"]
    end

    proj -- "rw mount" --> work
    state -- "rw mount" --> cfg
    hostcfg -- "ro mount (directories)" --> cfg
    hostcfg -- "host copies files" --> stage
    stage -- "ro mount" --> inh
    inh -- "entrypoint copies files" --> cfg
    home -. "never mounted" .-x vm

    agent --> work
    agent --> cfg
    agent -- "https" --> net["api.anthropic.com,<br/>npm, PyPI, GitHub"]
```

## Components

| File               | Role                                                                 |
| ------------------ | -------------------------------------------------------------------- |
| `agent-sandbox`    | Host-side wrapper (Bash). Checks the project path, builds the mount list, starts the container. |
| `entrypoint.sh`    | Image entrypoint. Copies staged config files into place, then runs the command. |
| `Containerfile`    | The image: Debian + Node base, both agents, git, ripgrep, python3, uv. |
| `install.sh`       | One-time setup: build the image, link the wrapper onto `PATH`.       |
| `justfile`         | Repo tasks: install, build, update, doctor, lint, test.              |
| `tests/`           | Bats tests for the wrapper. They use a fake `container` command.     |
| `.containerignore` | Keeps the build context to the files the image needs.                |

## Mount layout

| Host path                                 | In the container               | Access    |
| ----------------------------------------- | ------------------------------ | --------- |
| current project directory                 | `/work`                        | rw        |
| `$STATE_DIR/claude`                       | `/home/agent/.claude`          | rw        |
| `$STATE_DIR/pi`                           | `/home/agent/.pi`              | rw        |
| `$STATE_DIR/inherit`                      | `/home/agent/.inherit`         | ro        |
| each allowlisted host config **directory** | `/home/agent/.<agent>/<item>` | ro        |
| `$STATE_DIR/env` (if present)             | environment variables          | read once |

`$STATE_DIR` defaults to `~/.config/agent-sandbox` and is kept at mode `700`.
`$STATE_DIR` itself is not mounted, so the env file is never visible as a file.

`CLAUDE_CONFIG_DIR=/home/agent/.claude` is set so that Claude Code keeps its
main config file (normally `~/.claude.json`, outside any mount) and its
credentials inside the persisted mount. Without it, every `--rm` run would
start with the onboarding screen.

## Run flow

```mermaid
sequenceDiagram
    participant U as You
    participant W as agent-sandbox (host)
    participant C as container CLI
    participant E as entrypoint (in VM)
    participant A as agent (in VM)

    U->>W: agent-sandbox claude [args]
    W->>C: system status / start, image inspect
    W->>W: resolve project path, check roots
    W->>W: stage allowlisted files in $STATE_DIR/inherit
    W->>C: exec container run --mount ... IMAGE claude [args]
    C->>E: start VM, run entrypoint
    E->>E: copy ~/.inherit/<agent>/* into ~/.<agent>
    E->>A: exec claude [args]
```

## Project path check

The wrapper mounts the current directory (`pwd -P`) only if all of these hold:

- It is not the home directory and not a parent of it (this also rules out `/`).
- It is inside one of the roots in `AGENT_SANDBOX_PROJECTS_ROOT`. Roots must be
  absolute; empty and relative entries are ignored, because they would resolve
  against the current directory and allow anything. Roots are resolved through
  symlinks before the compare, like the project path.
- The path has no comma, because a comma would end the `source=` value in the
  `--mount` spec and start a new mount option. All mounts go through one helper
  (`add_mount`) that enforces this.

## Inheriting host config

Some host config (skills, commands, `CLAUDE.md`, `settings.json`, ...) is useful
inside the box. The whole config dir is not safe to mount: it holds credentials,
`~/.claude.json` and session history. So the wrapper uses an **allowlist of item
names** (`AGENT_SANDBOX_CLAUDE_INHERIT`, `AGENT_SANDBOX_PI_INHERIT`).

- Names must be plain names inside the config dir. Names with `/`, `.` or `..`
  are rejected, so an item cannot point outside the config dir.
- Items that do not exist are skipped. Symlinks are resolved first, so dotfile
  repos work.
- **Directories** are bind-mounted read-only.
- **Files** cannot be bind-mounted (Apple `container` only mounts directories),
  so they are copied in two steps:
  1. The host copies them to `$STATE_DIR/inherit/<agent>`. This dir is cleared
     each run and is mounted **read-only** in the box.
  2. The image entrypoint copies them into `~/.<agent>`, replacing whatever is
     there.

### Why files are copied in two steps

The rule: **the host never writes into a directory the sandbox can write to.**

The agent can write to `~/.claude` in the box, which is `$STATE_DIR/claude` on
the host. If the host copied `settings.json` there, the agent could first
replace it with a symlink to, say, `~/.zshrc`. The host's `cp` follows the
symlink and overwrites a file outside the sandbox. An earlier version of the
wrapper did exactly this.

With the two-step copy, the host only writes to the staging dir, which the box
cannot change. The last copy runs inside the VM, where a symlink can only point
to paths inside the VM. The entrypoint also uses `cp --remove-destination`, so
a planted symlink is replaced, not followed.

## Image

- Base: `node:22-bookworm-slim`. Both agents are npm packages.
- The agent versions default to `latest`. The value is resolved when the layer
  is built, and the build cache keeps it until `agent-sandbox update` builds
  without cache. `DISABLE_AUTOUPDATER=1` stops the agents from updating
  themselves at run time.
- The image user `agent` gets the host user's UID and GID (`agent-sandbox build`
  passes `id -u` / `id -g`), so files written to `/work` stay owned by you.
- The entrypoint is `/usr/local/bin/agent-sandbox-entrypoint`, the default
  command is `bash`.

## Trust boundaries

| Input                               | Owner       | Handling                                           |
| ----------------------------------- | ----------- | -------------------------------------------------- |
| `AGENT_SANDBOX_*` variables         | you         | Checked for mistakes (roots, item names, commas).   |
| host config dirs (`~/.claude`, ...) | you         | Only allowlisted names are read.                    |
| `$STATE_DIR/{claude,pi}`            | **agent**   | The host never writes there and never follows links there. |
| `$STATE_DIR/inherit`                | host        | Read-only in the box.                               |
| project files, incl. `.git/`        | **agent**   | Not checked. See "What the sandbox does not protect against" in the README. |
| network                             | open        | Not restricted.                                     |

## Adding another agent

1. Add a `RUN npm install -g <package>` line in `Containerfile`.
2. Add a case for it in `main` in `agent-sandbox` (copy the `pi)` line).
3. If it keeps its config outside `~/.claude` or `~/.pi`: add a state dir in
   `ensure_state_dir`, and an `add_mount "$STATE_DIR/<name>" "$BOX_HOME/.<name>"`
   line in `run_agent`.
4. For host-config inheritance: add an `inherit_config` call with its own
   `*_HOST_CONFIG` / `*_INHERIT` settings next to the existing two, and add the
   agent name to the `for agent in ...` loop in `entrypoint.sh`.
5. Run `agent-sandbox build`.

## Testing

`just test` runs `tests/agent-sandbox.bats`. The tests run the real wrapper with
a fake `container` command on `PATH` that logs its arguments, and a throwaway
`$HOME`. They need no container system, so they also run on Linux or in CI.
`entrypoint.sh` and the image are checked by building the image and running
`agent-sandbox shell`.
