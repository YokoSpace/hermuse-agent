#!/bin/sh
set -eu

hermes_home=${HERMES_HOME:-/opt/data}
plugins="$hermes_home/plugins"
destination="$plugins/hermuse"
source=${HERMUSE_PLUGIN_SOURCE:-/opt/hermuse-plugin}
state="$hermes_home/.hermuse-compose-bootstrap-v1"
pending="$hermes_home/.hermuse-compose-bootstrap-pending"
lock="$hermes_home/.hermuse-compose-bootstrap-lock"
mode=${1:-init}
temporary=

valid_plugin() {
  [ -d "$1" ] && [ -f "$1/plugin.yaml" ] &&
    grep -Eq '^name:[[:space:]]*hermuse([[:space:]#]|$)' "$1/plugin.yaml"
}

cleanup() {
  if [ -n "$temporary" ] && [ -d "$temporary" ]; then
    rm -rf -- "$temporary"
  fi
  rmdir "$lock" 2>/dev/null || true
}

mkdir -p "$hermes_home"
if ! mkdir "$lock" 2>/dev/null; then
  echo "Hermuse plugin bootstrap is already running or left a lock at $lock." >&2
  exit 1
fi
trap cleanup EXIT HUP INT TERM
mkdir -p "$plugins"

if [ "$mode" = "--update" ]; then
  if ! valid_plugin "$source" || ! valid_plugin "$destination"; then
    echo "Update requires an existing Hermuse plugin and a valid source." >&2
    exit 1
  fi
  backup_root="$hermes_home/backups/plugins"
  mkdir -p "$backup_root"
  backup="$backup_root/hermuse-$(date -u +%Y%m%dT%H%M%SZ)-$$"
  cp -a "$destination" "$backup"
  temporary=$(mktemp -d "$plugins/.hermuse-update.XXXXXX")
  cp -a "$source"/. "$temporary"/
  old="$plugins/.hermuse-old.$$"
  mv "$destination" "$old"
  if mv "$temporary" "$destination"; then
    temporary=
    rm -rf -- "$old"
  else
    mv "$old" "$destination"
    echo "Plugin update failed; previous plugin restored. Backup: $backup" >&2
    exit 1
  fi
  echo "Updated Hermuse plugin; previous code saved at $backup. Data/config were not changed."
  exit 0
fi

if [ "$mode" != "init" ] || ! valid_plugin "$source"; then
  echo "Usage: $0 [--update]; source must contain plugin.yaml with name: hermuse." >&2
  exit 2
fi

if [ -f "$state" ]; then
  exit 0
fi

if [ ! -e "$pending" ] && [ -e "$destination" ]; then
  if ! valid_plugin "$destination"; then
    echo "Refusing to replace the existing plugin path: $destination" >&2
    exit 1
  fi
  printf '%s\n' 'preserved-existing-hermuse' > "$state"
  echo "Existing Hermuse plugin/data preserved; no config or jobs changed."
  exit 0
fi

if [ ! -e "$destination" ]; then
  : > "$pending"
  temporary=$(mktemp -d "$plugins/.hermuse-install.XXXXXX")
  cp -a "$source"/. "$temporary"/
  mv "$temporary" "$destination"
  temporary=
fi

if ! valid_plugin "$destination"; then
  echo "The pending plugin installation is incomplete; refusing to modify config." >&2
  exit 1
fi

hermes plugins enable hermuse
hermes hermuse enable
printf '%s\n' 'installed-and-enabled' > "$state.tmp.$$"
mv "$state.tmp.$$" "$state"
rm -f "$pending"
echo "Installed and enabled Hermuse plugin and jobs."
