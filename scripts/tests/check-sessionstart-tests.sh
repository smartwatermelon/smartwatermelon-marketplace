#!/usr/bin/env bash
# Hermetic tests for check-sessionstart.sh: fixtures live in a temp dir only.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT="$HERE/../check-sessionstart.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/sessionstart-tests.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap '[[ "$T" == */sessionstart-tests.* ]] && rm -rf "$T"' EXIT
PASS=0
FAILN=0
N=0
OUT=""
RC=0

ok() { PASS=$((PASS + 1)); }
no() {
  FAILN=$((FAILN + 1))
  echo "FAIL: $1"
  echo "$OUT" | sed 's/^/    /'
}

# newcase: fresh fixture with one plugin "p". Sets C (case dir); P is the plugin dir.
newcase() {
  N=$((N + 1))
  C="$T/c$N"
  P="$C/plugins/p"
  mkdir -p "$P/.claude-plugin" "$P/hooks"
  echo '{"name":"p"}' >"$P/.claude-plugin/plugin.json"
  echo '{"plugins":[{"name":"p","source":"./plugins/p"}]}' >"$C/market.json"
  : >"$C/allow.txt"
}
run() {
  RC=0
  OUT="$(bash "$SCRIPT" "$C/plugins" "$C/allow.txt" "$C/market.json" 2>&1)" || RC=$?
}
passes() {
  run
  if [[ "$RC" -eq 0 ]]; then ok; else no "$1 (expected pass, rc=$RC)"; fi
}
fails() { # name, expected text in output
  run
  if [[ "$RC" -ne 0 && "$OUT" == *"$2"* ]]; then ok; else no "$1 (expected fail naming '$2', rc=$RC)"; fi
}

newcase
passes "no hooks"

newcase
echo '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"x"}]}]}}' >"$P/hooks/hooks.json"
passes "hooks.json with other events only"

newcase
echo '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"x"}]}]}}' >"$P/hooks/hooks.json"
fails "hooks.json SessionStart" "plugin p: SessionStart hook in ./hooks/hooks.json"

newcase
echo '{"hooks":{"SessionStart":[]}}' >"$P/hooks/hooks.json"
fails "empty SessionStart array still fails" "plugin p"

newcase
echo '{"SessionStart":[{"hooks":[]}]}' >"$P/hooks/hooks.json"
fails "unwrapped SessionStart in a file fails" "plugin p"

newcase
echo '{"hooks":{"SessionStart":[{"hooks":[]}]}}' >"$P/hooks/hooks.json"
printf '# allowed\np # trailing comment\n' >"$C/allow.txt"
passes "allow-listed plugin passes"

newcase
echo '{"hooks":{"SessionStart":[{"hooks":[]}]}}' >"$P/hooks/hooks.json"
printf '# p is only a comment\nother\n' >"$C/allow.txt"
fails "allow-list comment and other names do not allow" "plugin p"

newcase
echo '{"name":"p","hooks":{"SessionStart":[{"hooks":[]}]}}' >"$P/.claude-plugin/plugin.json"
fails "inline hooks in plugin.json" "inline hooks in .claude-plugin/plugin.json"

newcase
echo '{"name":"p","hooks":{"PostToolUse":[]}}' >"$P/.claude-plugin/plugin.json"
passes "inline hooks without SessionStart"

newcase
mkdir -p "$P/config"
echo '{"hooks":{"SessionStart":[{"hooks":[]}]}}' >"$P/config/h.json"
echo '{"name":"p","hooks":"./config/h.json"}' >"$P/.claude-plugin/plugin.json"
fails "hooks as a path" "plugin p: SessionStart hook in ./config/h.json"

newcase
mkdir -p "$P/config"
echo '{"hooks":{"Stop":[]}}' >"$P/config/h.json"
echo '{"name":"p","hooks":["./config/h.json",{"SessionStart":[{"hooks":[]}]}]}' >"$P/.claude-plugin/plugin.json"
fails "array mixing a path and an inline SessionStart" "inline hooks in"

newcase
echo '{"name":"p","hooks":["./config/missing.json"]}' >"$P/.claude-plugin/plugin.json"
fails "missing referenced file" "not found"

newcase
echo '{"name":"p","hooks":"../outside.json"}' >"$P/.claude-plugin/plugin.json"
fails "path escaping the plugin" "must start with ./"

newcase
echo '{"hooks": {' >"$P/hooks/hooks.json"
fails "invalid JSON in hooks.json" "not valid JSON"

newcase
echo '{"name":"p",' >"$P/.claude-plugin/plugin.json"
fails "invalid JSON in plugin.json" "not valid JSON"

newcase
echo '[1,2]' >"$P/hooks/hooks.json"
fails "hooks.json is an array" "unexpected hooks shape"

newcase
echo '{"hooks":"nope"}' >"$P/hooks/hooks.json"
fails "hooks wrapper is a string" "unexpected hooks shape"

newcase
echo '{"name":"p","hooks":42}' >"$P/.claude-plugin/plugin.json"
fails "hooks field is a number" "unsupported entry of type number"

newcase
echo '{"name":"p","hooks":[null,["./x.json"]]}' >"$P/.claude-plugin/plugin.json"
fails "odd array entries" "unsupported entry"

newcase
echo '[]' >"$P/.claude-plugin/plugin.json"
passes "plugin.json that is an array carries no hooks field"

newcase
echo '{"plugins":[{"name":"p","source":"./plugins/p","hooks":{"SessionStart":[{"hooks":[]}]}}]}' >"$C/market.json"
fails "marketplace entry inline hooks" "inline hooks in marketplace entry"

newcase
echo '{"plugins":[{"name":"p","source":{"source":"github","repo":"a/b"}}]}' >"$C/market.json"
fails "marketplace entry with a non-local source" "is not ./plugins/<name>"

newcase
echo '{"plugins":[{"name":"p","source":"../elsewhere"}]}' >"$C/market.json"
fails "marketplace entry escaping plugins/" "is not ./plugins/<name>"

newcase
echo 'not json' >"$C/market.json"
fails "invalid marketplace file" "marketplace file"

newcase
echo '{"plugins":[{"name":"p","source":"./other/p"}]}' >"$C/market.json"
fails "marketplace entry with a local source outside plugins/" "is not ./plugins/<name>"

newcase
mkdir -p "$C/plugins/q"
echo '{"plugins":[{"name":"p","source":"./plugins/q","hooks":{"SessionStart":[]}}]}' >"$C/market.json"
echo p >"$C/allow.txt"
fails "allow-list is keyed by directory, not entry name" "plugin q"

newcase
rm "$C/market.json"
fails "missing marketplace file" "not found"

newcase
mkdir -p "$C/plugins/q/hooks"
echo '{"hooks":{"SessionStart":[]}}' >"$C/plugins/q/hooks/hooks.json"
fails "one bad plugin among several names the bad one" "plugin q"

# The real tree has no SessionStart hook today.
RC=0
OUT="$(bash "$SCRIPT" 2>&1)" || RC=$?
if [[ "$RC" -eq 0 ]]; then ok; else no "real tree passes (rc=$RC)"; fi

echo "check-sessionstart tests: $PASS passed, $FAILN failed"
[[ "$FAILN" -eq 0 ]]
