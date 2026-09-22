# Standard task runner for the agent-sandbox repo.
# Run `just` with no arguments to list the available recipes.
#
# Daily agent use does NOT go through here: run `agent-sandbox claude` / `pi`
# from inside your project. These recipes are for building and maintaining
# this repo from its own directory.

# List the available recipes.
default:
    @just --list

# One-time setup: build the image, create the state dir, link onto PATH.
install:
    ./install.sh

# Build the sandbox image.
build:
    ./agent-sandbox build

# Rebuild from scratch, pulling the latest agent versions.
update:
    ./agent-sandbox update

# Show the current configuration and health checks.
doctor:
    ./agent-sandbox doctor

# Lint the shell scripts (requires shellcheck).
lint:
    shellcheck install.sh agent-sandbox entrypoint.sh tests/agent-sandbox.bats

# Run the wrapper tests (requires bats; no container system needed).
test:
    bats tests
