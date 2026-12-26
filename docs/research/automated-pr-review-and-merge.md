# Automated PR review, approval, and merge

**Status:** Research
**Date:** 2026-12-02
**Scope:** Gisat organisation — shared workflows in `Gisat/env-github-workflows`
**Question:** How to review, approve, and merge most pull requests automatically while flagging only some for human review.

---

## 1. Executive summary

The organisation already has the right foundation: `pr-agent.yml` reviews every pull request with PR-Agent
and `pr-checks.yml` runs lint, format, test, and Docker build. The missing piece is not another review tool;
it is an **approval and merge control plane**.

Recommended architecture:

> PR-Agent reviews the PR → deterministic checks decide `no_concerns_found` → PR-Agent approves →
> GitHub auto-merge and merge queue merge. Anything not clean gets **no approval**, is labelled
> `needs-human-review`, and waits for a person.

This gives exactly "approve and merge most, flag some for humans". The AI can only make the verdict
*more cautious*; deterministic checks cannot be overridden by the model.

**Critical version finding (addressed):** the shared workflow was pinned to
`the-pr-agent/pr-agent@v0.49.0`, where gated auto-approval is not functional: the auto-approve call is
commented out and the supporting settings (`publish_merge_recommendation_status`, `max_changed_lines`,
`enable_risk_checks`, `sensitive_paths`) do not exist. It now runs the `v0.51.0` `github_action` runtime
image pinned by digest (`sha256:94c7134dc1d6addde4e3d62738d6076996e3cf0ef561fc5e15eb72d46667e2dd`),
which adds them. **v0.51.0 is required before enabling auto-approval.**

---

## 2. Current state

| Piece | File | Current behaviour |
|---|---|---|
| AI review | `.github/workflows/pr-agent.yml` | Reviews PRs with Meta Muse Ember 1.1 at xhigh effort, falling back through separate workflow steps to DeepSeek V4.1 Flash 1017 then 1214 at xhigh effort, with large-PR chunking. Auto-approval is opt-in and disabled by default. Skips forks and bots. Uses full `/review` on push (incremental `/review -i` only sees the delta and produced false positives). Every review posts findings inline up to `max_inline_threads`; `persistent_inline_comments` plus `persistent_finding_state` deduplicate existing findings so later runs do not re-post a finding that already has a thread. Pinned by runtime image digest (`v0.51.0`). |
| CI | `.github/workflows/pr-checks.yml` | Lint, format check, test, Docker build. |
| Release | `.github/workflows/release.yml` | semantic-release on push to `main`. |
| Stacked PRs | `README.md` | Documents `gh stack` / release train (Graphite-style). |
| Renovate | `README.md` | Per-repository `renovate.json`. |

Gaps:

- No approval step.
- No auto-merge.
- No merge queue.
- No risk-based routing or human-triage label.
- No sequence between CI and review, which matters for auto-approval (see §5.3).

---

## 3. Control model

```text
PR opened / updated
  │
  ├─ CI: pr-checks + security scans  (required checks)
  │
  ├─ PR-Agent full review (after CI passes)
  │    deterministic checks:
  │      • CI on reviewed head is green
  │      • head is current with base
  │      • all authors are human
  │      • no sensitive paths / risky changes
  │      • changed lines <= max_changed_lines
  │    model checks (veto only):
  │      • merge recommendation
  │      • risk level
  │
  ├─ verdict = no_concerns_found  → PR-Agent submits APPROVE
  │                                → triage arms auto-merge
  │
  └─ verdict = needs_review / changes_required
                                   → no approval
                                   → label needs-human-review
                                   → request reviewers
                                   → human decides

Required checks + required approval satisfied
  → merge queue (runs checks again on merge_group)
  → main
```

Key properties:

- The AI can only make the verdict more cautious, never override a failed deterministic check.
- The approval is the gate. A PR without it cannot merge when the ruleset requires 1 approval.
- The approval is withdrawn on every push and re-granted only after a clean **full** review.
- Humans are flagged, not blocked from overriding.

---

## 4. Tool options

