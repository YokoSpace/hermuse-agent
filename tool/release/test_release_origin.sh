#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/release.sh"

TEST_ORIGIN_URL=https://github.com/yokospace/hermuse-agent.git
git() {
  if [[ "$1" == remote && "$2" == get-url && "$3" == origin ]]; then
    printf '%s\n' "$TEST_ORIGIN_URL"
  else
    command git "$@"
  fi
}

check_origin

TEST_ORIGIN_URL=https://github.com/yokospace/not-hermuse-agent.git
if (check_origin) 2>/dev/null; then
  printf '%s\n' 'check_origin accepted a different repository' >&2
  exit 1
fi
