#!/usr/bin/env bats
#
# Behaviour tests for the agent-sandbox wrapper. A fake `container` command
# records every call, so no real VM is started. Each test gets its own HOME.

setup() {
  ROOT="$(cd "$BATS_TEST_TMPDIR" && pwd -P)"
  export HOME="$ROOT/home"
  STATE="$HOME/.config/agent-sandbox"
  mkdir -p "$HOME/code/proj" "$HOME/.claude" "$ROOT/bin"

  export FAKE_LOG="$ROOT/container.log"
  cat >"$ROOT/bin/container" <<'EOF'
#!/bin/sh
# Fake Apple `container`: log each call on one line, report success.
printf '%s\n' "$*" >>"$FAKE_LOG"
case "$1 $2" in
  "image inspect") [ -z "${FAKE_NO_IMAGE:-}" ] ;;
esac
EOF
  chmod +x "$ROOT/bin/container"
  export PATH="$ROOT/bin:$PATH"

  unset AGENT_SANDBOX_IMAGE AGENT_SANDBOX_PROJECTS_ROOT AGENT_SANDBOX_STATE \
    AGENT_SANDBOX_INHERIT AGENT_SANDBOX_CLAUDE_CONFIG AGENT_SANDBOX_PI_CONFIG \
    AGENT_SANDBOX_CLAUDE_INHERIT AGENT_SANDBOX_PI_INHERIT
  SANDBOX="$BATS_TEST_DIRNAME/../agent-sandbox"
}

run_log() { grep '^run ' "$FAKE_LOG"; }

# Fail if the `container run` call contains TEXT. (A bare `! cmd` does not
# fail a Bats test, so negative checks go through this helper.)
refute_run_has() {
  if [ -e "$FAKE_LOG" ] && grep '^run ' "$FAKE_LOG" | grep -qF -- "$1"; then
    echo "unexpected in container run: $1" >&2
    return 1
  fi
}

# --- Which directory may be mounted --------------------------------------

@test "mounts a project under an allowed root at /work" {
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  run_log | grep -F -- "--mount type=bind,source=$HOME/code/proj,target=/work "
}

@test "passes extra arguments through to the agent" {
  cd "$HOME/code/proj"
  run "$SANDBOX" claude --help
  [ "$status" -eq 0 ]
  run_log | grep -E -- ' claude --help$'
}

@test "refuses a directory outside the allowed roots" {
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"
  run "$SANDBOX" claude
  [ "$status" -ne 0 ]
  [[ "$output" == *"not under an allowed projects root"* ]]
  refute_run_has 'run'
}

@test "refuses a sibling that only shares the root's name prefix" {
  mkdir -p "$HOME/code-other/x"
  cd "$HOME/code-other/x"
  run "$SANDBOX" claude
  [ "$status" -ne 0 ]
}

@test "refuses the home directory even when it is an allowed root" {
  cd "$HOME"
  AGENT_SANDBOX_PROJECTS_ROOT="$HOME" run "$SANDBOX" claude
  [ "$status" -ne 0 ]
  [[ "$output" == *"home directory"* ]]
}

@test "refuses a parent of the home directory" {
  cd "$ROOT"
  AGENT_SANDBOX_PROJECTS_ROOT="$ROOT" run "$SANDBOX" claude
  [ "$status" -ne 0 ]
  [[ "$output" == *"home directory"* ]]
}

@test "ignores empty and relative roots" {
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"
  for roots in ':' '.' 'elsewhere' "$HOME/code::."; do
    AGENT_SANDBOX_PROJECTS_ROOT="$roots" run "$SANDBOX" claude
    [ "$status" -ne 0 ]
  done
}

@test "refuses the filesystem root" {
  cd /
  AGENT_SANDBOX_PROJECTS_ROOT=/ run "$SANDBOX" claude
  [ "$status" -ne 0 ]
}

@test "accepts a project when the allowed root is a symlink" {
  ln -s "$HOME/code" "$ROOT/code-link"
  cd "$HOME/code/proj"
  AGENT_SANDBOX_PROJECTS_ROOT="$ROOT/code-link" run "$SANDBOX" claude
  [ "$status" -eq 0 ]
}

@test "refuses a project path with a comma (it would break the mount spec)" {
  mkdir -p "$HOME/code/a,readonly=false"
  cd "$HOME/code/a,readonly=false"
  run "$SANDBOX" claude
  [ "$status" -ne 0 ]
  [[ "$output" == *"comma"* ]]
}

# --- Inherited host config -----------------------------------------------

