# pr-review

A skill for a deep-dive review of a teammate's GitHub pull request. Andrew uses it for professional peer reviews.

It traces claims against the real repo instead of reasoning from the diff alone. It then triages the findings down to the one issue that matters most.

It stages that issue as a pending GitHub review. It never posts, submits, or merges without explicit approval.

## Usage

```text
/pr-review 123
review PR 123
take a look at PR 456 in owner/repo
```

The skill id is `pr-review:pr-review`. See `skills/pr-review/SKILL.md` for the full workflow.

## Origin

This plugin moved here from the `smartwatermelon/pr-review` repository in December 2026. The plugin name and skill name are unchanged.

This repo, at `plugins/pr-review`, is now the source for updates. The skill's staleness check compares against `skills/pr-review/SKILL.md` here. The old repo will be archived after the move is checked.

## License

MIT. See [LICENSE](LICENSE).
