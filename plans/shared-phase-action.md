# Plan: Deduplicate CI phase execution with a shared composite action

## Context

Issue #47: the install/build phase contract (`.github/ci/install.sh` / `.github/ci/build.sh`
with `npm ci` / `npm run build` fallbacks) is duplicated inline across the jobs in
`pr-checks.yml` and again in `release.yml`. A change to the contract or fallback in one workflow
could make PR checks and release run different commands for the same repository.

The phase contract itself is already public: each phase runs `.github/ci/<phase>.sh` when the
consuming repository provides it, otherwise the default npm command. This plan extracts that
contract and its fallbacks into one shared implementation used by both workflows without changing
the `workflow_call` interface or consumer requirements.

## Design Decisions

- Add one composite action at `.github/actions/ci-phase` with a required `phase` input.
  Supported phases: `install`, `lint`, `format-check`, `build`, `test`.
- Keep the executable logic in `.github/actions/ci-phase/run-phase.sh`, invoked from
  `action.yml` through `${{ github.action_path }}`:
  - Validate `phase` against the allowlist and fail closed on unknown values.
  - Resolve the repository script to `.github/ci/<phase>.sh`.
  - Map fallbacks in one place:
    - `install` -> `npm ci`
    - `lint` -> `npm run lint`
    - `format-check` -> `npm run format:check`
    - `build` -> `npm run build`
    - `test` -> `npm test`
  - `cd "$GITHUB_WORKSPACE"` before running either path, preserving the existing contract that
    phase scripts run from the repository root with `bash`.
  - Run with `set -euo pipefail`; pass the fallback as an argv array rather than eval.
- Reference the action from shared workflows as `uses: $/.github/actions/ci-phase`.
  - `$/` resolves to the repository containing the reusable workflow at the running commit, not
    the caller workspace (`./` would resolve against the consuming repository's checkout) and
    not `@main` (which would drift when a consumer pins the reusable workflow to a SHA).
  - No checkout of `Gisat/env-github-workflows` is needed, and no secrets, permissions, or
    `workflow_call` inputs are added.
  - `$/` is a GitHub.com feature and is unavailable on GitHub Enterprise Server; this repository
    and its consumers use GitHub.com.
- Keep the consumer contract unchanged: same script paths, same fallback commands, same behavior
  for repositories that do not provide phase scripts. The action is an internal deduplication
  mechanism.
- Use a separate `run-phase.sh` so the logic can be unit-exercised locally with `bash` and a stub
  `npm`, while `action.yml` stays thin metadata.

## Changes

1. `.github/actions/ci-phase/action.yml` — new composite action with `phase` input, shell step
   invoking `run-phase.sh` with `PHASE` and `ACTION_PATH` env vars.
2. `.github/actions/ci-phase/run-phase.sh` — new phase runner containing the script lookup,
   phase-to-fallback map, root working directory, and error handling.
3. `.github/workflows/pr-checks.yml` — replace the inline install blocks in the `lint`,
   `format-check`, `build`, and `test` jobs and the inline lint/format-check/build/test blocks
   with `uses: $/.github/actions/ci-phase` and the matching `phase` input.
4. `.github/workflows/release.yml` — replace the inline install and build blocks with the same
   composite action calls (`phase: install`, `phase: build`).
5. `README.md` — document that PR Checks and Release execute phases through the shared
   `.github/actions/ci-phase` composite action, so the phase table and fallbacks have one source
   of truth; update the Release prerequisites/behaviour notes and Maintenance guidance. Keep the
   phase table and caller-facing contract unchanged.
6. `docs/onboarding-new-repository.md` — note in the PR Checks and Release prerequisite sections
   that both workflows use the shared phase composite action and the same phase contract.
7. `AGENTS.md` — add `.github/actions/` to the Layout section and note that shared actions are
   referenced with `$/` so they resolve to the same commit as the called workflow.
8. `plans/shared-phase-action.md` — this plan.

## Files Modified

| File | Change |
|------|--------|
| `.github/actions/ci-phase/action.yml` | New composite action metadata and `phase` input |
| `.github/actions/ci-phase/run-phase.sh` | New single-source phase runner and fallback map |
| `.github/workflows/pr-checks.yml` | Use the composite action for all phase steps |
| `.github/workflows/release.yml` | Use the composite action for install and build |
| `README.md` | Document shared phase action and single source of truth |
| `docs/onboarding-new-repository.md` | Document shared phase action for PR Checks and Release |
| `AGENTS.md` | Document `.github/actions/` and `$/` reference rule |
| `plans/shared-phase-action.md` | This plan |

## Verification

- Validate all workflow YAML and `action.yml` parse as YAML, and run `actionlint` if a current
  version is available (using `go run github.com/rhysd/actionlint/cmd/actionlint@latest`). If the
  available actionlint does not yet parse the `$/` self-reference syntax, record that and still
  validate the YAML with a parser.
- Run `bash -n .github/actions/ci-phase/run-phase.sh`.
- Exercise `run-phase.sh` in temporary repositories with a stub `npm` on `PATH`:
  - when `.github/ci/<phase>.sh` exists, the script runs and the fallback does not;
  - when the script is absent, the exact fallback argv is invoked for each of `install`, `lint`,
    `format-check`, `build`, and `test`;
  - an unknown phase exits non-zero without running a command;
  - invoking the runner from a subdirectory still executes from `$GITHUB_WORKSPACE` (repository
    root).
- Confirm no phase-selection logic remains in `.github/workflows/*.yml` (all install and phase
  steps call `$/.github/actions/ci-phase`), and confirm `workflow_call` inputs, secrets,
  permissions, and existing action pins are unchanged.
- Run `gitleaks detect --no-git --source <changed file> --redact 100` on changed files; no secrets
  are expected.
