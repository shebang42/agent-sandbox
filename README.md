# Coding-agent sandbox (Apple Containers)

Run **Claude Code** and **Pi** inside an Apple `container` so an agent can only
touch the project you point it at. Your home directory, SSH keys, browser
profiles, and the rest of your machine are never mounted, so they are invisible
to the agent. The one exception is a small, opt-out **allowlist of config**
(your skills, commands, instructions) mounted read-only - see
[Inheriting your host config](#inheriting-your-host-config).

## Why Apple `container` fits this well

Unlike Docker on a Mac, Apple's `container` runs **each container in its own
lightweight Linux VM**. The guest has no view of the host filesystem at all
except the paths you explicitly bind-mount. That makes "the agent must not see
my home dir" the default state rather than something you have to lock down.

```mermaid
flowchart LR
    subgraph host["macOS host (your account)"]
        home["~  home directory<br/>(keys, secrets, .claude.json, history)"]
        proj["~/code/myproject"]
        state["~/.config/agent-sandbox<br/>(persisted logins + config)"]
        inherit["~/.claude, ~/.pi<br/>allowlisted config<br/>(skills, commands, ...)"]
    end

    subgraph vm["Lightweight VM (Apple container)"]
        agent["claude / pi"]
        work["/work"]
        cfg["~/.claude  ~/.pi"]
    end

    proj -- "bind mount (rw)" --> work
    state -- "bind mount (rw)" --> cfg
    inherit -- "ro mount (dirs) / copy (files)" --> cfg
    home -. "never mounted" .-x vm

    agent --> work
    agent --> cfg
    agent -- "https" --> net["api.anthropic.com,<br/>npm, PyPI, GitHub"]
```

## Prerequisites

- Apple Silicon Mac on macOS 15 or later (this machine: macOS 26.5.1, arm64).
- The Apple `container` CLI:

  ```sh
  brew install container
  ```

- **Rosetta 2.** Apple's image *builder* runs in a Linux VM that is provisioned
  with Rosetta enabled (so it can also do `linux/amd64` cross-builds), so
  `agent-sandbox build` needs it even though the image itself is arm64-native:

  ```sh
  softwareupdate --install-rosetta --agree-to-license
  ```

  Rosetta is fully supported on macOS 26 and 27; Apple is winding it down only
  after that. Your sandbox is arm64 end-to-end, so it never relies on the x86
  translation being retired - only on this builder detail.

- [`just`](https://github.com/casey/just), the task runner used to build and
  maintain this repo:

  ```sh
  brew install just
  ```

The image bundles Node, the two agents, git, ripgrep, a system `python3`, and
`uv`, so nothing needs Node or Python on the host.

## Install

From this directory:

```sh
just install
```

This runs `install.sh`, which starts the container system, builds the
`agent-sandbox:latest` image, creates the persisted-state directory, and links
the `agent-sandbox` command into `~/.local/bin`. If that directory is not on
your `PATH`, the installer tells you the one line to add to your shell rc.

## Repo tasks

`just` is the single entry point for building and maintaining this repo. Run
`just` with no arguments to list the recipes:

| Recipe         | What it does                                             |
| -------------- | -------------------------------------------------------- |
| `just install` | One-time setup (runs `install.sh`).                      |
| `just build`   | Build the `agent-sandbox:latest` image.                  |
| `just update`  | Rebuild from scratch, pulling the latest agent versions. |
| `just doctor`  | Show configuration and health checks.                    |
| `just lint`    | Lint the shell scripts (requires `shellcheck`).          |

Daily agent use still goes through the `agent-sandbox` command directly: it runs
from inside whatever project you are working on, not from this repo.

## First run and login

You log in **once, inside the sandbox**. Your login token and Claude Code's
onboarding state are written to the persisted state directory on the host (the
wrapper points `CLAUDE_CONFIG_DIR` there), never to your real `~/.claude`.

```sh
cd ~/code/myproject
agent-sandbox claude
# inside Claude Code, run:  /login   then follow the browser flow
```

Pi authenticates the same way (`/login` inside Pi), or with an API key (see
[Extra environment](#extra-environment-git-identity-api-keys)).

After that first login, future runs start straight into the agent.

## Daily use

Run from inside any project under your projects root (default `~/code`,
`~/dev`, `~/src`):

```sh
cd ~/code/myproject
agent-sandbox claude          # Claude Code, scoped to this project
agent-sandbox pi              # Pi, scoped to this project
agent-sandbox claude --help   # extra args pass straight through to the agent
agent-sandbox shell           # a bash shell in the sandbox, for poking around
```

The current directory is mounted at `/work` and becomes the agent's working
directory. The agent has full read/write on the project (that is the point) and
nothing outside it.

## What the sandbox can and cannot see

| Path on host                          | Inside the container         | Access     |
| ------------------------------------- | ---------------------------- | ---------- |
| current project directory             | `/work`                      | read/write |
| `~/.config/agent-sandbox/claude`      | `~/.claude`                  | read/write |
| `~/.config/agent-sandbox/pi`          | `~/.pi`                      | read/write |
| `~/.config/agent-sandbox/env` (opt.)  | environment variables        | read       |
| inherited config items (opt., see below) | same path under `~/.claude` / `~/.pi` | read-only / copy |
| **everything else in your home**      | not mounted                  | none       |

The "inherited config items" row is an explicit **allowlist** (skills, commands,
etc.) - never your whole config dir. Directories are bind-mounted read-only;
single files are copied into the state dir (your host copy is never modified
either way). Secrets such as `~/.claude.json`, the on-disk credentials, and your
session/project history are never on that list, so they stay invisible. See
[Inheriting your host config](#inheriting-your-host-config).

Outbound HTTPS works (the agent needs `api.anthropic.com`, and projects need
npm / PyPI / GitHub). Network egress is intentionally **not** restricted, per
the chosen scope of "filesystem isolation only".

## Inheriting your host config

By default the sandbox brings a small, fixed set of **config** from your host
into each agent - so your skills, slash commands, and instructions are available
inside the box without copy-pasting. This is on by default and safe by
construction:

- It is an **allowlist of item names**, never the whole config dir. Only the
  named items are brought in; anything not listed (credentials, `~/.claude.json`,
  `projects/`, `sessions/`, `history.jsonl`) is never exposed.
- **Your host copy is never modified.** Directories are bind-mounted
  **read-only**. Single files (Apple `container` can only bind-mount
  directories, not files) are **copied** into the sandbox's persisted state dir
  instead - the copy is refreshed on every run, so even if an agent edits it
  inside the box, your real dotfile stays clean and wins next launch.
- Items are **resolved through symlinks** (so dotfiles repos work) and handled
  **only if they exist** - missing items are silently skipped.

Defaults:

| Agent  | Host source (default) | Items inherited (if present)                                              |
| ------ | --------------------- | ------------------------------------------------------------------------ |
| Claude | `~/.claude`           | `skills` `commands` `agents` `rules` `CLAUDE.md` `settings.json` `statusline-command.sh` `output-styles` |
| Pi     | `~/.pi`               | `skills` `commands` `agents` `rules`                                      |

See exactly what will be picked up on your machine:

```sh
agent-sandbox doctor      # shows "inherit config" and the resolved items per agent
```

Tune it with environment variables (all optional):

```sh
AGENT_SANDBOX_INHERIT=0                       # turn inheritance off (pure isolation)
AGENT_SANDBOX_CLAUDE_INHERIT="skills commands"  # inherit only these for Claude
AGENT_SANDBOX_PI_INHERIT="skills"               # inherit only these for Pi
AGENT_SANDBOX_CLAUDE_CONFIG="$HOME/.claude"     # change where host config is read from
AGENT_SANDBOX_PI_CONFIG="$HOME/.pi"
```

**One caveat - `settings.json`.** It is inherited by default, but it can
reference host-only things (hooks that call scripts on your machine, a
statusline command, MCP servers, absolute paths) that do not exist inside the
container. `statusline-command.sh` is inherited alongside it for that reason, and
the image ships a system `python3` so Python-based hooks have an interpreter. If
a hook also runs a **script** kept under `~/.claude/hooks/`, add `hooks` to the
inherit list so it comes along:
`AGENT_SANDBOX_CLAUDE_INHERIT="skills commands agents rules CLAUDE.md settings.json statusline-command.sh hooks"`.
If a host-specific hook or MCP entry still misbehaves, drop `settings.json` from
the list instead, e.g.
`AGENT_SANDBOX_CLAUDE_INHERIT="skills commands agents rules CLAUDE.md"`. MCP
servers and project trust live in `~/.claude.json`, which is **not** inherited,
so those do not carry over.

## Updating

The agents are pinned to the image, so they only change when you rebuild:

```sh
just update     # rebuild from scratch, pulling the latest agent versions
```

To pin exact versions instead of always taking the latest, edit the
`CLAUDE_CODE_VERSION` / `PI_VERSION` args at the top of `Containerfile` and run
`just build`.

## Extra environment (git identity, API keys)

Anything the agent needs as an environment variable goes in an **env file kept
outside any repo**: `~/.config/agent-sandbox/env`. It is loaded automatically
when present. Because the container has no access to your host `~/.gitconfig`,
this is also where you give git an identity for commits made inside the sandbox:

```sh
# ~/.config/agent-sandbox/env   (chmod 600)
GIT_AUTHOR_NAME=Paul
GIT_AUTHOR_EMAIL=anthropic.com@sudo-it.nl
GIT_COMMITTER_NAME=Paul
GIT_COMMITTER_EMAIL=anthropic.com@sudo-it.nl

# Optional: API key auth for Pi instead of /login
# ANTHROPIC_API_KEY=sk-ant-...

# Optional: let the agent use the GitHub CLI
# GH_TOKEN=ghp_...
```

```sh
chmod 600 ~/.config/agent-sandbox/env
```

Git **push** over SSH is intentionally not wired up: your SSH keys are not
mounted. Push from the host, or add a narrowly scoped `GH_TOKEN` above and use
`gh`/HTTPS from inside the sandbox.

## Adding another agent later

Both agents are npm packages installed in `Containerfile`. To add a third:

1. Add one `RUN npm install -g <package>` line in `Containerfile`.
2. Add a case for it in `agent-sandbox` (copy the `pi)` line in `main`).
3. `agent-sandbox build`.

If a future agent stores config somewhere other than `~/.claude` or `~/.pi`,
add a matching `-v "$STATE_DIR/<name>:/home/agent/<configdir>"` line in
`run_agent` so its login persists too. To give it host-config inheritance like
Claude and Pi, add an `add_inherit_mounts` call (with its own
`*_HOST_CONFIG` / `*_INHERIT` settings) next to the existing two.

## Troubleshooting

- **`Rosetta is not installed`** (a `VZErrorDomain` error when building) - the
  builder VM cannot start without Rosetta. Install it once:
  `softwareupdate --install-rosetta --agree-to-license`, then rebuild.
- **`image 'agent-sandbox:latest' not found`** - run `agent-sandbox build`.
- **`current directory is not under an allowed projects root`** - either `cd`
  into a project under `~/code`/`~/dev`/`~/src`, or extend the allowlist:
  `export AGENT_SANDBOX_PROJECTS_ROOT="$HOME/code:$HOME/dev:$HOME/src:$HOME/work"`.
- **Claude shows the setup/onboarding screen every run** (or "Claude
  configuration file not found at `/home/agent/.claude.json`") - Claude Code
  keeps its main config in `~/.claude.json`, a file in the home dir *outside*
  the persisted `~/.claude` mount, so with `--rm` it is lost each run. The
  wrapper sets `CLAUDE_CONFIG_DIR=/home/agent/.claude` so that file (and your
  credentials) live inside the persisted mount instead. Complete setup once;
  it then persists. Ignore the "restore from backup" command Claude prints - it
  points at the old, non-persisted path.
- **System not running** - `container system start` (the wrapper does this
  automatically). Inspect with `agent-sandbox doctor`.
- **Build is slow the first time** - it downloads the Node base image and the
  apt packages once; later builds are cached.
- **Permission errors on project files** - rebuild; the image's user is created
  with `UID=501 GID=20` to match this host. On a different machine, build with
  matching `--build-arg UID=.. --build-arg GID=..`.

## Contributions

Contributions are welcome - pull requests are encouraged. Open an issue first to
discuss anything substantial, keep changes focused, and run `just lint` before
opening a PR.

## License

Released under the [MIT License](LICENSE).

## Files in this directory

| File             | Purpose                                                      |
| ---------------- | ----------------------------------------------------------- |
| `Containerfile`  | The sandbox image (Node base, both agents, git, ripgrep, python3, uv).|
| `agent-sandbox`  | The wrapper CLI you run day to day.                          |
| `justfile`       | Task runner for building/maintaining this repo (`just`).     |
| `install.sh`     | One-time setup: build image, create state dir, link command.|
| `.containerignore`| Keeps the build context minimal.                           |
| `README.md`      | This guide.                                                 |