| Tool | Role | Approval | Merge | Fit for Gisat |
|---|---|---|---|---|
| **PR-Agent / Qodo Merge OSS** (already installed) | AI review + deterministic risk checks + merge verdict | **Yes**, gated auto-approval (`config.enable_auto_approval`) | Never merges | **Best first move.** No new vendor; uses the existing Requesty key. |
| **GitHub native** | Rulesets, required approvals, required checks, required reviewers, merge queue, auto-merge | — | Yes | **Required foundation.** Do this regardless of AI tool. |
| **GitHub Copilot code review** | Native AI review | **Yes**, optional approving reviews, path-scoped | Via auto-merge | Good if the organisation already pays for Copilot; approvals are off by default. |
| **CodeRabbit** | Managed AI review | **Yes**, Automatic Approvals + `max_merge_risk` | Triage merge rules | Strong managed alternative; adds a vendor and cost. |
| **Graphite** | Stack-aware merge queue + AI review + automations | Not its focus | Yes | Attractive because the README already documents `gh stack`. |
| **Qodo Merge commercial** | PR Triage, Merge Risk, cross-repo review | Yes | Triage | If the OSS PR-Agent setup is outgrown. |
| **Danger JS** | Policy-as-code (tests, changelog, size) | No | No | Useful complement, not an approver. |
| **Dependabot / Renovate** | Dependency PRs | No | Yes | Needs a separate bot flow; PR-Agent will not approve bots. |

---

## 5. Recommended setup

### 5.1 Upgrade PR-Agent to v0.51.0+ (done)

The pinned version could not auto-approve. The workflow now runs the `v0.51.0` `github_action`
runtime image pinned by digest in `.github/workflows/pr-agent.yml`:

```yaml
uses: docker://pragent/pr-agent@sha256:94c7134dc1d6addde4e3d62738d6076996e3cf0ef561fc5e15eb72d46667e2dd
```

The action wrapper (`the-pr-agent/pr-agent@<sha>`) is only `FROM pragent/pr-agent:github_action`,
a rolling tag, so the digest pin is what actually freezes the code that runs. The wrapper's only
extra behaviour is mapping the optional `artifact_path` / `artifact_instructions` inputs to env vars.

v0.51.0 includes `enable_auto_approval`, `require_merge_recommendation`,
`publish_merge_recommendation_status`, `max_changed_lines`, `enable_risk_checks`, and `sensitive_paths`.

### 5.2 Enable gated auto-approval in `pr-agent.yml`

> **Update (2026-12-09; line cap raised to `500` on 2026-12-26):** the implemented policy sets
> `max_changed_lines` to `500` (previously `400`), adds `max_changed_files` (default `20`), pins
> `sensitive_paths` to the PR-Agent defaults plus Gisat infra paths, and adds deterministic
> `extra_risky_shapes`. PRs above either size cap are labelled `needs-human-review` and are never
> auto-approved. Raise the line cap only while tracking escape rate, override rate, and review
> coverage; do not raise it further without that data.

Add `checks: read` and `statuses: read` for auto-approval (`checks: write` when also publishing the
review check, as below; PR-Agent reads CI through both the check-runs and the combined commit-status
API) and these environment variables:

```yaml
permissions:
  contents: read
  issues: write
  pull-requests: write
  checks: write            # publish the review check; also covers the CI read
  statuses: read           # read the combined commit status (403 without it)

env:
  # --- gated auto-approval ---
  CONFIG__ENABLE_AUTO_APPROVAL: "true"
  PR_REVIEWER__REQUIRE_MERGE_RECOMMENDATION: "true"
  PR_REVIEWER__REQUIRE_RISK_ASSESSMENT: "true"
  PR_REVIEWER__PUBLISH_MERGE_RECOMMENDATION_STATUS: "true"   # exposed as publish_review_status
  PR_REVIEWER__MAX_CHANGED_LINES: "500"     # host-only; 500 is the current ceiling
  PR_REVIEWER__ENABLE_RISK_CHECKS: "true"

  # auto-approval requires a FULL review; incremental reviews cannot approve
  GITHUB_ACTION_CONFIG__PUSH_COMMANDS: '["/review"]'
```

Notes:

- `CONFIG__ENABLE_AUTO_APPROVAL` and `MAX_CHANGED_LINES` are **host-only**; a repository
  `.pr_agent.toml` cannot turn them on. That is a security feature.
- `sensitive_paths` already covers `.github/workflows/**`, lockfiles, Dockerfiles, Terraform,
  migrations, `.pr_agent.toml`, and more. If org-specific paths are added, the list **replaces** the
  default, so repeat the defaults or keep them in sync.
