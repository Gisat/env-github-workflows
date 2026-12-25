# AGENTS.md

## Purpose

This repository is the single source of truth for shared GitHub Actions workflows and the shared
Renovate preset used by Gisat repositories. It is not an application repository. The only workflow
that runs here is `.github/workflows/pr-agent-self.yml`, which reviews this repository's own pull
requests; all other workflow execution happens in consuming repositories.

## Rules

- Shared workflows are **reusable workflows** (`on: workflow_call`). Consuming repositories call
  them with `uses:`; never copy a workflow into another repository.
- Keep every shared workflow `workflow_call`-only. Do not add `push`, `pull_request`, `schedule`,
  or `workflow_dispatch` triggers to them; triggers belong in the caller workflows. The single
  exception is `.github/workflows/pr-agent-self.yml`, the caller that reviews this repository's own
  pull requests.
- The `on.workflow_call` inputs, secrets, and permissions are a public contract. Adding optional
  inputs is safe; renaming or removing them breaks consumers, so document such changes in
  `README.md`. Declaring a new `permissions` scope in a shared workflow is also breaking: every
  caller must grant it or workflow validation fails. Keep new scopes opt-in by inheriting the
  caller's permissions, or add a separate workflow.
- Never add secret values. Reference them as `${{ secrets.NAME }}` and document the name in
  `README.md`.
- Update `README.md` whenever a workflow's inputs, secrets, permissions, or prerequisites change.
- `renovate-preset.json` is the shared Renovate preset, consumed with
  `extends: ["github>Gisat/env-github-workflows//renovate-preset.json"]`. Keep it generic: no
  repository-specific package rules, schedules, timezones, automerge, or version caps; those belong
  in the consuming repository's `renovate.json`. The deliberate exceptions are the rules that keep
  reusable workflow calls to `Gisat/env-github-workflows` on `@main` and
  `Gisat/ptr-github-issues-for-notion` action calls on `@wip` unpinned. Its rules are a
  public contract; document changes in `README.md`.
- Reusable workflows and the Renovate preset are resolved from the default branch, so `main` must
  stay deployable and `renovate-preset.json` valid.
- Shared composite actions live in `.github/actions/`. Reference them from shared workflows with
  `uses: $/.github/actions/<name>` so the action resolves from this repository at the same commit
  as the called workflow, not from the caller's checkout or a drifting branch.

## Layout

- `.github/workflows/` — the shared reusable workflows, plus `pr-agent-self.yml` for this
  repository's own pull requests.
- `.github/actions/` — shared composite actions used by the reusable workflows, such as
  `ci-phase` for the CI phase contract.
- `renovate-preset.json` — the shared Renovate preset; `renovate.json` is this repository's own
  Renovate config.
- `README.md` — caller examples and per-workflow requirements.
- `docs/onboarding-new-repository.md` — end-to-end setup checklist for a new consuming repository.
- `docs/research/` — research notes.
