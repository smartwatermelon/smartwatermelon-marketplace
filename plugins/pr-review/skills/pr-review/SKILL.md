---
name: pr-review
description: |
  Deep-dive review of a teammate's GitHub pull request, for cases that deserve
  more than a skim: infra/Terraform changes, IAM or access changes, or
  anything where "looks fine" isn't good enough. Traces claims against the
  actual repo (usages, history, other consumers of the same code) instead of
  reasoning from the diff alone, runs local tools against scratch cases when
  a finding is about what a tool actually does, cross-checks against existing
  PR discussion so comments don't duplicate what's already been said,
  triages findings down
  to the single most important issue (rarely two), drafts that and runs it
  through the personify skill when installed, and stages it as
  a GitHub pending review for explicit approval before anything gets posted.
  Never posts, submits, or merges without the user's
  go-ahead at each checkpoint. Use for "/pr-review 123", "review PR 123",
  "take a look at PR 123", or similar requests to review someone else's PR
  (not your own working diff — for that, use /code-review).
metadata:
  version: "1.5.2"
---

# PR Review: deep-dive on someone else's PR

This is a slower, more skeptical alternative to a quick `gh pr view` skim. It
exists because surface-level review misses the interesting bugs: the ones
where the diff looks reasonable in isolation but is wrong (or already being
discussed, or actually fine) once you trace how the changed code is really
used. Budget for several tool calls per finding — that cost is the point.

The person receiving this review is (usually) a human, not another agent, and
a wall of findings is a burden, not a service. Do the full investigation, but
narrow what actually gets posted to the PR down to the one issue that matters
most — see Phase 5. Investigation depth doesn't change; what changes is how
much of it becomes a comment on someone else's PR.

## Terminology and staying current

- **"The user"** below always means whoever is running the agent that invoked
  this skill — not Andrew Rich, this skill's author and maintainer. Apply the
  review criteria, staging workflow, and approval gates for whoever that is;
  don't assume Andrew's personal preferences or repos unless the invoking
  user's own project docs (Phase 1) say so.