- `publish_merge_recommendation_status` publishes a check named `PR Agent - Review`:
  `no_concerns_found` → success, `needs_review` → neutral, `changes_required` → failure. PR-Agent
  hardcodes that name, so it can look like a duplicate of the Actions job (`review / pr_agent`).
  The shared workflow exposes it as the `publish_review_status` input (default `false`, opt-in);
  this repository sets it to `false`. The verdict also appears in the review summary when either
  `auto_approve` or `publish_review_status` is enabled.
- **Do not make `PR Agent - Review` a required check** unless it is also published on
  `merge_group`. A required check that never runs on the merge group will stall the queue. Use
  required **approvals** as the gate instead.

### 5.3 Sequence review after CI (critical)

PR-Agent's `CI on reviewed head` check fails closed while CI is still running. If review and CI start in
parallel, PR-Agent will almost never reach `no_concerns_found`. In the caller:

```yaml
jobs:
  checks:
    uses: Gisat/env-github-workflows/.github/workflows/pr-checks.yml@main
    # ...

  review:
    needs: checks
    uses: Gisat/env-github-workflows/.github/workflows/pr-agent.yml@main
    secrets:
      REQUESTY_API_KEY: ${{ secrets.REQUESTY_API_KEY }}
```

If the checks and the review live in separate caller workflows (the onboarding layout), `needs`
cannot cross workflow files. Call
[`wait-for-checks.yml`](../../.github/workflows/wait-for-checks.yml) before the review job instead.
Do not trigger `pr-agent.yml` from `workflow_run`/`check_suite: completed`: the reusable workflow
reads `github.event.pull_request` for its concurrency group, job condition, and PR context, and
those events carry no pull-request payload.

### 5.4 Branch ruleset + merge queue

On `main` (or an org-level ruleset for all repositories):

- Require a pull request before merging.
- **Required approvals: 1** — PR-Agent's approval satisfies it for clean PRs.
- **Dismiss stale approvals when new commits are pushed** — mandatory for safe auto-approval.
- Require conversation resolution.
- Require status checks: `lint`, `format-check`, `test`, `docker-build`, plus CodeQL / dependency review
  if used.
- Require merge queue.
- Block force pushes.
- Optional: **Required reviewers** by file pattern (up to 15 teams) for sensitive paths such as
  `.github/workflows/**`, `infra/**`, `migrations/**`, `helm/**`. This is native and works at
  organisation level on Team/Enterprise plans.
- Optional: **Require workflows to pass before merging** at organisation level, pointing at the shared
  PR Checks workflow.

Merge queue wiring:

- Callers of `pr-checks.yml` must add `merge_group` to `on:`. Otherwise the required checks never report
  and the queue times out.
- **Do not** add `merge_group` to `pr-agent.yml`; PR-Agent has no pull-request context there.
- Merge queue settings to start: build concurrency 2–4, status timeout 60 minutes, merge limits 1–5.

```yaml
# caller
on:
  pull_request:
    branches: [main]
  merge_group:
```

### 5.5 Auto-merge and human triage

With `publish_review_status: true` (opt-in), add a triage job after PR-Agent (either in
`pr-agent.yml` or a small reusable workflow) that reads the `PR Agent - Review` check for the PR head
SHA. When it is `false`, read the verdict from the PR review instead:

- `success` → add `automerge` label, remove `needs-human-review`, arm auto-merge.
- `neutral` / `failure` / missing → add `needs-human-review`, remove `automerge`, request reviewers, and
  comment with the reason.

Arm auto-merge with:

```bash
gh pr merge --auto --squash "$PR_URL"
```

`--auto` waits for required checks and approvals, and with a required merge queue it adds the PR to the
queue when ready. Skip drafts, forks, and a `hold` label.

For human-approved risky PRs, either:

- let the human click **Merge when ready**, or
- add a `pull_request_review` workflow that arms auto-merge when a human approves and the `automerge`
  label is present.

**Important GitHub Actions detail:** events created by `GITHUB_TOKEN` do not trigger new workflow runs
(except a few `pull_request` activity types). So if the triage job adds a label with `GITHUB_TOKEN`, a
`labeled`-triggered auto-merge workflow will **not** run. Either arm auto-merge directly in the triage job,
or use a GitHub App token / PAT for the label. The direct approach is simpler.

### 5.6 Token and identity

Two options:

**Option A — simplest (pilot):** keep `GITHUB_TOKEN` and enable, in repository or organisation Actions
settings:

