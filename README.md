# Coding-agent sandbox (Apple Containers)

Run **Claude Code** and **Pi** inside an Apple `container` so an agent can only
touch the project you point it at. Each container is its own lightweight VM.
Your home directory, SSH keys, browser profiles, and the rest of your machine
are never mounted, so the agent cannot see them. The one exception is a small,
opt-out allowlist of your config (skills, commands, instructions), see
[Inheriting your host config](#inheriting-your-host-config).

How it works inside: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Prerequisites

- Apple Silicon Mac on macOS 15 or later.
- The Apple `container` CLI:

  ```sh
  brew install container
  ```

- **Rosetta 2.** The image itself is arm64, but Apple's image *builder* VM
  starts with Rosetta enabled, so `agent-sandbox build` needs it:

  ```sh
  softwareupdate --install-rosetta --agree-to-license
  ```

- [`just`](https://github.com/casey/just), the task runner for this repo:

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

This runs `install.sh`. It builds the `agent-sandbox:latest` image (starting the
container system and creating the private state dir `~/.config/agent-sandbox`
if needed) and links the `agent-sandbox` command into `~/.local/bin`. If that
directory is not on your `PATH`, the installer prints the line to add to your
shell rc.

## Repo tasks

Run `just` with no arguments to list the recipes. They are for building and
maintaining this repo; daily agent use goes through `agent-sandbox` directly.

| Recipe         | What it does                                             |
| -------------- | -------------------------------------------------------- |
| `just install` | One-time setup (runs `install.sh`).                      |
| `just build`   | Build the `agent-sandbox:latest` image.                  |
| `just update`  | Rebuild from scratch, pulling the latest agent versions. |
| `just doctor`  | Show configuration and health checks.                    |
| `just lint`    | Lint the shell scripts (requires `shellcheck`).          |
| `just test`    | Run the wrapper tests (requires `bats`).                 |

## First run and login

You log in **once, inside the sandbox**. The login token and Claude Code's
onboarding state are stored in `~/.config/agent-sandbox/claude` on the host,
never in your real `~/.claude`.

```sh
cd ~/code/myproject
agent-sandbox claude
# inside Claude Code, run:  /login   then follow the browser flow
```

Pi logs in the same way (`/login` inside Pi), or with an API key (see
[Extra environment](#extra-environment-git-identity-api-keys)).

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

The current directory is mounted at `/work` with full read/write. That is all
the agent can see of your files, apart from its own state and the inherited
config. The wrapper refuses to mount your home directory or any parent of it.

To allow more project roots (absolute paths, colon-separated):

```sh
export AGENT_SANDBOX_PROJECTS_ROOT="$HOME/code:$HOME/dev:$HOME/src:$HOME/work"
```

## Inheriting your host config

By default each agent gets a small, fixed set of your host config, so your
skills, slash commands, and instructions work inside the box:

| Agent  | Host source (default) | Items inherited (if present)                                              |
| ------ | --------------------- | ------------------------------------------------------------------------ |
| Claude | `~/.claude`           | `skills` `commands` `agents` `rules` `CLAUDE.md` `settings.json` `statusline-command.sh` `output-styles` |
| Pi     | `~/.pi`               | `skills` `commands` `agents` `rules`                                      |

- It is an **allowlist of names**, never the whole config dir. Credentials,
  `~/.claude.json`, `projects/`, `sessions/` and `history.jsonl` are never
  brought in.
- **Your host copy is never changed.** Directories are mounted read-only. Files
  are copied in fresh on every run, so an edit inside the box is gone next time.
- Items that do not exist are skipped. Symlinks are followed, so dotfile repos
  work.
- Items must be plain names (`skills`, `CLAUDE.md`), not paths.

See what is picked up on your machine with `agent-sandbox doctor`. Tune it with
environment variables (all optional):

```sh
AGENT_SANDBOX_INHERIT=0                         # turn inheritance off (pure isolation)
AGENT_SANDBOX_CLAUDE_INHERIT="skills commands"  # inherit only these for Claude
AGENT_SANDBOX_PI_INHERIT="skills"               # inherit only these for Pi
AGENT_SANDBOX_CLAUDE_CONFIG="$HOME/.claude"     # where host config is read from
AGENT_SANDBOX_PI_CONFIG="$HOME/.pi"
```

**About `settings.json`.** It can point at things that exist only on your host:
hook scripts, a statusline command, absolute paths. `statusline-command.sh` is
inherited for that reason, and the image has `python3` for Python hooks. If a
hook runs a script from `~/.claude/hooks/`, add `hooks` to the list:
`AGENT_SANDBOX_CLAUDE_INHERIT="skills commands agents rules CLAUDE.md settings.json statusline-command.sh hooks"`.
If a host-specific hook still fails, drop `settings.json` from the list. MCP
servers and project trust live in `~/.claude.json`, which is not inherited.

## Extra environment (git identity, API keys)

Environment variables for the agent go in `~/.config/agent-sandbox/env`, outside
any repo. It is loaded on every run when present. The container cannot see your
host `~/.gitconfig`, so this is also where git gets an identity for commits made
inside the sandbox:

```sh
# ~/.config/agent-sandbox/env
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

Every value in this file is visible to the agent. Only add tokens you are fine
with the agent using, with the smallest scope you can. Your SSH keys are not
mounted, so git push over SSH does not work inside the box: push from the host,
or use a scoped `GH_TOKEN` with `gh`/HTTPS.

## What the sandbox does not protect against

The sandbox keeps the agent away from the rest of your machine while it runs.
It cannot make the files it writes in your project safe to use afterwards.
Treat changes from the agent like changes from an untrusted contributor:

- **Git hooks and git config.** The agent can write `.git/hooks/*` and
  `.git/config` in the project. Git on your host runs hooks on commit, and
  settings such as `core.fsmonitor`, `core.hooksPath` or `core.sshCommand` run
  commands on plain `git status` or `git push`. Check them before you use git
  on the host after a session:
  `ls .git/hooks | grep -v '\.sample$'` and `git config --local --list`.
- **Build and editor files.** `Makefile`, `package.json` scripts, `.envrc`,
  `.vscode/tasks.json` and similar files run on your host when you use them.
  Review the diff before you run them.
- **Network.** Outbound traffic is not restricted, so the agent can send
  anything it can read (the project, the env file) to the internet.

## Updating

The agents only change when you rebuild the image:

```sh
just update     # rebuild from scratch, pulling the latest agent versions
```

For fixed versions, set `CLAUDE_CODE_VERSION` / `PI_VERSION` at the top of
`Containerfile` and run `just build`.

## Troubleshooting

- **`Rosetta is not installed`** (a `VZErrorDomain` error when building) -
  install Rosetta (see [Prerequisites](#prerequisites)), then rebuild.
- **`image 'agent-sandbox:latest' not found`** - run `agent-sandbox build`.
- **`current directory is not under an allowed projects root`** - `cd` into a
  project under a root, or add a root (see [Daily use](#daily-use)).
- **`refusing to mount your home directory`** - run from a project directory,
  not from `~` or above it.
- **Claude shows the onboarding screen every run** - complete it once; it then
  persists (see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#mount-layout) for
  why). Ignore the "restore from backup" command Claude prints: it points at a
  path that is not persisted.
- **System not running** - the wrapper runs `container system start` for you.
  Inspect with `agent-sandbox doctor`.
- **Build is slow the first time** - it downloads the base image and packages
  once; later builds are cached.
- **Permission errors on project files** - rebuild with `agent-sandbox build`.
  It gives the image user your host user and group ids, so an image built by
  another user or on another machine may not match.
- **`invalid inherit item`** - an entry in an `*_INHERIT` list is not a plain
  name. Use `hooks`, not `hooks/pre.sh` or `../other`.
- **`cannot mount a path that contains a comma`** - Apple `container` uses
  commas to separate mount options. Rename the directory.

## Contributions

Contributions are welcome - pull requests are encouraged. Open an issue first to
discuss anything substantial, keep changes focused, and run `just lint` and
`just test` before opening a PR. To add another agent, see
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md#adding-another-agent).

## License

Released under the [MIT License](LICENSE).