@test "mounts inherited directories read-only" {
  mkdir -p "$HOME/.claude/skills"
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  run_log | grep -F -- "--mount type=bind,source=$HOME/.claude/skills,target=/home/agent/.claude/skills,readonly "
}

@test "stages inherited files in a read-only mount, not in the writable state dir" {
  echo '{"from":"host"}' >"$HOME/.claude/settings.json"
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  [ "$(cat "$STATE/inherit/claude/settings.json")" = '{"from":"host"}' ]
  run_log | grep -F -- "--mount type=bind,source=$STATE/inherit,target=/home/agent/.inherit,readonly "
}

@test "a symlink planted in the state dir cannot make the host overwrite files" {
  echo '{"from":"host"}' >"$HOME/.claude/settings.json"
  echo 'precious' >"$HOME/.zshrc"
  mkdir -p "$STATE/claude"
  ln -s "$HOME/.zshrc" "$STATE/claude/settings.json"
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.zshrc")" = 'precious' ]
}

@test "does not inherit items that are not on the list" {
  echo 'secret' >"$HOME/.claude/.credentials.json"
  mkdir -p "$HOME/.claude/projects"
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  [ ! -e "$STATE/inherit/claude/.credentials.json" ]
  refute_run_has '.credentials.json'
  refute_run_has "$HOME/.claude/projects"
}

@test "does not expand glob characters in the inherit list" {
  echo 'secret' >"$HOME/.claude/secret"
  touch "$HOME/code/proj/secret"
  cd "$HOME/code/proj"
  AGENT_SANDBOX_CLAUDE_INHERIT='*' run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  [ ! -e "$STATE/inherit/claude/secret" ]
}

@test "rejects inherit names that point outside the config dir" {
  mkdir -p "$HOME/.ssh"
  cd "$HOME/code/proj"
  for bad in '../.ssh' '..' '.' 'a/b' '/etc'; do
    AGENT_SANDBOX_CLAUDE_INHERIT="skills $bad" run "$SANDBOX" claude
    [ "$status" -ne 0 ]
    [[ "$output" == *"invalid inherit item"* ]]
  done
}

@test "an empty inherit list is fine" {
  cd "$HOME/code/proj"
  AGENT_SANDBOX_CLAUDE_INHERIT=' ' AGENT_SANDBOX_PI_INHERIT='' run "$SANDBOX" claude
  [ "$status" -eq 0 ]
}

@test "AGENT_SANDBOX_INHERIT=0 inherits nothing" {
  mkdir -p "$HOME/.claude/skills"
  echo '{}' >"$HOME/.claude/settings.json"
  cd "$HOME/code/proj"
  AGENT_SANDBOX_INHERIT=0 run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  refute_run_has "$HOME/.claude/skills"
  [ ! -e "$STATE/inherit/claude/settings.json" ]
}

@test "a file removed from the host is no longer staged" {
  echo '{}' >"$HOME/.claude/settings.json"
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  rm "$HOME/.claude/settings.json"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  [ ! -e "$STATE/inherit/claude/settings.json" ]
}

# --- State dir, image and build ------------------------------------------

@test "keeps the state dir private to the user" {
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  [ -n "$(find "$STATE" -maxdepth 0 -perm 700)" ]
}

@test "loads the env file when present" {
  mkdir -p "$STATE"
  echo 'GH_TOKEN=x' >"$STATE/env"
  cd "$HOME/code/proj"
  run "$SANDBOX" claude
  [ "$status" -eq 0 ]
  run_log | grep -F -- "--env-file $STATE/env "
}

@test "reports a missing image" {
  cd "$HOME/code/proj"
  FAKE_NO_IMAGE=1 run "$SANDBOX" claude
  [ "$status" -ne 0 ]
  [[ "$output" == *"not found"* ]]
}

@test "does not mistake a similarly named image for ours" {
  cd "$HOME/code/proj"
  FAKE_NO_IMAGE=1 AGENT_SANDBOX_IMAGE=agent run "$SANDBOX" claude
  [ "$status" -ne 0 ]
}

@test "build passes the host user and group ids" {
  [ -d /Library/Apple/usr/libexec/oah ] || skip "Rosetta check only passes on a Mac"
  run "$SANDBOX" build
  [ "$status" -eq 0 ]
  grep -F -- "--build-arg UID=$(id -u) --build-arg GID=$(id -g)" "$FAKE_LOG"
}

@test "unknown command fails with a hint" {
  run "$SANDBOX" nope
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown command"* ]]
}