> **Allow GitHub Actions to create and approve pull requests**

Without it, GitHub returns `GitHub Actions is not permitted to approve pull requests`. On organisation-owned
repositories the organisation may force this off, and fork PRs get a read-only token anyway.

**Option B — recommended for organisation-wide:** create a dedicated GitHub App (`gisat-pr-bot`) with
`contents: read`, `pull-requests: write`, `checks: write`, `commit statuses: read`, `issues: write`,
mint a token with `actions/create-github-app-token`, and pass it as `GITHUB_TOKEN` to PR-Agent. This
is attributable, revocable, independent of the repository setting, and works across repositories.
Add optional secrets `PR_BOT_APP_ID` / `PR_BOT_PRIVATE_KEY` to the shared workflow contract and
document them in `README.md`.

If the app token cannot call `GET /user`, set `GITHUB__AGENT_LOGIN=<app-slug>[bot]`.

Also ensure the bot can dismiss reviews if the ruleset restricts who can dismiss; otherwise it cannot
withdraw a stale approval.

### 5.7 Bot and Renovate PRs

PR-Agent skips bots (`sender.type != 'Bot'`) and its `Human authors` deterministic check fails closed for
bot authors, so **Renovate PRs will never be auto-approved by PR-Agent**. Handle them separately:

- Use Renovate `automerge` for patch/minor after CI; route major updates to humans.
- Either add the Renovate bot to the ruleset bypass list for required approvals (only acceptable if CI and
  `dependency-review-action` are required), or use a dedicated bot approval for patch/minor.
- Require dependency review / lockfile checks for all dependency PRs.

---

## 6. Recommended tiers

| Tier | Examples | Route |
|---|---|---|
| **T0 — trivial** | docs, comments, formatting, test-only | CI → PR-Agent → auto-approve/auto-merge |
| **T1 — normal** | small feature/fix, ≤500 changed lines and ≤20 files, no sensitive paths | CI → PR-Agent → auto-approve/auto-merge |
| **T2 — sensitive** | `.github/workflows/**`, infra, migrations, auth, secrets, lockfiles, Dockerfiles | No auto-approval; required team reviewer + human |
| **T3 — large/risky** | >500 changed lines or >20 files, model risk medium/high, security label, failed/partial review | `needs-human-review` |
| **T4 — dependency bots** | Renovate patch/minor | Separate bot flow; major → human |

This is mostly enforced automatically by PR-Agent's deterministic checks; the tiers explain the policy to
the team.

---

## 7. Rollout plan

**Phase 0 — Shadow (2–4 weeks)**

- Upgrade PR-Agent to v0.51.0.
- Enable `require_merge_recommendation`, `require_risk_assessment`, `enable_risk_checks`. Keep
  `publish_merge_recommendation_status` on only if you need a SHA-scoped check; it is exposed as
  `publish_review_status` (default `false`, opt-in).
- Keep `enable_auto_approval=false`.
- Add triage labels and compare AI verdicts against human decisions.
- Measure false negatives (AI said clean, human found a problem).

**Phase 1 — Pilot (1–2 repositories, 2–4 weeks)**

- Enable `enable_auto_approval=true`.
- Required approvals = 1, dismiss stale approvals, auto-merge, merge queue.
- Start with `max_changed_lines=500` and `max_changed_files=20` (the implemented policy; see §5.2),
  sensitive paths default plus Gisat infra paths.
- Use a dedicated bot identity.
- Review every auto-merge for the first weeks.

**Phase 2 — Organisation-wide**

- Org rulesets for approvals, checks, required reviewers, and merge queue.
- Org-level PR-Agent settings repository (`global_settings_repo=pr-agent-settings`) so configuration is
  consistent.
- GitHub App identity across repositories.
- Renovate flow.

**Phase 3 — Optimise**

- Tune `max_changed_lines`, sensitive paths, and thresholds.
- Add Danger/policy checks if needed.
- Evaluate CodeRabbit, Copilot, or Graphite only if managed risk scoring, a second AI opinion, or a
  stack-aware merge queue is needed.

---

## 8. Metrics to track

- Auto-approval rate (PRs approved by PR-Agent / eligible PRs).
- Auto-merge rate and time-to-merge.
- Human-review rate and queue age.
- **Override rate** (human approves a `needs_review` PR) — indicates whether the AI is too strict.
- **Escape rate** (revert/incident within 7 days of an auto-merged PR) — indicates whether it is too loose.
- Review cost per PR (full re-review on push is the main cost driver).

