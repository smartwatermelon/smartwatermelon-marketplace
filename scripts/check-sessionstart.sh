#!/usr/bin/env bash
# Fail on a plugin SessionStart hook not on the allow-list.
# Usage: check-sessionstart.sh [plugins-root] [allow-list] [marketplace]
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
plugins_root="${1:-$root/plugins}"
allow_file="${2:-$root/scripts/sessionstart-allow.txt}"
market="${3:-$root/.claude-plugin/marketplace.json}"

bad=0
found=0
err() {
  echo "FAIL: $*" >&2
  bad=1
}

# jq prelude: classify a hooks config as "bad" (wrong shape), "true" (declares SessionStart) or "false".
PRELUDE='def ss: has("SessionStart") or ((.hooks | type) == "object" and (.hooks | has("SessionStart")));
  def classify:
    if type != "object" then "bad"
    elif has("hooks") and ((.hooks | type) != "object") and (has("SessionStart") | not) then "bad"
    else (ss | tostring) end;'
CLASSIFY="$PRELUDE classify"
# Split a "hooks" field (path, object, or array of either) into typed lines.
SPLIT="$PRELUDE"'
  (if type == "object" then .hooks else null end) | select(. != null)
  | (if type == "array" then .[] else . end)
  | if type == "string" then "P\t" + .
    elif type == "object" then "I\t" + classify
    else "B\t" + type end'

allowed() {
  local line
  [[ -f "$allow_file" ]] || return 1
  while IFS= read -r line; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [[ "$line" == "$1" ]] && return 0
  done <"$allow_file"
  return 1
}

# Report one classified config. Args: plugin, where, verdict.
verdict() {
  case "$3" in
    true)
      found=1
      if allowed "$1"; then
        echo "ok (allow-listed) $1: SessionStart in $2"
      else
        err "plugin $1: SessionStart hook in $2 (not on the allow-list)"
      fi
      ;;
    false) ;;
    *) err "plugin $1: $2 has an unexpected hooks shape" ;;
  esac
}

# Check a hooks file. Args: plugin, plugin-dir, relative path.
check_file() {
  local plugin="$1" dir="$2" rel="$3" f v
  if [[ "$rel" != ./* || "$rel" == *..* ]]; then
    err "plugin $plugin: hooks path '$rel' must start with ./ and stay inside the plugin"
    return
  fi
  f="$dir/${rel#./}"
  if [[ ! -f "$f" ]]; then
    err "plugin $plugin: hooks file '$rel' not found"
    return
  fi
  if ! v="$(jq -r "$CLASSIFY" "$f" 2>/dev/null)"; then
    err "plugin $plugin: $rel is not valid JSON"
    return
  fi
  verdict "$plugin" "$rel" "$v"
}

# Check a "hooks" field in a JSON document. Args: plugin, plugin-dir, doc-file, doc label.
check_field() {
  local plugin="$1" dir="$2" doc="$3" label="$4" lines kind val
  if ! lines="$(jq -r "$SPLIT" "$doc" 2>/dev/null)"; then
    err "plugin $plugin: $label is not valid JSON"
    return
  fi
  while IFS=$'\t' read -r kind val; do
    case "$kind" in
      P) check_file "$plugin" "$dir" "$val" ;;
      I) verdict "$plugin" "inline hooks in $label" "$val" ;;
      B) err "plugin $plugin: 'hooks' in $label has an unsupported entry of type $val" ;;
      *) ;;
    esac
  done <<<"$lines"
}

[[ -d "$plugins_root" ]] || {
  err "plugins root '$plugins_root' not found"
  exit 1
}

for dir in "$plugins_root"/*/; do
  [[ -d "$dir" ]] || continue
  dir="${dir%/}"
  plugin="$(basename "$dir")"
  [[ -f "$dir/hooks/hooks.json" ]] && check_file "$plugin" "$dir" "./hooks/hooks.json"
  [[ -f "$dir/.claude-plugin/plugin.json" ]] && check_field "$plugin" "$dir" "$dir/.claude-plugin/plugin.json" ".claude-plugin/plugin.json"
done

# Marketplace entries may carry hooks, or point at a source this check cannot read.
if [[ ! -f "$market" ]]; then
  err "marketplace file '$market' not found"
elif ! entries="$(jq -c '(if type == "object" and (.plugins | type) == "array" then .plugins[] else error("no plugins array") end)' "$market" 2>/dev/null)"; then
  err "marketplace file '$market' is not valid JSON with a plugins array"
else
  tmp="$(mktemp "${TMPDIR:-/tmp}/sessionstart-entry.XXXXXX")"
  trap 'rm -f "$tmp"' EXIT
  while IFS= read -r entry; do
    [[ -n "$entry" ]] || continue
    printf '%s\n' "$entry" >"$tmp"
    name="$(jq -r 'if type == "object" and (.name | type) == "string" then .name else "?" end' "$tmp")"
    src="$(jq -r 'if type == "object" and (.source | type) == "string" then .source else "" end' "$tmp")"
    dname="${src#./plugins/}"
    if [[ "$src" != ./plugins/* || "$dname" == */* || -z "$dname" || "$dname" == .* ]]; then
      err "marketplace entry $name: source '$src' is not ./plugins/<name>, so its hooks cannot be checked"
      continue
    fi
    check_field "$dname" "$plugins_root/$dname" "$tmp" "marketplace entry $name"
  done <<<"$entries"
fi

if [[ "$bad" -eq 0 ]]; then
  [[ "$found" -eq 1 ]] || echo "ok: no plugin declares a SessionStart hook"
fi
exit "$bad"
