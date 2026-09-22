#!/bin/sh
#
# Image entrypoint. The wrapper stages inherited single files (settings.json,
# CLAUDE.md, ...) in ~/.inherit/<agent>, which is mounted read-only. Copy them
# into each agent's config dir, then run the requested command.
#
# The copy runs here, inside the sandbox, so it can only write inside the
# sandbox. Files are replaced, not written through, so a symlink left in the
# config dir by an earlier session is removed instead of followed.
set -eu

for agent in claude pi; do
  src="/home/agent/.inherit/$agent"
  if [ -d "$src" ]; then
    # Copy the files only: the config dir itself is a mount, and changing its
    # attributes is not allowed.
    find "$src" -mindepth 1 -maxdepth 1 -type f \
      -exec cp --remove-destination -t "/home/agent/.$agent" {} +
  fi
done

exec "$@"
