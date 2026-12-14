#!/usr/bin/env bash
# Hermetic tests for sync-superpowers.sh: temp fixtures, no network. Safety tests stub RM_BIN/MV_BIN; cleanup rm is temp-only.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT="$HERE/../sync-superpowers.sh"
T="$(mktemp -d "${TMPDIR:-/tmp}/vendor-sync-tests.XXXXXX")"
T="$(cd "$T" && pwd -P)"
trap '[[ "$T" == */vendor-sync-tests.* ]] && rm -rf "$T"' EXIT
PASS=0
FAILN=0
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

check() { # name, then a command
  local name="$1"
  shift
  if "$@"; then
    PASS=$((PASS + 1))
  else
    FAILN=$((FAILN + 1))
    echo "FAIL: $name"
  fi
}
lacks() { ! grep -qF -- "$2" <<<"$1"; }
has() { grep -qF -- "$2" <<<"$1"; }

# --- fixtures -------------------------------------------------------------
UP="$T/tpl-up"
REPO="$T/tpl-repo"
mkdir -p "$UP/skills/alpha" "$UP/skills/beta/scripts" "$UP/skills/test-driven-development" \
  "$UP/skills/using-superpowers" "$UP/skills/other" "$UP/hooks"
echo '{"version": "1.0.0"}' >"$UP/package.json"
printf 'alpha\npointer: ../using-superpowers/refs\nend\n' >"$UP/skills/alpha/SKILL.md"
printf 'beta uses superpowers:alpha\n' >"$UP/skills/beta/SKILL.md"
printf '#!/bin/sh\necho run\n' >"$UP/skills/beta/scripts/run"
chmod +x "$UP/skills/beta/scripts/run"
printf 'aside superpowers:writing-skills\n' >"$UP/skills/test-driven-development/writing-good-tests.md"
echo 'inject' >"$UP/skills/using-superpowers/SKILL.md"
echo 'other' >"$UP/skills/other/SKILL.md"
echo '#!/bin/sh' >"$UP/hooks/session-start"
git -C "$UP" init -q -b main
git -C "$UP" add -A
git -C "$UP" commit -q -m c1
PIN="$(git -C "$UP" rev-parse HEAD)"

tweak() { # base tag, then a shell snippet run in $UP
  git -C "$UP" checkout -q --detach "$1"
  (cd "$UP" && eval "$3")
  git -C "$UP" add -A
  git -C "$UP" commit -q -m "$2"
  git -C "$UP" tag "$2"
}
tweak "$PIN" v1.1.0 "echo '{\"version\": \"1.1.0\"}' >package.json; echo more >>skills/alpha/SKILL.md; echo n >skills/beta/new.md; mkdir skills/gamma; echo g >skills/gamma/SKILL.md"
tweak "$PIN" same-ver "echo more >>skills/alpha/SKILL.md"
tweak v1.1.0 using-ref "echo 'see using-superpowers' >>skills/beta/SKILL.md"
tweak v1.1.0 bad-ref "echo 'use superpowers:zeta' >>skills/alpha/SKILL.md"
tweak v1.1.0 conflict "sed -i.bak 's#pointer: .*#pointer: rewritten#' skills/alpha/SKILL.md; rm skills/alpha/SKILL.md.bak"
tweak v1.1.0 aside-moved "mkdir -p skills/beta; echo 'aside superpowers:writing-skills' >skills/beta/aside.md"
git -C "$UP" checkout -q main

mkdir -p "$REPO/plugins/superpowers/.claude-plugin" "$REPO/plugins/superpowers/patches" "$REPO/.claude-plugin"
git -C "$UP" archive "$PIN" skills | tar -x -C "$REPO/plugins/superpowers"
rm -rf "$REPO/plugins/superpowers/skills/using-superpowers" "$REPO/plugins/superpowers/skills/other"
mkdir -p "$T/pa/skills/alpha" "$T/pb/skills/alpha"
cp "$REPO/plugins/superpowers/skills/alpha/SKILL.md" "$T/pa/skills/alpha/"
sed 's#pointer: .*#pointer: harness docs#' "$T/pa/skills/alpha/SKILL.md" >"$T/pb/skills/alpha/SKILL.md"
(git diff --no-index --src-prefix=a/ --dst-prefix=b/ "$T/pa/skills/alpha/SKILL.md" "$T/pb/skills/alpha/SKILL.md" || true) |
  sed -e "s#a$T/pa/#a/#" -e "s#b$T/pb/#b/#" >"$REPO/plugins/superpowers/patches/0001-alpha.patch"
