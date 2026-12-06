# Plan: Prevent superseded review runs from poisoning auto-approval (issue #17)

> Historical note: this plan was implemented while `aider-fix.yml` existed. Aider Fix was later
> removed from this repository, so the Aider-specific steps below no longer apply; the PR-Agent and
> PR Checks serialization guidance remains in force.

## Context

PR-Agent's `get_head_ci_status()` counts a `cancelled` check run as a CI failure. A check run
cannot be deleted, so a cancelled `review / pr_agent` run on a PR head vetoes auto-approval for
that SHA forever. The cancellation came from `cancel-in-progress: true` in the caller/reusable
concurrency groups when a duplicate `pull_request` event arrived for the same head.

The pinned PR-Agent `0.51.0` cannot ignore superseded runs, and a workflow token cannot update
another job's check-run conclusion (verified by the Checks API ownership rules). The fix is to stop
cancelling check-producing runs on the same head and add an explicit opt-out (`require_ci: false`)
for repositories where branch protection enforces CI, including `next/*` stack bases with no CI.

PR-Agent's hardcoded CI gate has no "skip" setting. When CI is deferred, the workflow publishes a
visible `pr-agent/ci-deferred` success status before the review; the gate then passes, while the
review findings and the other deterministic gates still decide auto-approval. Branch protection
remains the real CI gate and blocks the merge on red CI.

## Changes

- `pr-agent.yml`
  - `concurrency.cancel-in-progress: false`. A new review queues behind the in-flight one; GitHub
    keeps only the latest pending run. No cancelled check run is left on the head.
  - New optional `require_ci` input (default `true`). When `false`, publish a visible
    `pr-agent/ci-deferred` success commit status before the review, so PR-Agent's hardcoded CI
    gate passes and branch protection enforces CI. Only safe when branch protection requires the
    CI checks.
  - Auto-approval still requires the review findings and every other deterministic gate; only the
    CI gate is deferred.
- `pr-checks.yml`
  - `cancel-in-progress: false`, so duplicate events on the same head do not leave cancelled
    `checks / *` check runs.
- `aider-fix.yml`
  - `cancel-in-progress: false`, so a duplicate label event does not leave a cancelled `fix / fix`
    check run.
- `wait-for-checks.yml`
  - Document that the wait is only needed when `require_ci` is true; when CI is deferred, drop the
    wait. Callers must not cancel the review.
- `README.md`, `docs/onboarding-new-repository.md`
  - Remove caller `cancel-in-progress: true` examples.
  - Add `require_ci: false` and the `pr-agent/ci-deferred` status for branch-protection-enforced
    CI (including `next/*` stack bases), and add recovery steps for a head that already has a
    cancelled check run.

## Files Modified

| File | Change |
|------|--------|
| `.github/workflows/pr-agent.yml` | Serialize reviews, add `require_ci`, publish `pr-agent/ci-deferred` |
| `.github/workflows/pr-checks.yml` | Serialize runs instead of cancelling |
| `.github/workflows/aider-fix.yml` | Serialize runs instead of cancelling |
| `.github/workflows/wait-for-checks.yml` | Document stack bases and no-cancel contract |
| `README.md` | Inputs, caller examples, stack guidance, recovery, troubleshooting |
| `docs/onboarding-new-repository.md` | Same guidance in the onboarding checklist |
| `plans/fix-issue-17-superseded-review-checks.md` | This plan |

## Verification

- `actionlint .github/workflows/*.yml` passes.
- Consumer evidence (`Gisat/app-tacrCizpOnlineDashboard#250`): re-running cancelled run
  `47545607282` replaced its cancelled `review / pr_agent` check run with a success check run; the
  head no longer has a cancelled check. The test approval was dismissed.
- A head SHA that already has a cancelled check run is recovered by re-running that workflow run
  (`gh run rerun <run-id>`) or pushing a new commit. Prevention applies to all new runs.
- Verify the superseded-*pending* case explicitly: with `cancel-in-progress: false`, GitHub still
  cancels an older *pending* run when a third event arrives on the same head. Confirm on a consumer
  repo (3+ rapid pushes) that the cancelled pending run leaves no `cancelled` check run on the head.
  The evidence above covers only recovery from an in-progress cancellation; if pending cancellation
  does leave a cancelled check run, serialization alone is insufficient.
- The `require_ci: false` status path follows PR-Agent's `get_head_ci_status()` code: a success
  combined status sets `has_checks` and returns `passed` when no check run fails or is pending.
  `actionlint` validates the workflow; a consumer PR run with branch protection is the remaining
  end-to-end check.

## Consumer follow-up

- Remove the caller-level `concurrency` block with `cancel-in-progress: true`.
- Drop the `wait-for-checks` job and set `require_ci: false` on `pr-agent.yml`.
- Grant `statuses: write` on the review job.
- Confirm branch protection requires the CI checks; otherwise keep `require_ci: true` and the wait.
