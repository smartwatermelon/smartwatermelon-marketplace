# superpowers (vendored subset)

A hook-less copy of part of [obra/superpowers](https://github.com/obra/superpowers)
by Jesse Vincent, MIT licensed (see `LICENSE`).

- Upstream commit: `522986dabe61efd8bee711a6ffe30df679cf6195` (release v7.1.0)
- Plugin version: `7.1.0-swm.1`

## Why this exists

The upstream plugin ships a `SessionStart` hook (`hooks/session-start`) that
injects the `using-superpowers` skill into the context of every session.
Disabling it by hand does not survive plugin updates. This copy drops the hook,
so nothing is injected; the skills still load on demand.

The plugin keeps the name `superpowers`, so existing `superpowers:<skill>`
references keep resolving.

Background: [smartwatermelon/dev-env#126](https://github.com/smartwatermelon/dev-env/issues/126).

## What is included

Skills, copied from upstream `skills/` with every file in each directory:

- brainstorming
- executing-plans
- finishing-a-development-branch
- requesting-code-review
- subagent-driven-development
- systematic-debugging
- test-driven-development
- using-git-worktrees
- verification-before-completion
- writing-plans

## What is left out

- `hooks/` — the reason for this copy.
- `skills/using-superpowers` — the skill the hook injects.
- All other upstream skills (`writing-skills`, `dispatching-parallel-agents`,
  `receiving-code-review`, `diagnosing-superpowers`), and the non-Claude-Code
  harness files. `test-driven-development/writing-good-tests.md` still names
  `superpowers:writing-skills` in one aside; that reference does not resolve here.

## Local changes to upstream files

One, deliberate. A sync must re-apply it. It exists as a patch file in
`patches/`. The pin and the vendored skill list are in `UPSTREAM`.
`scripts/vendor-sync/sync-superpowers.sh` reads both.

1. `skills/executing-plans/SKILL.md`: the pointer to
   `../using-superpowers/references/` is reworded, because that directory is
   not vendored.

The vendored skill Markdown is otherwise byte-identical to upstream. The
repo-root `.markdownlint-cli2.jsonc` exempts `plugins/superpowers/skills/` so
it can stay that way.

`skills/brainstorming/scripts/server.cjs` reads a version from the upstream
`package.json`, which this copy does not have. It reports `unknown`; nothing
else depends on it.

## Monthly sync

The workflow `.github/workflows/superpowers-sync.yml` runs on the 1st of each month and on manual dispatch.
It finds the newest upstream release tag of the form `vX.Y.Z`. Pre-release tags are ignored.

If the pin already matches that tag, the run ends green and opens nothing.
If a sync PR for that tag is still open, the run skips it and does not update it.
Otherwise the run applies the sync script and opens a PR from a branch named for the tag.
The PR is opened by the write App, so CI runs on it. The workflow never pushes to `main`.

Upstream skills that are not vendored are listed in the PR body, and new ones are marked.
The sync never copies them. To take one, add its name to `UPSTREAM` in a separate change.

If a local patch no longer applies, the run fails and opens one issue.
Later failures update that same issue in place.
