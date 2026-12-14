#!/usr/bin/env bash
# Sync vendored superpowers skills from upstream. Dry run unless --apply. Pin and skills: plugins/superpowers/UPSTREAM.
set -euo pipefail

RM_BIN="${RM_BIN:-rm}"
MV_BIN="${MV_BIN:-mv}"
GIT_BIN="${GIT_BIN:-git}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)"
OUT=""
APPLY=0
LATEST=0
SKILLS=()

die() {
  echo "ERROR: $*" >&2
  exit 1
}

usage() {
  die "usage: sync-superpowers.sh <ref> [--upstream-dir DIR] [--out DIR] [--apply] [--repo-root DIR]
       sync-superpowers.sh --latest-tag [--upstream-dir DIR] [--out DIR] [--repo-root DIR]"
}

# Every delete or move goes through these two. Allowed: strictly under OUT, or
# with --apply the exact skill dirs listed in UPSTREAM.
allowed_path() {
  local p="$1" s
  [[ -n "$p" ]] || die "refusing empty path"
  [[ "$p" == /* && "$p" != "/" ]] || die "refusing path: $p"
  [[ "/$p/" != *"/../"* && "/$p/" != *"/./"* && "$p" != *//* ]] || die "refusing path with '..', '.' or '//': $p"
  if [[ -n "$OUT" && "$OUT" != "/" && "$p" == "$OUT"/?* ]]; then
    return 0
  fi
  if ((APPLY == 1)); then
    for s in "${SKILLS[@]}"; do
      [[ "$p" == "$ROOT/plugins/superpowers/skills/$s" ]] && return 0
    done
  fi
  die "refusing path outside the allowlist: $p"
}
safe_rm() {
  allowed_path "$1"
  "$RM_BIN" -rf -- "$1"
}
safe_mv() {
  allowed_path "$1"
  allowed_path "$2"
  "$MV_BIN" -- "$1" "$2"
}

read_key() { sed -n "s/^$1=//p" "$ROOT/plugins/superpowers/UPSTREAM" | head -n1; }

load_upstream_file() {
  [[ -f "$ROOT/plugins/superpowers/UPSTREAM" ]] || die "missing plugins/superpowers/UPSTREAM"
  UP_REPO="$(read_key repo)"
  UP_SHA="$(read_key sha)"
  [[ "$UP_REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "UPSTREAM: bad repo '$UP_REPO'"
  [[ "$UP_SHA" =~ ^[0-9a-f]{40}$ ]] || die "UPSTREAM: bad sha '$UP_SHA'"
  read -ra SKILLS <<<"$(read_key skills)"
  ((${#SKILLS[@]} > 0)) || die "UPSTREAM: no skills listed"
  local s
  for s in "${SKILLS[@]}"; do
    [[ "$s" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "UPSTREAM: bad skill name '$s'"
    [[ "$s" != "using-superpowers" && "$s" != "hooks" ]] || die "UPSTREAM: '$s' must never be vendored"
  done
}

in_skills() {
  local s
  for s in "${SKILLS[@]}"; do [[ "$s" == "$1" ]] && return 0; done
  return 1
}

list_files() { (cd "$1" && find "$2" -type f | LC_ALL=C sort); }

build_candidate() {
  local s
  mkdir -p "$CAND/skills"
  for s in "${SKILLS[@]}"; do
    [[ -d "$TREE/skills/$s" ]] || die "vendored skill '$s' not found upstream at $SHA"
    cp -R "$TREE/skills/$s" "$CAND/skills/$s"
  done
}

apply_patches() {
  local p
  shopt -s nullglob
  for p in "$ROOT"/plugins/superpowers/patches/*.patch; do
    if "$GIT_BIN" -C "$CAND" apply --check "$p" && "$GIT_BIN" -C "$CAND" apply "$p"; then
      PATCH_REPORT+=("applied: $(basename "$p")")
    else
      PATCH_REPORT+=("FAILED: $(basename "$p")")
      FAILED_PATCHES+=("$(basename "$p")")
    fi
  done
  shopt -u nullglob
  ((${#PATCH_REPORT[@]} > 0)) || die "no patches found in plugins/superpowers/patches; refusing to sync without them"
}

# Prints offending file:line lines; sets REF_FAIL=1 on any.
check_refs() {
  local file lineno match name
  while IFS=: read -r file lineno _; do
    echo "  $file:$lineno: mentions using-superpowers"
    REF_FAIL=1
  done < <(cd "$CAND" && grep -rnI 'using-superpowers' skills || true)
  while IFS=: read -r file lineno match; do
    name="${match#superpowers:}"
    if in_skills "$name"; then continue; fi
    if [[ "$name" == "writing-skills" && "$file" == "skills/test-driven-development/writing-good-tests.md" ]]; then
      echo "  $file:$lineno: known aside superpowers:writing-skills (allowed)"
      continue
    fi
    echo "  $file:$lineno: $match is outside the vendored set"
    REF_FAIL=1
  done < <(cd "$CAND" && grep -rnoI 'superpowers:[a-z][a-z0-9-]*' skills || true)
}

report_tree_diff() {
  local vend="$ROOT/plugins/superpowers/skills" s f
  local -a cur=() new=() added=() removed=() changed=()
  for s in "${SKILLS[@]}"; do
    [[ -d "$vend/$s" ]] && while IFS= read -r f; do cur+=("$f"); done < <(list_files "$vend" "$s")
    while IFS= read -r f; do new+=("$f"); done < <(list_files "$CAND/skills" "$s")
  done
  while IFS= read -r f; do added+=("$f"); done < <(comm -13 <(printf '%s\n' "${cur[@]:-}" | LC_ALL=C sort) <(printf '%s\n' "${new[@]:-}" | LC_ALL=C sort) | sed '/^$/d')
  while IFS= read -r f; do removed+=("$f"); done < <(comm -23 <(printf '%s\n' "${cur[@]:-}" | LC_ALL=C sort) <(printf '%s\n' "${new[@]:-}" | LC_ALL=C sort) | sed '/^$/d')
  for f in "${new[@]:-}"; do
    [[ -f "$vend/$f" ]] && ! cmp -s "$vend/$f" "$CAND/skills/$f" && changed+=("$f")
  done
  echo "Files versus current vendored tree: ${#added[@]} added, ${#changed[@]} changed, ${#removed[@]} removed"
  for f in "${added[@]:-}"; do [[ -n "$f" ]] && echo "  added:   $f"; done
  for f in "${changed[@]:-}"; do [[ -n "$f" ]] && echo "  changed: $f"; done
  for f in "${removed[@]:-}"; do [[ -n "$f" ]] && echo "  removed: $f"; done
  return 0
}

report_unvendored() {
  local d name have_pin=0 tag
  "$GIT_BIN" -C "$SRC" cat-file -e "$UP_SHA^{commit}" 2>/dev/null && have_pin=1
  echo "Upstream skills not vendored (never auto-added):"
  for d in "$TREE"/skills/*/; do
    name="$(basename "$d")"
    in_skills "$name" && continue
    tag="not chosen"
    [[ "$name" == "using-superpowers" ]] && tag="excluded on purpose: injected by the hook"
    if ((have_pin == 1)); then
      "$GIT_BIN" -C "$SRC" cat-file -e "$UP_SHA:skills/$name" 2>/dev/null || tag="NEW since pin"
    else
      tag="newness unknown (pin not in clone)"
    fi
    echo "  $name ($tag)"
  done
}

# Newest plain release tag (vX.Y.Z, no pre-release suffix) in $SRC. Prints tag=, sha= and up_to_date=1|0; changes nothing.
print_latest_tag() {
  local tag tsha
  tag="$("$GIT_BIN" -C "$SRC" tag --list 'v[0-9]*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | LC_ALL=C sort -V | tail -n1 || true)"
  [[ -n "$tag" ]] || die "no release tag (vX.Y.Z) found in $SRC"
  tsha="$("$GIT_BIN" -C "$SRC" rev-parse --verify --quiet "$tag^{commit}")" || die "cannot resolve tag $tag"
  echo "tag=$tag"
  echo "sha=$tsha"
  # Up to date when the pin is the tag or already contains it (a pin ahead of the newest release must not be moved back).
  if [[ "$tsha" == "$UP_SHA" ]] || "$GIT_BIN" -C "$SRC" merge-base --is-ancestor "$tsha" "$UP_SHA" 2>/dev/null; then
    echo "up_to_date=1"
  else
    echo "up_to_date=0"
  fi
}

# Stage an awk rewrite of $1 under OUT. The awk END must exit nonzero on a miss.
STAGED_T=()
STAGED_F=()
stage_edit() {
  local target="$1" f="$OUT/staged-${#STAGED_T[@]}"
  shift
  awk "$@" "$target" >"$f" || die "expected line not found in $target; nothing was changed"
  STAGED_T+=("$target")
  STAGED_F+=("$f")
}

# All validation runs first. A failure while writing needs git restore.
apply_changes() {
  local s base n cur new_version label p7_old p7_new pj="$ROOT/plugins/superpowers/.claude-plugin/plugin.json"
  # Validate everything before the first delete, so a bad input cannot leave a half-applied tree.
  for s in "$pj" "$ROOT/.claude-plugin/marketplace.json" "$ROOT/plugins/superpowers/README.md" "$ROOT/plugins/superpowers/UPSTREAM"; do
    [[ -f "$s" ]] || die "missing file needed by --apply: $s"
  done
  cur="$(jq -r .version "$pj")" || die "plugin.json is not valid JSON"
  [[ "$cur" =~ ^(.+)-swm\.([0-9]+)$ ]] || die "plugin.json version '$cur' is not <upstream>-swm.N"
  base="${BASH_REMATCH[1]}"
  n="${BASH_REMATCH[2]}"
  if [[ "$base" == "$UP_VERSION" ]]; then new_version="$UP_VERSION-swm.$((n + 1))"; else new_version="$UP_VERSION-swm.1"; fi
  jq -e . "$ROOT/.claude-plugin/marketplace.json" >/dev/null || die "marketplace.json is not valid JSON"
  label="upstream version $UP_VERSION"
  [[ "$REF" =~ ^v[0-9] ]] && label="release $REF"
  p7_old="${UP_SHA:0:7}"
  p7_new="${SHA:0:7}"
  stage_edit "$ROOT/plugins/superpowers/UPSTREAM" -v sha="$SHA" '/^sha=/{print "sha=" sha; h=1; next} {print} END{exit !h}'
  stage_edit "$ROOT/plugins/superpowers/README.md" -v sha="$SHA" -v ver="$new_version" -v label="$label" -v bt='`' \
    '/^- Upstream commit:/{print "- Upstream commit: " bt sha bt " (" label ")"; h++; next} /^- Plugin version:/{print "- Plugin version: " bt ver bt; h++; next} {print} END{exit h != 2}'
  stage_edit "$pj" -v ver="$new_version" '/^  "version":/ && !d {sub(/"version": "[^"]*"/, "\"version\": \"" ver "\""); d=1} {print} END{exit !d}'
  stage_edit "$ROOT/.claude-plugin/marketplace.json" -v ver="$new_version" -v o="$p7_old" -v n="$p7_new" \
    '/"name": "superpowers"/{f=1} f && /"description":/{if (gsub(o, n)) g=1} f && /"version":/{sub(/"version": "[^"]*"/, "\"version\": \"" ver "\""); f=0; v=1} {print} END{exit !(g && v)}'
  for s in "${SKILLS[@]}"; do
    if [[ -e "$ROOT/plugins/superpowers/skills/$s" ]]; then safe_rm "$ROOT/plugins/superpowers/skills/$s"; fi
    safe_mv "$CAND/skills/$s" "$ROOT/plugins/superpowers/skills/$s"
  done
  for ((s = 0; s < ${#STAGED_T[@]}; s += 1)); do cat "${STAGED_F[s]}" >"${STAGED_T[s]}"; done
  echo "Applied. New plugin version: $new_version"
}

main() {
  local upstream_dir="" ref="" p
  while (($# > 0)); do
    case "$1" in
      --upstream-dir) upstream_dir="${2:?--upstream-dir needs a path}"; shift 2 ;;
      --out) OUT="${2:?--out needs a path}"; shift 2 ;;
      --repo-root) ROOT="$(cd "${2:?--repo-root needs a path}" && pwd -P)"; shift 2 ;;
      --apply) APPLY=1; shift ;;
      --latest-tag) LATEST=1; shift ;;
      -*) usage ;;
      *) [[ -z "$ref" ]] || usage; ref="$1"; shift ;;
    esac
  done
  if ((LATEST == 1)); then
    [[ -z "$ref" ]] || usage
    ((APPLY == 0)) || usage
  else
    [[ -n "$ref" ]] || usage
  fi
  REF="$ref"
  load_upstream_file

  if [[ -z "$OUT" ]]; then
    OUT="$(mktemp -d "${TMPDIR:-/tmp}/sync-superpowers.XXXXXX")"
  else
    mkdir -p "$OUT"
    [[ -z "$(ls -A "$OUT")" ]] || die "--out $OUT is not empty"
  fi
  OUT="$(cd "$OUT" && pwd -P)"
  [[ "$OUT" != "/" ]] || die "refusing --out /"

  if [[ -n "$upstream_dir" ]]; then
    SRC="$(cd "$upstream_dir" && pwd -P)"
  else
    SRC="$OUT/upstream"
    "$GIT_BIN" clone --quiet "https://github.com/$UP_REPO.git" "$SRC"
    # A clone only follows tags on fetched branches; release tags elsewhere must still count.
    "$GIT_BIN" -C "$SRC" fetch --quiet --tags origin
  fi
  if ((LATEST == 1)); then
    print_latest_tag
    return 0
  fi
  SHA="$("$GIT_BIN" -C "$SRC" rev-parse --verify --quiet "$ref^{commit}")" || die "ref '$ref' not found in $SRC"
  UP_VERSION="$("$GIT_BIN" -C "$SRC" show "$SHA:package.json" | jq -r '.version // empty')"
  [[ -n "$UP_VERSION" ]] || die "no version in package.json at $SHA"

  TREE="$OUT/upstream-tree"
  CAND="$OUT/candidate"
  mkdir -p "$TREE"
  "$GIT_BIN" -C "$SRC" archive "$SHA" skills | tar -x -C "$TREE"
  build_candidate

  PATCH_REPORT=()
  FAILED_PATCHES=()
  REF_FAIL=0
  apply_patches

  echo "== sync-superpowers: $UP_REPO $ref -> $SHA (upstream version $UP_VERSION)"
  echo "Pinned: $UP_SHA"
  if "$GIT_BIN" -C "$SRC" cat-file -e "$UP_SHA^{commit}" 2>/dev/null; then
    echo "Commits between pin and ref: $("$GIT_BIN" -C "$SRC" rev-list --count "$UP_SHA..$SHA")"
  else
    echo "Commits between pin and ref: unknown (pin not in clone)"
  fi
  echo "Patches:"
  for p in "${PATCH_REPORT[@]:-}"; do [[ -n "$p" ]] && echo "  $p"; done
  echo "Reference checks:"
  ((${#FAILED_PATCHES[@]} == 0)) || echo "  (a patch failed: results are for a partly patched tree)"
  check_refs
  ((REF_FAIL == 0)) && echo "  none failed"
  report_tree_diff
  report_unvendored
  echo "Compare: https://github.com/$UP_REPO/compare/$UP_SHA...$ref"
  echo "Candidate tree: $CAND"

  ((${#FAILED_PATCHES[@]} == 0)) || die "patch did not apply: ${FAILED_PATCHES[*]}"
  ((REF_FAIL == 0)) || die "reference checks failed (file:line listed above)"
  if ((APPLY == 1)); then
    apply_changes
  else
    echo "Dry run: nothing under plugins/superpowers was changed. Use --apply to write."
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
