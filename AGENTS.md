# AGENTS.md

## Purpose

This repository is the single source of truth for shared GitHub Actions workflows used by Gisat
repositories. It is not an application repository and does not run the workflows itself.

## Rules

- Workflows are **reusable workflows** (`on: workflow_call`). Consuming repositories call them
  with `uses:`; never copy a workflow into another repository.
- Keep every workflow `workflow_call`-only. Do not add `push`, `pull_request`, `schedule`, or
  `workflow_dispatch` triggers here; triggers belong in the caller workflows.
- The `on.workflow_call` inputs and secrets are a public contract. Adding optional inputs is
  safe; renaming or removing them breaks consumers, so document such changes in `README.md`.
- Never add secret values. Reference them as `${{ secrets.NAME }}` and document the name in
  `README.md`.
- Update `README.md` whenever a workflow's inputs, secrets, or prerequisites change.
- Reusable workflows are resolved from the default branch, so `main` must stay deployable.

## Layout

- `.github/workflows/` — the shared reusable workflows.
- `README.md` — caller examples and per-workflow requirements.
- `docs/onboarding-new-repository.md` — end-to-end setup checklist for a new consuming repository.
- `docs/research/` — research notes.
