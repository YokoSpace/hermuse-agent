#!/bin/sh
set -eu

script=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/bootstrap-hermes-plugin.sh
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT HUP INT TERM
mkdir -p "$root/source" "$root/bin"
printf 'name: hermuse\nversion: 0.5.0\n' > "$root/source/plugin.yaml"
cat > "$root/bin/hermes" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$HERMES_TEST_LOG"
EOF
chmod +x "$root/bin/hermes"
export PATH="$root/bin:$PATH"
export HERMES_HOME="$root/home"
export HERMUSE_PLUGIN_SOURCE="$root/source"
export HERMES_TEST_LOG="$root/commands"

sh "$script"
[ -f "$HERMES_HOME/plugins/hermuse/plugin.yaml" ]
[ "$(wc -l < "$HERMES_TEST_LOG")" -eq 2 ]
mkdir -p "$HERMES_HOME/hermuse"
printf 'user-data\n' > "$HERMES_HOME/hermuse/user-data.md"
sh "$script"
[ "$(wc -l < "$HERMES_TEST_LOG")" -eq 2 ]
[ "$(cat "$HERMES_HOME/hermuse/user-data.md")" = user-data ]

mkdir -p "$root/existing/plugins/hermuse" "$root/existing/hermuse"
cp "$root/source/plugin.yaml" "$root/existing/plugins/hermuse/plugin.yaml"
printf 'keep\n' > "$root/existing/hermuse/keep.md"
HERMES_HOME="$root/existing" HERMES_TEST_LOG="$root/existing-commands" sh "$script"
[ ! -e "$root/existing-commands" ]
[ "$(cat "$root/existing/hermuse/keep.md")" = keep ]

mkdir -p "$root/conflict/plugins/hermuse"
printf 'name: other\n' > "$root/conflict/plugins/hermuse/plugin.yaml"
if HERMES_HOME="$root/conflict" HERMES_TEST_LOG="$root/conflict-commands" sh "$script"; then
  echo 'conflicting plugin path was accepted' >&2
  exit 1
fi
[ ! -e "$root/conflict-commands" ]

mkdir -p "$root/update/plugins/hermuse" "$root/update/hermuse"
printf 'name: hermuse\nversion: 0.4.0\n' > "$root/update/plugins/hermuse/plugin.yaml"
printf 'keep\n' > "$root/update/hermuse/keep.md"
HERMES_HOME="$root/update" HERMES_TEST_LOG="$root/update-commands" sh "$script" --update
grep -Fq 'version: 0.5.0' "$root/update/plugins/hermuse/plugin.yaml"
grep -Fq 'version: 0.4.0' "$root/update/backups/plugins"/*/plugin.yaml
[ "$(cat "$root/update/hermuse/keep.md")" = keep ]
[ ! -e "$root/update-commands" ]

mkdir -p "$root/locked/home/.hermuse-compose-bootstrap-lock"
if HERMES_HOME="$root/locked/home" HERMES_TEST_LOG="$root/locked-commands" sh "$script"; then
  echo 'bootstrap accepted an existing lock' >&2
  exit 1
fi
[ -d "$root/locked/home/.hermuse-compose-bootstrap-lock" ]
[ ! -e "$root/locked-commands" ]

printf '%s\n' 'bootstrap tests passed'