cp "$T/pb/skills/alpha/SKILL.md" "$REPO/plugins/superpowers/skills/alpha/SKILL.md"
cat >"$REPO/plugins/superpowers/UPSTREAM" <<EOF
repo=example/up
sha=$PIN
skills=alpha beta test-driven-development
EOF
cat >"$REPO/plugins/superpowers/README.md" <<EOF
# x

- Upstream commit: \`$PIN\` (release v1.0.0)
- Plugin version: \`1.0.0-swm.1\`
EOF
printf '{\n  "name": "superpowers",\n  "version": "1.0.0-swm.1"\n}\n' >"$REPO/plugins/superpowers/.claude-plugin/plugin.json"
cat >"$REPO/.claude-plugin/marketplace.json" <<EOF
{
  "plugins": [
    {
      "name": "other",
      "version": "1.0.0"
    },
    {
      "name": "superpowers",
      "description": "Vendored at ${PIN:0:7}: skills.",
      "version": "1.0.0-swm.1",
      "keywords": ["a", "b"]
    }
  ]
}
EOF

N=0
fresh() { # copies the fixtures; sets R (repo root), U (upstream), O (out dir)
  N=$((N + 1))
  R="$T/r$N"
  U="$T/u$N"
  O="$T/o$N"
  cp -R "$REPO" "$R"
  cp -R "$UP" "$U"
}
sync() { # args to the script; sets RC and OUTPUT
  RC=0
  OUTPUT="$(bash "$SCRIPT" "$@" --repo-root "$R" --upstream-dir "$U" --out "$O" 2>&1)" || RC=$?
}
sum_tree() { (cd "$R" && find . -type f -not -path './.git/*' | LC_ALL=C sort | xargs cksum | cksum); }

# --- behaviour ------------------------------------------------------------
fresh
sync v1.1.0
check "clean sync exits 0" test "$RC" -eq 0
check "reports patch applied" has "$OUTPUT" "applied: 0001-alpha.patch"
check "reports compare url" has "$OUTPUT" "https://github.com/example/up/compare/$PIN...v1.1.0"
check "reports commit count" has "$OUTPUT" "Commits between pin and ref: 1"
check "reports added file" has "$OUTPUT" "added:   beta/new.md"
check "reports changed file" has "$OUTPUT" "changed: alpha/SKILL.md"
check "known aside allowed" has "$OUTPUT" "known aside superpowers:writing-skills"
check "new upstream skill reported as new" has "$OUTPUT" "gamma (NEW since pin)"
check "unchosen skill reported" has "$OUTPUT" "other (not chosen)"
check "using-superpowers labelled excluded" has "$OUTPUT" "using-superpowers (excluded on purpose"
check "new skill not copied" test ! -e "$O/candidate/skills/gamma"
check "using-superpowers not copied" test ! -e "$O/candidate/skills/using-superpowers"
check "hooks never copied" test ! -e "$O/candidate/hooks"
check "patch applied in candidate" grep -q 'harness docs' "$O/candidate/skills/alpha/SKILL.md"
check "script mode preserved" test -x "$O/candidate/skills/beta/scripts/run"

fresh
before="$(sum_tree)"
sync v1.1.0
check "dry run leaves vendored tree untouched" test "$before" = "$(sum_tree)"
check "dry run says so" has "$OUTPUT" "Dry run"

fresh
sync
check "missing ref is an error" test "$RC" -ne 0
check "missing ref prints usage" has "$OUTPUT" "usage:"

fresh
sync no-such-ref
check "unknown ref is an error" test "$RC" -ne 0

fresh
sync conflict
check "failed patch is non-zero" test "$RC" -ne 0
check "failed patch is named" has "$OUTPUT" "FAILED: 0001-alpha.patch"
check "failed patch error names it" has "$OUTPUT" "patch did not apply: 0001-alpha.patch"

fresh
sync using-ref
check "using-superpowers ref fails" test "$RC" -ne 0
check "using-superpowers ref names file:line" has "$OUTPUT" "skills/beta/SKILL.md:2: mentions using-superpowers"

fresh
sync bad-ref
check "out-of-set ref fails" test "$RC" -ne 0
check "out-of-set ref names file:line" has "$OUTPUT" "skills/alpha/SKILL.md:5: superpowers:zeta is outside the vendored set"

fresh
sync aside-moved
check "aside elsewhere fails" test "$RC" -ne 0
check "aside elsewhere names file" has "$OUTPUT" "skills/beta/aside.md:1: superpowers:writing-skills is outside"

fresh
sync v1.1.0 --apply
check "apply exits 0" test "$RC" -eq 0
check "apply updates sha" grep -qx "sha=$(git -C "$U" rev-parse v1.1.0)" "$R/plugins/superpowers/UPSTREAM"
check "apply keeps repo and skills lines" grep -q '^skills=alpha beta test-driven-development$' "$R/plugins/superpowers/UPSTREAM"
check "apply resets N on new version" grep -q '"version": "1.1.0-swm.1"' "$R/plugins/superpowers/.claude-plugin/plugin.json"
check "apply updates marketplace version" grep -q '"version": "1.1.0-swm.1"' "$R/.claude-plugin/marketplace.json"
check "apply leaves other plugin version" grep -q '"version": "1.0.0"$' "$R/.claude-plugin/marketplace.json"
check "apply updates marketplace sha7" grep -q "Vendored at $(git -C "$U" rev-parse --short=7 v1.1.0):" "$R/.claude-plugin/marketplace.json"
check "apply keeps keywords line" grep -q '"keywords": \["a", "b"\]' "$R/.claude-plugin/marketplace.json"
check "apply updates README commit" grep -q "Upstream commit: \`$(git -C "$U" rev-parse v1.1.0)\` (release v1.1.0)" "$R/plugins/superpowers/README.md"
check "apply updates README version" grep -q 'Plugin version: .1\.1\.0-swm\.1.' "$R/plugins/superpowers/README.md"
check "apply writes patched skill" grep -q 'harness docs' "$R/plugins/superpowers/skills/alpha/SKILL.md"
check "apply adds new file" test -f "$R/plugins/superpowers/skills/beta/new.md"
check "apply does not add new skill" test ! -e "$R/plugins/superpowers/skills/gamma"

fresh
sync same-ver --apply
check "same version increments N" grep -q '"version": "1.0.0-swm.2"' "$R/plugins/superpowers/.claude-plugin/plugin.json"
check "same version README label" grep -q '(upstream version 1.0.0)' "$R/plugins/superpowers/README.md"

fresh
printf '{"version": "weird"}\n' >"$R/plugins/superpowers/.claude-plugin/plugin.json"
before="$(sum_tree)"
sync v1.1.0 --apply
check "bad plugin.json version fails --apply" test "$RC" -ne 0
check "bad plugin.json version leaves tree untouched" test "$before" = "$(sum_tree)"
rm "$R/plugins/superpowers/.claude-plugin/plugin.json"
O="$O-2"
sync v1.1.0 --apply
check "missing plugin.json error says so" has "$OUTPUT" "missing file needed by --apply"
check "missing plugin.json fails --apply" test "$RC" -ne 0
check "missing plugin.json leaves skills untouched" grep -q 'harness docs' "$R/plugins/superpowers/skills/alpha/SKILL.md"

fresh
sed -i.bak 's#Plugin version#Plugin ver#' "$R/plugins/superpowers/README.md"
before="$(sum_tree)"
sync v1.1.0 --apply
check "README layout change fails --apply" test "$RC" -ne 0
check "README layout change leaves tree untouched" test "$before" = "$(sum_tree)"
check "README layout change names the file" has "$OUTPUT" "expected line not found in $R/plugins/superpowers/README.md"

fresh
rm -rf "$R/plugins/superpowers/patches"
sync v1.1.0 --apply
check "no patches dir fails" test "$RC" -ne 0
check "no patches says so" has "$OUTPUT" "no patches found"
check "no patches never prints Applied" lacks "$OUTPUT" "Applied."
check "no patches leaves skills untouched" grep -q 'harness docs' "$R/plugins/superpowers/skills/alpha/SKILL.md"

fresh
sync conflict --apply
check "failed run never applies" test "$(sum_tree)" = "$(R="$REPO" sum_tree)"

# --- safety: guard refuses bad paths; stubs record, nothing real is deleted ---
STUBDIR="$T/stubs"
mkdir -p "$STUBDIR"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >>"%s/calls"\n' "$STUBDIR" >"$STUBDIR/stub"
chmod +x "$STUBDIR/stub"
guard() { # path, apply flag (default 1), skills (default "alpha beta"); sets RC
  RC=0
  (
    # shellcheck source=/dev/null
    source "$SCRIPT"
    RM_BIN="$STUBDIR/stub"
    MV_BIN="$STUBDIR/stub"
    ROOT="$T/guardroot"
    OUT="$T/guardout"
    APPLY="${2:-1}"
    read -ra SKILLS <<<"${3:-alpha beta}"
    safe_rm "$1"
    : "$RM_BIN$MV_BIN$ROOT$OUT$APPLY${SKILLS[*]}"
  ) >/dev/null 2>&1 || RC=$?
}
: >"$STUBDIR/calls"
for bad in "/" "//" "" "$T/guardout/../x" "$T/guardroot/plugins/superpowers/skills/.." "$T/guardroot/plugins/superpowers/skills/" \
  "$T/guardroot/plugins/superpowers/skills/gamma" "$T/guardroot/plugins/superpowers/skills/alpha/.." "$T/guardroot/plugins/superpowers" \
  "$T/guardout" "relative/path" "$T/guardout//x"; do
  guard "$bad"
  check "guard refuses '$bad'" test "$RC" -ne 0
done
check "stub never called for refused paths" test ! -s "$STUBDIR/calls"
guard "$T/guardout/candidate"
check "guard allows path under out" test "$RC" -eq 0
guard "$T/guardroot/plugins/superpowers/skills/alpha"
check "guard allows listed skill dir with apply" test "$RC" -eq 0
check "stub got exact args" test "$(cat "$STUBDIR/calls")" = "$(printf -- '-rf -- %s\n-rf -- %s' "$T/guardout/candidate" "$T/guardroot/plugins/superpowers/skills/alpha")"
: >"$STUBDIR/calls"
guard "$T/guardroot/plugins/superpowers/skills/alpha" 0 alpha
check "listed skill dir refused without --apply" test "$RC" -ne 0
check "stub not called without --apply" test ! -s "$STUBDIR/calls"

# --latest-tag: newest plain vX.Y.Z tag, pre-releases and odd tags ignored, no writes.
fresh
before="$(sum_tree)"
git -C "$U" tag v1.2.0-rc1 same-ver
git -C "$U" tag v1.9.0 v1.1.0
git -C "$U" tag v1.10.0 using-ref
git -C "$U" tag -a -m annotated v1.0.5 "$PIN"
sync --latest-tag
check "latest-tag exits 0" test "$RC" -eq 0
check "latest-tag picks highest by version, not text" has "$OUTPUT" "tag=v1.10.0"
check "latest-tag skips pre-release" lacks "$OUTPUT" "rc1"
check "latest-tag prints commit sha" has "$OUTPUT" "sha=$(git -C "$U" rev-parse using-ref)"
check "latest-tag differs from pin" has "$OUTPUT" "up_to_date=0"
check "latest-tag writes nothing to repo" test "$before" = "$(sum_tree)"
check "latest-tag builds no candidate" test ! -e "$O/candidate"

fresh
sed -i.bak "s#^sha=.*#sha=$(git -C "$U" rev-parse v1.1.0)#" "$R/plugins/superpowers/UPSTREAM"
sync --latest-tag
check "latest-tag at pin reports up to date" has "$OUTPUT" "up_to_date=1"
check "latest-tag at pin names the tag" has "$OUTPUT" "tag=v1.1.0"

fresh
git -C "$U" tag -a -m annotated v2.0.0 using-ref
sync --latest-tag
check "annotated newest tag resolves to the commit" has "$OUTPUT" "sha=$(git -C "$U" rev-parse using-ref)"
check "annotated newest tag is not the tag object" lacks "$OUTPUT" "sha=$(git -C "$U" rev-parse v2.0.0)"

fresh
sed -i.bak "s#^sha=.*#sha=$(git -C "$U" rev-parse using-ref)#" "$R/plugins/superpowers/UPSTREAM"
sync --latest-tag
check "pin ahead of newest tag is up to date" has "$OUTPUT" "up_to_date=1"

fresh
git -C "$U" tag -a -m annotated v1.1.0-ann "$PIN"
git -C "$U" tag -d v1.1.0 >/dev/null
sync --latest-tag
check "latest-tag with no release tag fails" test "$RC" -ne 0

fresh
sync --latest-tag --apply
check "latest-tag with --apply is refused" test "$RC" -ne 0
fresh
sync v1.1.0 --latest-tag
check "latest-tag with a ref is refused" test "$RC" -ne 0

# UPSTREAM file with an unsafe skill name is rejected before anything runs.
for bad in ".." "using-superpowers" "hooks" "a/b"; do
  fresh
  sed -i.bak "s#^skills=.*#skills=alpha $bad#" "$R/plugins/superpowers/UPSTREAM"
  sync v1.1.0 --apply
  check "UPSTREAM skill '$bad' rejected" test "$RC" -ne 0
done

echo "passed: $PASS failed: $FAILN"
test "$FAILN" -eq 0
