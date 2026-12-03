#!/bin/bash
# Run a command in the web container and show errors without the long gem backtrace.
cd "$(dirname "$0")/.."
docker compose run --rm -T web "$@" 2>&1 | grep -vE "^\s+from /(bundle|usr/local)/|Container mor-next|^\s*$" | head -${LINES_SHOWN:-40}