- This skill is distributed from
  [smartwatermelon/smartwatermelon-marketplace](https://github.com/smartwatermelon/smartwatermelon-marketplace),
  path `plugins/pr-review`.
  If it's been a while since you installed or last checked it, it's worth
  confirming you're running the current version before relying on it for a
  security-sensitive review — compare your installed copy's frontmatter
  `metadata.version` against `plugins/pr-review/skills/pr-review/SKILL.md` in
  that repo, or just run
  `/plugin marketplace update` if you installed it as a Claude Code plugin.
  Not required, just cheap insurance against acting on stale instructions.

## Inputs

Parse the invocation for a PR number and optionally an owner/repo. If no
repo is given, resolve it from the current directory's git remote
(`git remote -v`, parse `owner/repo` out of the SSH or HTTPS URL). If `gh`
can't resolve the repo ("Could not resolve to a Repository"), check
`gh auth status` for multiple logged-in accounts — the active account may
not have access — and `gh auth switch --user <other-account>` before retrying.

## Phase 1: Orient

1. If working in a local clone of the repo, `git pull` on the default branch
   first so local file reads reflect current `main` — you'll be cross-referencing
   the PR against the rest of the repo, and stale local state produces wrong
   conclusions.
2. Read the repo's own review contract if one exists: `CLAUDE.md`, `AGENTS.md`,
   `CONTRIBUTING.md`, or a nearer-scoped `AGENTS.md`/`README.md` in the touched
   directories. Repos with strict domain rules (e.g. a Terraform style guide,
   a "security-critical change" checklist, a list of high-risk paths) define
   what actually matters for that repo — apply those criteria, don't invent
   generic ones.
3. Fetch PR metadata and the full diff:
   - `gh pr view <N> -R <owner/repo> --json title,author,body,files,additions,deletions,url,state,mergeable,reviewDecision,commits`
   - `gh pr diff <N> -R <owner/repo>`
4. Fetch existing conversation so you don't duplicate it:
   - `gh api repos/<owner/repo>/pulls/<N>/comments --jq '.[] | {id,user:.user.login,created_at,path,in_reply_to_id,body}'`
   - `gh api repos/<owner/repo>/issues/<N>/comments --jq '.[] | {user:.user.login,created_at,body}'`
   - Reconstruct threads via `in_reply_to_id`. Note anything unresolved.
   - Also check for CI/plan output posted as PR comments (e.g. an Atlantis
     plan) — that's often better evidence than reasoning about the diff by
     eye, since it shows the actual resource-level effect.

## Phase 2: Classify

For each changed file/hunk, decide what kind of change it is before judging
it: narrow access grant, broad/shared surface (module, provider, boundary,
CI config), pure refactor, docs, etc. If the repo's docs define
"security-critical" or "high-risk path" categories, explicitly check the
diff against them. This classification determines how much Phase 3 digging
is warranted — a docs typo doesn't need it; a permission boundary change does.
One exception: a finding about what a tool does is never exempt, whatever the
file it lives in. A docs PR recommending a command still gets that command
run, since the recommendation is the thing under review.

## Phase 3: Verify, don't assume

This is the phase that's easy to skip and most valuable to do. For every
claim you're tempted to make about the PR's effect, ask "how would I know
that's true?" and go check, rather than inferring it from the diff text
alone:

- **Run it when the claim is about tool behavior.** If a finding asserts what
  a tool does with given input (a linter, formatter, generator, or CLI —
  "`--fix` rewrites this", "this flag catches that"), reading its source or
  docs is not evidence. Build a minimal case in a scratch directory and run
  it. Reading the implementation correctly and still mapping the rule to the
  wrong axis is a specific, common failure, and it produces a confident,
  source-cited, wrong finding that the rest of this phase will happily wave
  through.
  - **Include a control that should behave the other way.** A run where
    everything fails, or everything passes, cannot tell you which variable
    is responsible. Put a case you expect to succeed next to the one you
    expect to fail, in the same run. If the control does not behave as
    predicted, your model of the tool is wrong, not the tool.
  - **Confirm every ref, tag, version, or path you build a claim on actually
    exists** before concluding anything about behavior. A lookup failure on a
    nonexistent tag looks exactly like a tool declining to act. One
    `gh api`/`git ls-remote` call separates them.
  - This is cheap, local, and reversible, so it is required rather than
    optional. It is not the live validation ruled out under Non-goals: a
    scratch-directory run of a local binary is not `terraform plan`.
- **Trace real usage.** `grep` for other consumers of the changed
  module/resource/policy across the whole repo, not just the touched files.
  A change to a shared primitive (module, boundary, policy) may be consumed
  by multiple roots/services with different blast radii.
- **Check for parallel/duplicated definitions.** Copy-pasted config (same
  SIDs, same comments, same structure in a different file) is a common
  source of silent drift — one copy gets updated, the sibling doesn't. Find
  siblings with `grep` for distinctive strings (a SID name, a resource ARN
  pattern), not just the filename.
- **Follow the actual wiring, not the apparent one.** A boundary or policy
  is only as consequential as what actually references it. Check how names
  are resolved (hardcoded vs. templated vs. computed), and trace which
  concrete environment/cluster/account each copy actually applies to before
  concluding two things are "the same."
- **Check history for precedent.** `git log --oneline -- <file>` and
  `gh pr list --search "<topic>"` reveal whether a pattern (e.g. "only update
  one of two copies") is new or an existing habit in the repo, which changes
  whether it's worth raising and how you phrase it.
- **Re-read the existing PR conversation for overlap.** If a reviewer has
  already raised a concern, don't restate it — note that you saw it and defer,
  and only add something if you have a genuinely different angle.

Write down each candidate finding with the concrete evidence for it
(file:line, the grep/log output that supports it) before moving to drafting.
A finding you can't point to hard evidence for gets cut or turned into a
question instead of an assertion.

Name the evidence class for each finding, because they don't carry equal
weight: **observed** (you ran it and this is the output), **traced** (you
followed the code or config to it), or **inferred** (it follows from what you
read). A claim about tool behavior that is only traced or inferred is not
ready to post — either run it per the first bullet above, or write it as a
question. When you report the finding, say which one it is; "I ran this and
got X" and "reading the source, I think X" invite very different replies, and
collapsing them is how a wrong finding gets treated as settled.

## Phase 4: Adversarial self-check

Before drafting anything, go back over the candidate findings and actively
look for the innocent explanation, per the standing instruction to distinguish
real shortcomings from "something that might be intended on their side or
misinterpreted on ours":

- Is there a reason this might be intentional (a migration in progress, a
  deprecated module on its way out, an accepted tradeoff discussed
  elsewhere)?
- Would asking a direct question ("was X in scope here, or intentionally
  deferred?") serve better than an assertion ("X is missing")?
- For anything substantial (security-critical, or a finding you'd stake
  real credibility on), consider spawning a fresh-context fork to
  independently re-derive the finding from the code without seeing your
  framing — a second pass with no anchoring bias catches overstated claims.
  Don't skip this for convenience on anything you're about to tell the user
  is a real problem.

If the author or another reviewer responds to a posted finding with a
reasonable explanation, verify it against the repo rather than accepting it
at face value — check that referenced modules/paths actually exist in the
state they describe. Report back honestly if you can't fully verify (e.g.
the replacement doesn't exist yet), without treating that as grounds to
re-litigate a settled, reasonable-sounding answer.

## Phase 5: Triage, draft, personify, approve

1. **Triage down to one issue before drafting.** Judge each candidate
   finding's real-world severity first (a design nit that would corrupt
   data outranks a "correctness" issue that's cosmetic); use the category
   order correctness > security/access > design > nit only as a tiebreaker
   among findings of comparable weight, not as an absolute ranking. A
   well-scoped PR is usually telling one story even when it shows up in
   several places, so compact same-cause findings into a single item with
   multiple touchpoints ("methods X, Y, and Z all read the stale config
   key") rather than posting them separately.
   - Post only the single highest-severity compacted item. A second item is
     allowed only if it sits in the same top severity tier as the first,
     addresses a genuinely different concern, and shares no root cause with
     it — don't include a second finding just because it's also true.
   - If the candidate findings can't be compacted into one coherent item
     because the PR itself spans too many unrelated concerns, that's a
     scope problem with the PR, not a reason to post more comments. Note it
     to the invoker (next step) instead of routing it onto the PR author as
     extra review comments.
   - If nothing clears the bar for a comment, don't invent a nit to have
     something to say. Plan to stage an Approve-leaning review instead — a
     specific one-line callout if something genuinely stood out, otherwise
     a plain `LGTM` is a complete review body, not a placeholder for more
     (Phase 6 still applies: it stays a pending, unsubmitted review either
     way).
2. If any candidate findings were set aside during triage, tell the invoker
   what they were and why (lower severity than the headline item, same root
   cause, PR scope too broad to compact, etc.) before showing the draft —
   the investigation wasn't wasted, it just isn't all becoming PR comments.
   Skip this step entirely when nothing was set aside.
3. Draft the review as a short overall summary plus the triaged finding(s),
   anchored to a file/line, phrased as a question where genuine uncertainty
   remains and as a direct statement only where you have verified evidence.
   If everything was resolved to "nothing to flag," the summary is one
   sentence or less — `LGTM` on its own is a complete, acceptable review
   body when there's nothing more worth saying.
4. Keep it short, and err toward shorter still. A GitHub review is not the
   place for discussion, that happens in Slack or in person. The finding is
   either something that needs attention (a change request or a genuine
   question blocking approval) or a call-out of particularly clever/notable
   work, not a walkthrough of the code, the behavior, or the reasoning
   behind it. State the conclusion and the one-line reason; don't narrate
   the investigation that got you there, and don't restate the
   mechanism/logic you traced in Phase 3 unless the reader needs it to
   understand what to change. Cut grammar-perfect throat-clearing, reflexive
   hedges, and apologies ("I think", "just wanted to note", "sorry to
   nitpick") — say the thing plainly. Direct is not the same as harsh: state
   what's wrong and why without softening filler, but don't editorialize on the
   author either. If the finding runs longer than 3-4 sentences, it's
   probably prose that belongs in Slack, not in the review, cut it down to
   the actionable core.
   - Before moving on, read the draft back one sentence at a time and ask
     of each: what does this actually change for the author? A sentence
     that only restates the diff, re-explains what you already said, or
     warms the reader up doesn't survive that question — cut it. This is
     the brevity test that settles it; the rest of this step tells you what
     tends to fail it, and its hard limits (the 3-4 sentence ceiling, the
     stop-word list) still bind on their own. It is a test of whether a
     sentence is doing work, not of whether every word is a fact: a hedge
     marking genuine uncertainty, or the connective that makes a finding
     land as a question rather than an accusation, is doing work and stays.
5. Run the draft through the `personify` skill, if it's installed. If it
   isn't, say so and show the plain draft instead of failing the whole
   review — personify improves the prose, it isn't load-bearing for the
   review's substance.
   - Treat personify's output as final. Do not run a further rewrite or
     compression pass on it: personify produces send-ready text for the
     surface, and any later rewrite changes the text after personify has
     checked it.
   - Personify may not alter the substance of the finding. If its output
     has lost a file path, line reference, identifier, number, or a hedge
     marking genuine uncertainty, keep the original wording. The finding's
     precision outranks its register.
6. Show the human the draft (personified or plain) and wait for explicit
   approval. Accept edits and re-run as needed. Do not treat silence or a
   tangential reply as approval.

## Phase 6: Stage, don't publish

Never call `gh pr review`/`gh pr comment` directly and never set `event` on
the review (that would submit it immediately). Stage a **pending** review so
it stays private until the human submits it:

```
gh api -X POST repos/<owner>/<repo>/pulls/<N>/reviews \
  --input /absolute/path/to/review.json
```

The `--input` path must be absolute. The approval gate denies a relative
path. Do not pass the review as `-f` or `-F` fields. The gate blocks that
form.

The JSON file has exactly three keys: `commit_id`, `body` (the summary) and
`comments[]`. Each comment is `{path, line, side: "RIGHT", body}`, anchored
to an added line. Set `commit_id` to the PR's current head SHA. Do not add
an `event` key, and do not add any other key.

Keep every inline comment `body` within 280 characters. The personify hook
checks each one as a line comment and blocks the file when one is longer.
Cut the comment instead of splitting it across lines.

When Phase 5 concluded "nothing to flag," `comments[]` may be empty or hold
just the positive callout. The review still stages as pending, not as a
submitted approval. The human chooses and submits the actual verdict.

To edit a pending comment: the `PATCH /pulls/comments/{id}` endpoint 404s on
unpublished comments. Delete the whole pending review, then recreate it.
Run the delete as a command on its own, with nothing else in it:

```
gh api -X DELETE repos/<owner>/<repo>/pulls/<N>/reviews/<review_id>
```

The gate allows only that exact shape. Do not chain it with other commands,
and do not add flags or a request body. Look up the `<review_id>` first with
a plain read of `repos/<owner>/<repo>/pulls/<N>/reviews`.

The review JSON file may contain excerpts of the reviewed repo's code. Write
it to a temporary directory outside that repo, not to this skill's own
directory. Delete it right after the API call, whether the call succeeded
or failed. Then it cannot get swept into an unrelated commit. On a retry,
regenerate the file fresh. An old copy may reference a stale head SHA.

Tell the human the review is staged and pending, and stop. Submitting the
review, replying to follow-up comments, resolving threads, and merging are
all separate, explicitly-authorized actions — do not chain into them.

## Non-goals

- This skill does not review your own uncommitted/local diff — use
  `/code-review` for that.
- This skill does not merge, approve-and-merge, or push fixup commits to
  someone else's branch. If the review surfaces something you could fix
  yourself, ask before touching their branch.
- This skill does not run `terraform plan/apply`, cloud CLIs, or other live
  validation unless the repo's own docs say agents may do so locally — rely
  on static tracing and posted CI/plan output instead. This bars validation
  that touches live infrastructure, costs money, or needs credentials you
  shouldn't be using. It does not bar running a local tool against a scratch
  file to check what that tool does; Phase 3 requires that, and the two are
  not the same act.
