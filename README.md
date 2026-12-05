# Shared GitHub Workflows

Single source of truth for GitHub Actions workflows used across Gisat repositories.

The workflows in `.github/workflows/` are **reusable workflows** (`on: workflow_call`). They are
never copied into consuming repositories and never run on their own here. A consuming repository
adds a small caller workflow that invokes the shared workflow with `uses:`.

New repository? Start with
[`docs/onboarding-new-repository.md`](docs/onboarding-new-repository.md) for the end-to-end setup
checklist, including Renovate for dependency updates.

```
consuming-repo/.github/workflows/pr-checks.yml   (caller: trigger + permissions + secrets)
                    |
                    +-- uses: Gisat/env-github-workflows/.github/workflows/pr-checks.yml@main
```

## How to use a workflow

1. **Create a caller workflow** in the consuming repository, for example
   `.github/workflows/pr-checks.yml`, with the trigger that repository needs.
2. **Reference the shared workflow**:

   ```yaml
   uses: Gisat/env-github-workflows/.github/workflows/<file>.yml@main
   ```

   Reusable workflows are resolved from the default branch of this repository, so `@main` is the
   supported ref. Pin to a tag or commit SHA instead once release tags exist here.
3. **Grant permissions.** The caller's `GITHUB_TOKEN` permissions are the upper bound. A called
   workflow can only downgrade them, never elevate them, so the caller must grant everything the
   shared workflow needs.
4. **Pass secrets.** Either map them explicitly under `secrets:` or use `secrets: inherit`. The
   secrets must already exist in the consuming repository or organization. Organization-level
   secrets are **not** automatically visible to a called workflow: defining them at the
   organization level only makes them readable by the caller repository, so the caller must still
   pass them explicitly or with `secrets: inherit`. A secret that is not passed resolves to an
   empty string, and `required: true` only verifies that the caller passed it, not that it has a
   value.
5. **Meet the prerequisites** for that workflow (package scripts, `Dockerfile`,
   `.releaserc.json`, GitHub App, etc.).

The shared workflows use `github.repository` and `github.ref` from the caller, so they operate on
the calling repository. The PR Agent caller detects the default branch at runtime with
`github.event.repository.default_branch`, so its CI wait and `require_ci` gating work on `main` or
`master`. Workflow triggers (`on:`) cannot use expressions, so set the literal `branches` in the PR
Checks and Release caller examples to the repository's default branch.

## Repository access

This repository is private, so GitHub must allow its reusable workflows to be used by other
repositories: *Settings → Actions → General → Access* must be set to **Accessible from
repositories in the Gisat organization**. The consuming repository must be in the same
organization.

## Available workflows

