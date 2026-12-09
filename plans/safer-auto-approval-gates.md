# Plan: Safer auto-approval gates

## Context

PR-Agent's only size gate for auto-approval is `max_changed_lines` (added + removed lines),
default 300 in this repository. Research on code review converges on ~200–400 changed lines as
the useful range (SmartBear/Cisco: defect discovery per hour falls above ~300 and drops sharply
above 500; Google: ~100 lines typical, ~1000 too large). The safest way to allow slightly larger
PRs is therefore a modest ceiling plus additional deterministic gates, not a large line cap.

Implemented policy:

- `max_changed_lines`: 300 -> 400 (400 is the ceiling; do not raise further without data).
- New `max_changed_files` (default 20) bounds file spread, which a line cap alone misses.
- Deterministic risky-shape patterns veto auto-approval (destructive SQL, TLS verification off,
  force push, pipe-to-shell, `--no-verify`, `chmod 777`, `rm -rf /`).
- Pinned `sensitive_paths`: PR-Agent's 0.51.0 defaults plus Gisat infra paths (`infra/`, `helm/`,
  `charts/`, `k8s/`, `kubernetes/`, `deploy/`, `ansible/`, `secrets/`, `*.pem`, `*.key`, `.env*`).
- PRs above either size cap are labelled `needs-human-review` (best effort) and are never
  auto-approved; the review still runs. The label is also a gate: auto-approval stays disabled
  while it is present, so a human can force review and a shrunk PR is not auto-approved behind a
  stale label. A human clears it after review.
- Metrics to track before any further cap change: escape rate (revert/incident within 7 days),
  override rate, and review coverage (files dropped/truncated).

## Changes

1. `.github/workflows/pr-agent.yml`
   - Raise `max_changed_lines` default to 400 and document it as the ceiling.
   - Add `max_changed_files` input (default 20).
   - Validate all three numeric inputs as positive integers.
   - Add a pre-review step that reads the PR's `changed_files`, `additions`, and `deletions`,
     computes `within_cap`, and fails closed on API/parse errors (missing/null fields are not
     coerced to zero).
   - Gate `CONFIG__ENABLE_AUTO_APPROVAL` (per run) on `within_cap`; keep the merge
     recommendation and risk assessment enabled so the verdict is still computed.
   - Gate `pr-agent/ci-deferred` on `within_cap`.
   - Honor `needs-human-review` as a gate: the size step disables auto-approval while the label is
     present, so a human can force review and a stale label from an earlier oversized run keeps
     the PR gated until cleared.
   - Add `PR_REVIEWER__SENSITIVE_PATHS` and `PR_REVIEWER__EXTRA_RISKY_SHAPES`.
   - Add a step that fails if the pinned `sensitive_paths` is missing a security-critical
     PR-Agent 0.51.0 default, so local truncation cannot silently weaken coverage.
   - Add a best-effort `needs-human-review` label step for oversized PRs. It is add-only, so a
     human's own label is never cleared by an automated run.
2. `README.md` — input table, auto-approval gate list, behaviour notes, ceiling/metrics note.
3. `docs/onboarding-new-repository.md` — caller example, auto-approval bullet, contract table,
   troubleshooting row.
4. `docs/research/automated-pr-review-and-merge.md` — record the implemented policy and ceiling.

## Files Modified

- `.github/workflows/pr-agent.yml`
- `README.md`
- `docs/onboarding-new-repository.md`
- `docs/research/automated-pr-review-and-merge.md`
- `plans/safer-auto-approval-gates.md` (this file)

## Verification

- Parse the workflow YAML and the two JSON list env values with Python.
- Run `actionlint` if available; otherwise `yamllint`/PyYAML syntax check.
- Confirm no default branch edits are committed (working tree only unless asked).
- No secrets are added; nothing to scan.
