# Plan: Fail PR-Agent reviews closed on skipped pushes (issue #55)

## Context

PR-Agent 0.51.0 skips some `pull_request` synchronize events and exits 0. With
`handle_push_trigger=true` and the default `push_trigger_ignore_merge_commits` and
`push_trigger_ignore_bot_commits`, a base-branch merge (GitHub "Update branch") or a bot push logs
`Skipping synchronize: ...` and returns without running `/review`. Other action-level skips (policy
ignore, no files or analyzable files, unchanged diff) also exit 0. The `review / pr_agent` job
therefore reports success with no review.

The pinned PR-Agent 0.51.0 has no native fail-on-skip setting or machine-readable skip signal.

## Changes

- `.github/workflows/pr-agent.yml`
  - Set `GITHUB_ACTION_CONFIG__PUSH_TRIGGER_IGNORE_MERGE_COMMITS: "false"` and
    `GITHUB_ACTION_CONFIG__PUSH_TRIGGER_IGNORE_BOT_COMMITS: "false"` so base-branch merges and bot
    pushes to human-authored PRs run `push_commands` (`/review`).
  - Override the PR-Agent step `entrypoint`/`args` to run `/entrypoint.sh` under bash, tee its
    output to `/tmp/pr-agent.log`, preserve PR-Agent's non-zero exit code, strip ANSI, and exit 1
    when a loguru `INFO`/`WARNING` record's message starts with an action-level skip message.
    Matching only the message start keeps model responses, prompts, and PR-controlled filenames
    or labels from tripping the check.
  - Set `LITELLM__TURN_OFF_MESSAGE_LOGGING` to `true` so PR-Agent does not print the full model
    response at `DEBUG`.
  - Document that `CONFIG__LOG_LEVEL` must stay `INFO` or `DEBUG`; the skip messages are logged at
    `INFO`.
- `README.md`
  - Document merge/bot push reviews and fail-closed skip detection.
- `docs/onboarding-new-repository.md`
  - Add verification and troubleshooting notes for merge pushes and skipped-review failures.
- `plans/fix-issue-55-pr-agent-skips.md` — this plan.

## Files Modified

| File | Change |
|------|--------|
| `.github/workflows/pr-agent.yml` | Review merge/bot pushes; fail on action-level skips |
| `README.md` | Document behavior and log-level requirement |
| `docs/onboarding-new-repository.md` | Verification and troubleshooting updates |
| `plans/fix-issue-55-pr-agent-skips.md` | This plan |

## Verification

- YAML parses with PyYAML.
- `actionlint` (or equivalent) passes if available.
- Wrapper script simulation: normal log exits 0, each action-level skip message exits 1, non-zero
  PR-Agent exit code is preserved, partial/internal `Skipping ...` messages and skip-like strings
  in model output, prompts, filenames, or labels do not fail.
- Confirm `CONFIG__LOG_LEVEL` INFO still shows skip messages (loguru level check).
- End-to-end check on a consumer PR: merge the base branch ("Update branch") and confirm `/review`
  runs; a skip logs an error and fails the job.