| Workflow | File | Recommended caller trigger |
|----------|------|----------------------------|
| [Sync GitHub Issues to Notion](#sync-github-issues-to-notion) | `issues-sync.yml` | `schedule` (+ `workflow_dispatch`) |
| [PR Agent](#pr-agent) | `pr-agent.yml` | `pull_request` |
| [Wait for PR Checks](#wait-for-pr-checks) | `wait-for-checks.yml` | `pull_request` (prerequisite for PR Agent auto-approval on PRs where CI runs) |
| [Aider Fix](#aider-fix) | `aider-fix.yml` | `pull_request` (`labeled`) |
| [PR Checks](#pr-checks) | `pr-checks.yml` | `pull_request` |
| [Release](#release) | `release.yml` | `push` to `main` (+ `workflow_dispatch`) |

Renovate is not a workflow and cannot be shared here; see
[Renovate](#renovate) for the per-repository configuration.

---

## Sync GitHub Issues to Notion

Mirrors repository issues into Notion via
[`Gisat/ptr-github-issues-for-notion`](https://github.com/Gisat/ptr-github-issues-for-notion).

**Caller example**

```yaml
name: Sync issues to Notion

on:
  schedule:
    - cron: '40 */4 * * *'
  workflow_dispatch:

jobs:
  sync:
    uses: Gisat/env-github-workflows/.github/workflows/issues-sync.yml@main
    secrets:
      NOTION_SYNC_APP_ID: ${{ secrets.NOTION_SYNC_APP_ID }}
      NOTION_SYNC_APP_KEY: ${{ secrets.NOTION_SYNC_APP_KEY }}
      NOTION_TOKEN: ${{ secrets.NOTION_TOKEN }}
      NOTION_TASK_DS: ${{ secrets.NOTION_TASK_DS }}
      NOTION_PROJECT_DS: ${{ secrets.NOTION_PROJECT_DS }}
      NOTION_USERS_DS: ${{ secrets.NOTION_USERS_DS }}
```

**Inputs** — none.

**Secrets**

| Secret | Purpose |
|--------|---------|
| `NOTION_SYNC_APP_ID` | Client ID of the GitHub App used to mint a token |
| `NOTION_SYNC_APP_KEY` | Private key of that GitHub App |
| `NOTION_TOKEN` | Notion integration token |
| `NOTION_TASK_DS` | Notion data source ID for tasks |
| `NOTION_PROJECT_DS` | Notion data source ID for projects |
| `NOTION_USERS_DS` | Notion data source ID for users |

**Prerequisites**

- A GitHub App installed on the repository (or organization) with access to issues. The shared
  workflow mints a short-lived token from it for the sync action.
- A Notion integration with access to the three data sources referenced by the `*_DS` secrets.

---

## PR Agent

Automated pull-request review using
[`the-pr-agent/pr-agent`](https://github.com/the-pr-agent/pr-agent).

**Caller example**

```yaml
name: PR Agent

on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]

permissions:
  contents: read
  issues: write
  pull-requests: write

jobs:
  review:
    uses: Gisat/env-github-workflows/.github/workflows/pr-agent.yml@main
    secrets:
      REQUESTY_API_KEY: ${{ secrets.REQUESTY_API_KEY }}
```

Do not add a caller-level `concurrency` group with `cancel-in-progress: true`: cancelling the
caller run also cancels the called review job and leaves a cancelled `review / pr_agent` check
run on the PR head, which PR-Agent counts as a CI failure. See
[Auto-approval](#auto-approval) for why the workflow serializes reviews instead.

Add `checks: read` and `statuses: read` to the caller's `permissions` when enabling
`auto_approve`; use `statuses: write` instead only when setting `require_ci: false` (write covers
the read and lets the workflow publish the `pr-agent/ci-deferred` status for PRs with no CI). Add
`checks: write` when enabling `publish_review_status` (write also covers the auto-approval read).
PR-Agent reads the reviewed head's CI through both the check-runs and the combined commit-status
API, and an explicit
`permissions:` block sets every unlisted scope to `none`, so omitting `statuses` makes the
combined-status call fail with `403 Resource not accessible by integration` and the CI gate reports
`status unavailable`. The shared workflow does not declare its own `permissions` block; it inherits
the token scopes from the job that calls it, so a plain review needs no checks or statuses access.
Grant only the scopes PR-Agent needs, and set them on the calling job; do not let a broad
workflow-level token reach PR-Agent, which processes untrusted PR text.

**Inputs**

| Input | Required | Default | Purpose |
|-------|----------|---------|---------|
| `max_inline_threads` | no | `3` | Maximum number of findings reported per review (PR-Agent's `num_max_findings`), which also bounds the inline threads posted. Must be a positive integer; the workflow fails before reviewing otherwise. |
| `auto_approve` | no | `false` | Submit an approving review when the gated checks pass. Opt-in: set to `true` to enable; keep `false` for review-only or shadow mode. When CI runs (PRs to the default branch), also call [`wait-for-checks.yml`](#wait-for-pr-checks) before the review so CI has finished; PRs with no CI skip it. |
| `require_ci` | no | `true` | Keep `true` when CI runs (PRs to the default branch) so the gate reads the finished CI. Set `false` for PRs with no CI (for example a stacked `next/*` base): the workflow publishes a visible `pr-agent/ci-deferred` success status so the gate passes and branch protection enforces CI. Only honored off the default branch; on the default branch the status is not published and auto-approval fails closed. `false` does not override pending or failing check runs. Requires `statuses: write`. |
| `max_changed_lines` | no | `300` | Maximum changed lines for auto-approval. Larger pull requests are reviewed but never auto-approved. |
| `publish_review_status` | no | `false` | Publish the merge recommendation as a separate `PR Agent - Review` check. Opt-in: set to `true` and grant `checks: write`. When enabled, the verdict is also shown in the review summary. |

> **PRs with and without CI:** call [`wait-for-checks.yml`](#wait-for-pr-checks) and keep
> `require_ci: true` when CI runs (PRs to the default branch), so the review starts after CI completes and the
> gate reads the finished result. Set `require_ci: false` only when the base has no CI (for example
> a stacked `next/*` PR): it publishes a visible `pr-agent/ci-deferred` status so the gate passes,
> while branch protection enforces CI on the merge. It does not claim CI ran and does not override a
> pending or failing check run. See
> [Deferring CI to branch protection](#deferring-ci-to-branch-protection).
>
> **Upgrade note:** `publish_review_status` previously defaulted to `true`. It now defaults to
> `false`, so an existing caller that relied on the `PR Agent - Review` check must set
> `publish_review_status: true` and grant `checks: write`; otherwise the check is no longer
> published.

**Secrets**

| Secret | Purpose |
|--------|---------|
| `REQUESTY_API_KEY` | API key for the Requesty router (`OPENAI_KEY` in the workflow) |

`GITHUB_TOKEN` is provided automatically; no secret is needed for it.

**Prerequisites**

- The caller must trigger on `pull_request`. The shared workflow's `concurrency` group and its
  skip condition read `github.event.pull_request`, which only exist for pull-request events.
- The caller must grant `contents: read`, `issues: write`, and `pull-requests: write`. Add
  `checks: read` and `statuses: read` when enabling `auto_approve`: the gate reads check runs and
  the combined commit status in `get_head_ci_status`. Use `statuses: write` instead of
  `statuses: read` only when setting `require_ci: false`; write covers the read and also publishes
  `pr-agent/ci-deferred` for PRs with no CI. Add `checks: write` when
  enabling `publish_review_status` (needed to publish the `PR Agent - Review` check; write also
  covers the auto-approval read). The shared workflow inherits the calling job's permissions, so a
  caller that grants only the three base scopes keeps the plain review behaviour.
- When `auto_approve` is enabled, call [`wait-for-checks.yml`](#wait-for-pr-checks) before the
  review job for PRs where CI runs (for example gate the wait job on `github.base_ref == github.event.repository.default_branch`).
  The wait job needs `actions: read`; it does not need the review job's scopes. PRs with no CI skip
  the wait and set `require_ci: false` instead.
- The repository or organisation must allow **GitHub Actions to create and approve pull requests**
  (Settings → Actions → General → Workflow permissions). Without it, PR-Agent reviews but cannot
  submit the approving review. For an organisation-wide GitHub App identity, extend the workflow to
  mint an App token instead of using `GITHUB_TOKEN`.

**Self-review.** This repository reviews its own pull requests with
`.github/workflows/pr-agent-self.yml`, which calls the shared workflow locally. It is the only
event-triggered workflow in this repository.

**Behaviour to be aware of**

- PRs from forks are skipped (`github.event.pull_request.head.repo.full_name == github.repository`).
- PRs opened by bots are skipped (`github.event.pull_request.user.type != 'Bot'`). A bot push to a
  human-authored PR is still reviewed, which lets Aider's fix trigger a fresh review.
- The default review step uses Claude Sonnet 5.5 at medium effort. If that step fails, a backup
  step retries with DeepSeek V4.1 Flash 1017 at high effort. Both steps use Grok 4.7 and Kimi
  K3.1 Pro as in-run fallback models.
- Pushes trigger a full `/review`, not an incremental `/review -i`. Incremental reviews only see
  the delta since the previous run and produced false positives that claimed surviving code had
  been removed.
- Reviews are serialized per pull request instead of cancelling a superseded run. A cancelled
  check run on the reviewed head is counted as a CI failure and cannot be removed, so
  `pr-agent.yml` waits for the in-flight review instead. A new push waits for the current review;
  a newer pending run replaces an older pending one.
- Every review posts findings inline. `persistent_inline_comments` fingerprints each finding and
  `persistent_finding_state` makes the model repeat still-open findings verbatim, so a finding
  that already has a thread is skipped instead of re-posted on later runs. A genuinely new finding
  opens a new thread. `max_inline_threads` caps findings per review, and therefore the threads
  posted.
- The review policy mirrors the local `/review` command: only security, performance, business
  logic, deploy safety, duplication, and dead-code tracks; style, naming, formatting, lint-only,
  and generic refactors are out of scope; findings must be high-confidence with a concrete
  trigger scenario.
- Each hunk is sent with up to 40 extra lines of preceding context, and PR-Agent may expand to
  the enclosing function. Earlier findings are kept in the prompt, and a human-resolved inline
  thread suppresses the same finding unless the code changes.
- Model, fallback models, and review thresholds are set through `CONFIG__*`, `PR_REVIEWER__*`
  and `GITHUB_ACTION_CONFIG__*` environment variables in the shared workflow. Adjust
  `CONFIG__MODEL` there if a repository should use a different model.
- Reviews run with a 500k-token per-call context. If a diff still exceeds that budget, PR-Agent
  splits it into up to 8 parallel chunk reviews and merges the results instead of dropping files.

**Auto-approval**

When `auto_approve` is true (opt-in), PR-Agent submits an approving review only when all of
these hold:

- the review is a full review, not an incremental one;
- every file was reviewed; no chunk failed and no file was truncated;
- CI on the reviewed head is green, or the PR has no CI and `require_ci: false` published
  `pr-agent/ci-deferred` (branch protection then enforces CI);
- the head is current with its base;
- all authors are human;
- no sensitive paths or risky changes were touched;
- the changed-line count is within `max_changed_lines`;
- the model risk level is `low`;
- the merge recommendation is `no_concerns_found`;
- there are no findings.

The model can veto an approval, but it cannot override a failed deterministic check. The approval
is withdrawn on every push and granted again only after a clean full re-review.

The CI gate reads the reviewed head through both the check-runs and the combined commit-status API,
so the caller must grant `checks: read` and `statuses: read` (`checks: write` also covers the read
when `publish_review_status` is enabled; use `statuses: write` instead of `statuses: read` only
when setting `require_ci: false`, because write also publishes `pr-agent/ci-deferred` for PRs with
no CI). If the status cannot be read (for example `statuses`
resolves to `none`, or the API returns 403), the gate reports `status unavailable` and the verdict
is `needs_review`, never `no_concerns_found`. The gate also treats any in-progress check run as
`pending`, so a review that runs while CI is still executing cannot approve. PR-Agent evaluates CI
once and does not re-evaluate when CI finishes.

A `cancelled` check run on the reviewed head is also counted as a failure. A check run cannot be
deleted, so one superseded run would veto auto-approval for that head SHA forever. For that
reason `pr-agent.yml` serializes reviews per pull request instead of cancelling an in-flight one:
a new push waits behind the current review, and a newer pending run replaces an older pending
one. Do not add a caller-level `concurrency` group with `cancel-in-progress: true`: cancelling
the caller run also cancels the called review job and recreates the cancelled check run. The same
applies to any other workflow that publishes check runs on the PR head; `pr-checks.yml` and
`aider-fix.yml` also serialize instead of cancelling.

Set `require_ci: false` only for a PR whose base has no CI (for example a `next/*` stack base).
The workflow publishes a visible `pr-agent/ci-deferred` success status before the review, so
PR-Agent's CI gate passes; branch protection still blocks the merge when a required CI check is
red. This does not override a pending or failing check run, so where CI runs (PRs to the default branch) keep
`require_ci: true` and call `wait-for-checks.yml` so the review starts after CI completes. PR-Agent
`0.51.0` has no setting to skip the gate, so the status is the supported way to express the
no-CI policy; it is visible in the PR checks list, not hidden. The review findings, human-author
check, sensitive-path/risk checks, changed-line cap, and staleness check still decide
auto-approval. Do not use `require_ci: false` unless branch protection requires the CI checks.

If a head SHA already has a cancelled check run from an earlier run, re-run that workflow run
(`gh run rerun <run-id>`, or **Re-run jobs** in the Actions UI) so its check run is replaced, or
push a new commit to create a new head SHA. Both paths are covered in the
[onboarding troubleshooting guide](docs/onboarding-new-repository.md#7-troubleshooting).

Because `pr-agent.yml` reads `github.event.pull_request` for its concurrency group, job condition,
and PR context, it only works on `pull_request` events. A `workflow_run` or `check_suite: completed`
caller has no `github.event.pull_request` and cannot drive the reusable workflow. Run
[`wait-for-checks.yml`](#wait-for-pr-checks) before the review job for PRs where CI runs: the review
then starts after CI completes, so auto-approval can succeed on the first pass without a
per-repository wait loop. Gate the wait on the base branch, and set `require_ci: false` for PRs with
no CI.

```yaml
name: PR Agent

on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]

permissions:
  contents: read
  issues: write
  pull-requests: write
  checks: read
  # statuses: write covers the read the CI gate needs and publishes pr-agent/ci-deferred
  # for PRs with no CI.
  statuses: write

# Do not add a caller-level concurrency group with cancel-in-progress: true. Cancelling this
# run also cancels the called pr-agent.yml job and leaves a cancelled `review / pr_agent` check
# run on the PR head. PR-Agent counts a cancelled check run as a CI failure and a check run
# cannot be deleted, so that head SHA could never auto-approve. pr-agent.yml serializes reviews
# per PR instead of cancelling them.

jobs:
  # PR Checks runs only on PRs to the default branch (main or master). Wait for it there;
  # stacked PRs (next/*) have no CI and skip the wait.
  wait-for-checks:
    if: ${{ github.base_ref == github.event.repository.default_branch }}
    permissions:
      actions: read
    uses: Gisat/env-github-workflows/.github/workflows/wait-for-checks.yml@main
    with:
      workflows: pr-checks.yml

  review:
    needs: wait-for-checks
    # Run even when the wait was skipped for a stacked PR.
    if: ${{ !cancelled() }}
    uses: Gisat/env-github-workflows/.github/workflows/pr-agent.yml@main
    with:
      auto_approve: true
      # default branch: CI runs, so require it (the wait above made it complete).
      # stacked: no CI, so publish pr-agent/ci-deferred and let branch protection enforce CI.
      require_ci: ${{ github.base_ref == github.event.repository.default_branch }}
    secrets:
      REQUESTY_API_KEY: ${{ secrets.REQUESTY_API_KEY }}
```

This one caller covers both cases. On PRs to the default branch the wait runs and `require_ci` is `true`, so
PR-Agent approves only after CI has finished and is green. On stacked PRs (`next/*`) the wait is
skipped, `require_ci` is `false`, and the published `pr-agent/ci-deferred` status lets the review
approve without CI while branch protection governs the stack trunk. PR-Agent's gate still vetoes on
a pending or failing check run and does not re-evaluate, which is why the wait is required wherever
CI runs. See [Deferring CI to branch protection](#deferring-ci-to-branch-protection) for the
no-CI case.

Publishing the merge recommendation as a separate `PR Agent - Review` check is opt-in
(`publish_review_status: true`, plus `checks: write` in the caller). It reports success for
`no_concerns_found`, neutral for `needs_review`, and failure for `changes_required`. PR-Agent
hardcodes that name, so it can look like a duplicate of the `review / pr_agent` Actions job. When
either `auto_approve` or `publish_review_status` is enabled, the verdict also appears in the
review summary; with both off, the review has no merge recommendation. Auto-approval is also off
by default; set `auto_approve: true` (and grant `checks: read` and `statuses: read`, or
`statuses: write` when `require_ci: false`) to enable the approving review.

---

## Wait for PR Checks

Waits for the caller's CI workflows to finish before a dependent job runs. It exists so
`pr-agent.yml` can auto-approve on the first pass: PR-Agent reads CI once, so a review that starts
concurrently with PR Checks sees `pending` and vetoes auto-approval. Call this workflow from the
same `pull_request` workflow and put the review job behind `needs:`; see the
[PR Agent](#pr-agent) auto-approval pattern. Run it only for PRs where CI runs (gate it on the base
branch); PRs with no CI skip it and set `require_ci: false`.

**Inputs**

| Input | Required | Default | Purpose |
|-------|----------|---------|---------|
| `workflows` | no | `pr-checks.yml` | Comma- or whitespace-separated workflow file names to wait for, for example `pr-checks.yml, codeql.yml`. Must be separate files from the caller; see the behaviour notes. |
| `timeout_seconds` | no | `1800` | Maximum total time to wait. On timeout the step warns and returns successfully so the review still runs. The job itself times out at 60 minutes. |
| `start_timeout_seconds` | no | `600` | How long to wait for a run to appear before treating the workflow as skipped (for example when path filters mean it never starts). |
| `poll_interval_seconds` | no | `15` | Seconds between status polls. |

**Outputs**

| Output | Purpose |
|--------|---------|
| `conclusion` | `success` when every waited-for workflow succeeded, `skipped` when at least one never started within `start_timeout_seconds` (path-filtered or absent), `failure` when at least one completed with another conclusion, `unknown` when the wait timed out. |

This output is available to callers that want to gate on CI; PRs with no CI skip the wait and use
`require_ci: false` on `pr-agent.yml` instead.

**Prerequisites**

- Call from a `pull_request` event; the head SHA comes from
  `github.event.pull_request.head.sha`, falling back to `github.sha`.
- Grant `actions: read` on the calling job. The shared workflow inherits the calling job's
  permissions and declares none of its own, so a plain review job's broader scopes do not reach the
  wait job.
- Do not add a caller-level `concurrency` group with `cancel-in-progress: true` to the workflow
  that calls PR Agent. Cancelling the caller run also cancels the called review job and leaves a
  cancelled `review / pr_agent` check run on the PR head, which PR-Agent counts as a CI failure.
  If a group is required, use a distinct name such as `pr-agent-wait-<number>` and keep
  `cancel-in-progress: false`.
- Call this wait only for PRs where CI runs (for example gate the wait job on
  `github.base_ref == github.event.repository.default_branch`). PRs with no CI skip it and set `require_ci: false`; the review can
  run immediately and branch protection is the CI gate. See
  [Deferring CI to branch protection](#deferring-ci-to-branch-protection).

**Behaviour to be aware of**

- Only completion is awaited, not success. A failed or timed-out wait still lets the dependent
  review run; `pr-agent.yml` then vetoes auto-approval on red or pending CI.
- A workflow with no run for the head SHA after `start_timeout_seconds` is treated as skipped
  (`conclusion: skipped`) rather than green, so path-filtered or absent workflows do not block the
  review but a caller gating on the output cannot mistake them for passing CI. All named workflows
  are polled on every tick, so one absent workflow does not delay the others. If the status query
  itself fails (for example a wrong workflow file name), the error is logged once and the workflow
  is still treated as skipped after `start_timeout_seconds`.
- Name only separate workflow files in `workflows`. Naming the caller file that runs this job makes
  the wait observe its own run, which cannot finish until the review does, so it times out. If the
  checks and the review are jobs in one caller file, use `needs:` on the checks job instead.
- This workflow does not replace `pr-checks.yml`; it only observes its run.

---

## Deferring CI to branch protection

PR-Agent 0.51.0's deterministic CI gate cannot be disabled directly. For a PR whose base has no
CI (for example a stacked `next/*` PR), set `require_ci: false`. Before the review, the workflow
publishes a visible `pr-agent/ci-deferred` success commit status on the PR head; PR-Agent's gate
then passes, while branch protection still blocks the merge when a required CI check is red.

`require_ci: false` only covers the "no CI at all" case. It does not override a pending or failing
check run, and PR-Agent does not re-evaluate, so a review that races CI still vetoes. Where CI runs
(PRs to the default branch), keep `require_ci: true` and call `wait-for-checks.yml` before the review so CI has
finished.

- **Prerequisite:** branch protection must require the CI checks. Without that, `require_ci: false`
  can let a red-CI PR merge on PR-Agent's approval alone.
- `require_ci: false` is honored only when the PR base is not the repository default branch. On the
  default branch the workflow does not publish the status, so auto-approval fails closed instead of
  masking a pending or red CI.
- Grant `statuses: write` on the job that calls `pr-agent.yml`; write also covers the read
  auto-approval needs.
- Keep the `wait-for-checks` job for PRs where CI runs, gated on the base branch. Skip it only for
  PRs with no CI, which set `require_ci: false`.
- The status is a policy marker, not a claim that CI ran. It appears in the PR checks list as
  `pr-agent/ci-deferred`.
- A cancelled check run still counts as a failure even with `pr-agent/ci-deferred`; that is why
  `pr-agent.yml`, `pr-checks.yml`, and `aider-fix.yml` serialize instead of cancelling.
- For a stack base such as `next/*` with no CI, `require_ci: false` is the right setting; there is
  no CI to require. The stack trunk's own branch protection governs its merge.

For PRs to the default branch, keep `require_ci: true` (the default) and call `wait-for-checks.yml` before the
review.

---

## Aider Fix

Applies fixes for PR-Agent review findings when a maintainer adds the `autofix` label. Add the
label after PR-Agent has posted its review; if there are no inline findings, the workflow comments
and stops. Aider edits only the pull request's changed, non-protected files; the workflow validates
the result, commits it, and pushes it back to the PR branch. Review and approval stay with PR-Agent.

**Caller example**

```yaml
name: Aider Fix

on:
  pull_request:
    types: [labeled]

permissions:
  contents: write
  issues: write
  pull-requests: write

jobs:
  fix:
    if: github.event.label.name == 'autofix'
    uses: Gisat/env-github-workflows/.github/workflows/aider-fix.yml@main
    secrets:
      REQUESTY_API_KEY: ${{ secrets.REQUESTY_API_KEY }}
      # Optional but recommended. A push made with GITHUB_TOKEN does not trigger new
      # workflow runs, so PR-Agent would not re-review the fix. Pass a fine-grained PAT
      # or a GitHub App token here.
      AIDER_PUSH_TOKEN: ${{ secrets.AIDER_PUSH_TOKEN }}
```

To use a GitHub App instead of a PAT, add `with: { use-app-token: true }` to the job and pass
`PR_BOT_APP_ID` and `PR_BOT_PRIVATE_KEY` as secrets.

**Inputs**

| Input | Required | Default | Purpose |
|-------|----------|---------|---------|
| `model` | no | `openai/anthropic/claude-sonnet-5-5` | Aider model in litellm form. |
| `api-base` | no | `https://router.requesty.ai/v1` | OpenAI-compatible API base URL. |
| `aider-version` | no | `0.86.2` | `aider-chat` version to install. |
| `label` | no | `autofix` | Label that triggers the fix. |
| `pr-agent-login` | no | `github-actions[bot]` | Login that authored the PR-Agent findings. Set this when PR-Agent posts as a GitHub App. |
| `pr-agent-marker` | no | `<!-- pr-agent-dedup:` | Hidden HTML marker a thread must contain to be treated as a PR-Agent finding. Set to an empty string to accept any thread authored by `pr-agent-login`. |
| `max-changed-lines` | no | `200` | Reject the fix if it changes more lines than this. |
| `max-review-effort` | no | `3` | Maximum PR-Agent review effort (1-5) that may be autofixed. |
| `use-app-token` | no | `false` | Mint a GitHub App token from `PR_BOT_APP_ID` and `PR_BOT_PRIVATE_KEY`. |

**Secrets**

| Secret | Required | Purpose |
|--------|----------|---------|
| `REQUESTY_API_KEY` | yes | Model API key; passed to Aider as `OPENAI_API_KEY`. |
| `AIDER_PUSH_TOKEN` | no | Fine-grained PAT or GitHub App token used for push and comments. Recommended so the push triggers PR-Agent. |
| `PR_BOT_APP_ID` | no | GitHub App ID when `use-app-token: true`. |
| `PR_BOT_PRIVATE_KEY` | no | GitHub App private key when `use-app-token: true`. |

`GITHUB_TOKEN` is provided automatically and is used as a fallback, but a push made with it does
not trigger new workflow runs.

**Prerequisites**

- The caller must trigger on `pull_request: labeled`; the shared workflow reads
  `github.event.pull_request`.
- The caller must grant `contents: write`, `issues: write`, and `pull-requests: write`.
- Create an `autofix` label in the repository. Optionally create a `hold` label to block the fix.
- The PR must be same-repository, non-draft, and not opened or labelled by a bot. The label must be
  added by a user with write access. A `hold` label blocks the fix.
- Aider is pinned by the `aider-version` input (default `0.86.2`).
- Use a dedicated Requesty key with a spend cap. The key is exposed to the Aider process.
- For `use-app-token: true`, the GitHub App needs Contents, Pull requests, and Issues write.

**Behaviour**

- Reads unresolved PR-Agent review threads authored by `pr-agent-login` that carry the
  `pr-agent-marker` marker, and classifies each one before writing the selected findings to a
  temporary findings file.
- Selects only `SUGGESTION` or `WARNING` findings that contain a concrete suggestion block, in
  editable non-protected files. CRITICAL, security/auth/data/deploy/API/concurrency findings,
  non-fix items (tests/docs/refactor), high review effort, and PRs with a security label are routed
  to humans.
- Posts the classification table as a PR comment before running Aider.
- Edits only the PR's changed, non-binary, non-protected files, capped at 40 files.
- Runs Aider with `--yes-always`, `--no-auto-commits`, `--no-auto-lint`, and `--no-auto-test`.
- Rejects the fix if it touches a protected path, deletes a file, changes a file outside the
  PR's editable list, or exceeds `max-changed-lines`.
- Commits with `fix: address PR-Agent review findings`, pushes to the PR head branch, comments
  with the diff stat, and removes the `autofix` label.
- Pins the checkout to the triggering head SHA and aborts without pushing if the PR branch moved
  during the run, so a concurrent author push is never overwritten.
- Does not approve, merge, resolve review threads, or run PR code. PR-Agent re-reviews the new
  commit; a separate thread resolver can clean up outdated PR-Agent threads.

**Autofix suitability**

The classifier is deterministic and conservative. A thread is selected for Aider only when all of
these hold:

- it is an unresolved thread authored by `pr-agent-login` with the `pr-agent-marker` marker;
- its path is in the PR's editable, non-protected file list;
- it is anchored to a line;
- its severity is `SUGGESTION` or `WARNING` and it contains a concrete `suggestion` block;
- it has no security, auth, data, deploy, migration, API, concurrency, dependency, or performance
  keywords;
- it is not a test/docs/refactor/architecture item;
- the PR has no security label;
- the PR's review effort is at most `max-review-effort` (default `3/5`).

Everything else is listed as `HUMAN` in the classification comment and left for a person. The
classifier is advisory; the protected-path, editable-file, size, and PR-Agent re-review guardrails
remain the safety boundary.

**Security**

Aider receives the model API key but not the repository write token: the checkout does not persist
credentials, and the token is supplied only to the push command. Protected paths and size limits
reduce the blast radius but do not eliminate prompt-injection risk. Set `pr-agent-login` to the
exact identity PR-Agent posts as, preferably a dedicated App, so unrelated workflow comments are not
treated as findings. The default `pr-agent-marker` (`<!-- pr-agent-dedup:`) also requires PR-Agent's
hidden inline-comment marker, so a review thread posted by another workflow that shares the
`github-actions[bot]` login is not treated as a finding. Set `pr-agent-marker` to an empty string
only when the PR-Agent version in use does not append markers. Use a dedicated GitHub App or
fine-grained PAT for the push token, keep `contents: write` scoped to this job, and set a spend cap
on the Requesty key.

---

## PR Checks

Lint, format check, test, and Docker build for Node.js projects.

**Caller example**

```yaml
name: PR Checks

on:
  pull_request:
    # PR Checks runs for PRs to the default branch only. Set `branches` to your default branch
    # (`main` or `master`); workflow triggers cannot use expressions. Stack layers targeting
    # next/* intentionally have no CI; PR-Agent's require_ci: false handles their auto-approval.
    branches: [main]

permissions:
  contents: read
  actions: write

jobs:
  checks:
    uses: Gisat/env-github-workflows/.github/workflows/pr-checks.yml@main
    with:
      node-version: '22'
      run-docker-build: false
```

**Inputs**

| Input | Type | Default | Purpose |
|-------|------|---------|---------|
| `node-version` | string | `lts/*` | Node.js version for `actions/setup-node` |
| `run-lint` | boolean | `true` | Run the `lint` job |
| `run-format-check` | boolean | `true` | Run the `format-check` job |
| `run-test` | boolean | `true` | Run the `test` job |
| `run-docker-build` | boolean | `true` | Run the `docker-build` job |
| `docker-image-tag` | string | `local/app:test` | Local tag for the built image |

**Secrets** — none.

**Prerequisites**

- `package-lock.json` committed (`npm ci` is used).
- `package.json` scripts named exactly `lint`, `format:check`, and `test`.
- A `Dockerfile` at the repository root when `run-docker-build` is left enabled.
- The caller must grant `contents: read` and `actions: write` (`actions: write` is required by the
  `type=gha` Docker cache).

**Behaviour to be aware of**

- Runs are serialized for the same PR ref instead of cancelling an in-flight run. A cancelled run
  leaves `cancelled` check runs on the PR head, and PR-Agent's auto-approval CI gate counts them
  as failures; check runs cannot be deleted. A new push waits for the in-flight run, and only the
  latest pending run is kept.
- PR Checks is intentionally limited to the default branch for stacked pull requests. Stack layers
  targeting `next/*` have no CI run; set `require_ci: false` in the PR Agent caller for those
  layers. See [Deferring CI to branch protection](#deferring-ci-to-branch-protection).

---

## Release

Semantic release plus a GHCR image build, driven by conventional commits.

**Caller example**

```yaml
name: Release

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: write
  issues: write
  pull-requests: write
  packages: write
  actions: write

jobs:
  release:
    uses: Gisat/env-github-workflows/.github/workflows/release.yml@main
    secrets:
      DEPLOY_KEY: ${{ secrets.DEPLOY_KEY }}
```

**Inputs**

| Input | Type | Default | Purpose |
|-------|------|---------|---------|
| `node-version` | string | `lts/*` | Node.js version for `actions/setup-node` |

**Secrets**

| Secret | Purpose |
|--------|---------|
| `DEPLOY_KEY` | SSH deploy key with write access to the calling repository |

`GITHUB_TOKEN` is provided automatically and is used for the GitHub release and the GHCR push.
The caller must grant `contents`, `issues`, `pull-requests`, `packages`, and `actions` write.

**Prerequisites**

- `package.json` with a `build` script.
- `"private": true` in `package.json` if the package must not be published to npm
  (`@semantic-release/npm` skips publishing in that case).
- A `Dockerfile` at the repository root for the image build.
- Conventional commit messages (`feat:`, `fix:`, …) on `main`.
- A `.releaserc.json` (or equivalent semantic-release config). The workflow expects the exec
  plugin to write `.release-version`, which it then reads:

  ```json
  {
    "branches": ["main"],
    "tagFormat": "v${version}",
    "plugins": [
      ["@semantic-release/commit-analyzer", { "preset": "conventionalcommits" }],
      ["@semantic-release/release-notes-generator", { "preset": "conventionalcommits" }],
      "@semantic-release/changelog",
      "@semantic-release/npm",
      [
        "@semantic-release/git",
        {
          "assets": ["package.json", "package-lock.json", "CHANGELOG.md"],
          "message": "chore(release): ${nextRelease.version} [skip ci]\n\n${nextRelease.notes}"
        }
      ],
      [
        "@semantic-release/exec",
        { "prepareCmd": "echo ${nextRelease.version} > .release-version" }
      ],
      "@semantic-release/github"
    ]
  }
  ```

- A deploy key is required because the workflow checks out with `ssh-key` and semantic-release
  pushes the version bump and changelog commit back to `main`.

**Behaviour to be aware of**

- When the caller runs on `push` to `main`, semantic-release creates the release and then
  builds/pushes `ghcr.io/<owner>/<repo>` with semver and `latest` tags.
- When the caller runs on `workflow_dispatch`, no release is created. The workflow reuses the
  latest `v*` tag and only (re)builds the image if that tag does not already exist in GHCR.
- Images are pushed to `ghcr.io/${{ github.repository }}`; the package must allow the
  repository's `GITHUB_TOKEN` to write to it.
- For a stack of dependent pull requests that should produce a single release, see
  [Stacked pull requests with releases (release train)](#stacked-pull-requests-with-releases-release-train).

---

## Stacked pull requests with releases (release train)

Use a release train when a stack of dependent pull requests should produce **one** release, not
one release per merged layer. The stack targets a long-lived integration branch (for example
`next` or `release/<name>`) instead of `main`. Nothing triggers a release while layers merge into
that branch. When the whole train is ready, a single promotion pull request merges the
integration branch into `main`, and the existing `push` trigger on `main` creates the release.

```text
feat/ui    → PR #3 (base: feat/api)
feat/api   → PR #2 (base: feat/core)
feat/core  → PR #1 (base: next)          ← stack trunk
next       → promotion PR → main         ← only this merge triggers Release
```

The [Release](#release) caller stays exactly as shown above:
`on: push: branches: [main]`. Do not add `pull_request` or other triggers to `release.yml`;
triggers belong in the caller.

**How to set it up**

1. Create the integration branch from `main` (for example `next`). Protect it like `main` if it
   must gate merges.
2. Start the stack with the integration branch as its trunk:

   ```bash
   gh stack init --base next core
   ```

   On the GitHub website, create the bottom pull request against `next`; each higher pull request
   targets the branch below it. Stacks must stay in the same repository; cross-fork stacks are
   not supported.
3. Let the layers merge into `next` in order. GitHub evaluates stacked pull requests against the
   stack base, so configure required reviews, status checks, and CODEOWNERS for `next` (or at
   least for the promotion pull request).
4. When the train is complete, open one promotion pull request `next → main` and merge it. That
   merge is the only event that triggers the Release workflow.
5. Keep `next` in sync with `main` (merge or rebase `main` into it) so the promotion pull request
   stays mergeable.

**semantic-release and the promotion merge**

The Release workflow derives the version from the commits that land on `main`:

- **Merge commit or rebase:** the individual conventional commits from the stack land on `main`
  and are analysed normally.
- **Squash:** the promotion pull request collapses to one commit on `main`, so its title must be
  a conventional commit (for example `feat: add …` or `fix: …`). The individual layer commits
  are collapsed and not analysed.

Use a merge commit or rebase when the stack's `feat`/`fix` history should drive the version bump;
use squash only when the promotion pull request title fully describes the release.

**Trade-offs**

- Adds an integration branch and a promotion pull request to the process.
- `next` must be kept current with `main`, otherwise the promotion pull request accumulates
  conflicts.
- Only work merged through the promotion pull request is released. A stack merged directly into
  `main` still triggers a release per merge, because that is what the `push` trigger sees.

---

## Renovate

Dependency updates are handled by [Renovate](https://docs.renovatebot.com/) through
`renovate.json` at the repository root. Renovate is not a workflow and is not inherited from this
repository: each consuming repository installs the Renovate app (or a self-hosted runner) and
commits its own `renovate.json`. This repository's config keeps the actions and container images
used by the shared workflows current. For the full new-repository checklist, see
[`docs/onboarding-new-repository.md`](docs/onboarding-new-repository.md).

Renovate updates:

- repository actions referenced as `owner/repo@ref`, including commit-SHA pins that carry a
  same-line version comment (for example `actions/checkout@<sha> # v7`);
- digest-pinned container actions such as
  `uses: docker://pragent/pr-agent:0.51.0-github_action@sha256:...`, updating the tag and digest
  together (Dependabot cannot update `docker://` references);
- `FROM` images in Dockerfiles and service images in Compose files through its `docker` manager.

Minimal config for a consuming repository:

```json
{
  "$schema": "https://docs.renovatebot.com/renovate-schema.json",
  "extends": ["config:recommended"]
}
```

Notes:

- Install the [Mend Renovate app](https://github.com/apps/renovate) (or run Renovate yourself)
  with permission to open pull requests. A config file alone does nothing.
- Renovate reads the config from the repository's default branch, so commit `renovate.json` there.
- Pin `uses:` container references to a tag plus digest, not a bare digest, so Renovate can follow
  the release line and update both parts together.

---

## Maintenance

- Change a workflow here only. Consuming repositories reference it directly, so no copies exist
  to keep in sync.
- Treat the `on: workflow_call` interface (inputs and secrets) as a contract. Adding optional
  inputs is safe; renaming or removing them breaks callers.
- Never add real secret values to a workflow file. Reference them as `${{ secrets.NAME }}` and
  document the name in the tables above.
- Keep these workflows `workflow_call`-only. Do not add `push`, `pull_request`, `schedule`, or
  `workflow_dispatch` triggers here; triggers belong in the caller workflows.