---

## 9. Risks and guardrails

| Risk | Mitigation |
|---|---|
| Prompt injection in a malicious PR | Deterministic checks cannot be overridden; sensitive paths always flagged; forks skipped; full review only; separate bot identity |
| AI false negative | Start in shadow mode; `max_changed_lines`; required reviewers for sensitive paths; human override always possible |
| Stale approval after a push | "Dismiss stale approvals" ON; PR-Agent withdraws its own approval on push |
| Bot approves its own PR | GitHub prevents self-approval; use a dedicated bot identity |
| `GITHUB_TOKEN` cannot approve | Enable the Actions setting or use a GitHub App token |
| Merge queue stalls | Required checks must run on `merge_group`; if `PR Agent - Review` is enabled, do not require it unless it is also published there |
| Incremental review cannot auto-approve | Use full `/review` on push, or accept manual final review |
| Review runs before CI | Sequence `review` with `needs: checks` |
| Label-triggered workflow does not fire | `GITHUB_TOKEN`-created events do not trigger workflows; arm auto-merge directly or use an App token |
| Cost blow-up | Full review on every push; keep auto-approval scoped to small PRs; `skip_unchanged_diff`; consider review only on `ready_for_review` and pushes |

---

## 10. When to choose something else

- **Copilot code review** — if the organisation already pays for Copilot and wants native approvals with
  path-based controls. Approvals are off by default; enable them per organisation or repository.
- **CodeRabbit** — if a managed product with `max_merge_risk`, Automatic Approvals, and Triage merge rules
  is preferred over tuning PR-Agent.
- **Graphite** — if stacked PRs are common; its merge queue is stack-aware. The repository already
  documents `gh stack`, so this is a natural fit if the team standardises on Graphite.
- **Qodo Merge commercial** — if PR Triage, Merge Risk, cross-repo review, and managed rule mining are
  wanted.
- **Danger JS** — for deterministic policy checks (changelog, tests, PR size) that should block regardless
  of AI.

---

## 11. Concrete next actions

1. Upgrade `pr-agent.yml` to `the-pr-agent/pr-agent@v0.51.0` — done; now pinned by runtime image digest.
2. Add `checks: read` and `statuses: read` for auto-approval, `checks: write` for the review-status
   check, and the gated auto-approval environment variables.
3. Change push review from `/review -i` to `/review` (or accept manual final approval) — done;
   push reviews are now full reviews.
4. Sequence `review` after `checks` in every caller.
5. Add the triage job (approve/auto-merge vs `needs-human-review`).
6. Enable a ruleset: 1 approval, dismiss stale, required checks, merge queue, required reviewers for
   sensitive paths.
7. Add `merge_group` to `pr-checks` callers.
8. Run Phase 0 in shadow mode for 2–4 weeks before enabling auto-approval.

---

## 12. References

- PR-Agent gated auto-approval and merge recommendation:
  <https://github.com/The-PR-Agent/pr-agent/blob/main/docs/docs/commands/review.md>
- PR-Agent configuration reference:
  <https://github.com/The-PR-Agent/pr-agent/blob/main/pr_agent/settings/configuration.toml>
- PR-Agent v0.51.0 release:
  <https://github.com/The-PR-Agent/pr-agent/releases/tag/v0.51.0>
- GitHub auto-merge:
  <https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/incorporating-changes-from-a-pull-request/automatically-merging-a-pull-request>
- GitHub merge queue:
  <https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/configuring-pull-request-merges/managing-a-merge-queue>
- GitHub rulesets (available rules, required reviewers, required workflows):
  <https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets>
- GitHub Copilot code review (approvals, path controls):
  <https://docs.github.com/en/copilot/how-tos/agents/copilot-code-review/use-code-review>
- CodeRabbit Automatic Approvals:
  <https://docs.coderabbit.ai/pr-reviews/automatic-approvals>
- CodeRabbit approval policies (risk limits and Triage merges):
  <https://docs.coderabbit.ai/pr-reviews/approval-policies>
- Graphite merge queue:
  <https://graphite.com/docs/graphite-merge-queue>
- `GITHUB_TOKEN` approval limitation:
  <https://docs.github.com/en/actions/concepts/security/github_token>
