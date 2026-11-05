# AGENTS.md

## Purpose

This repository is a template and the single source of truth for shared GitHub Actions
workflows used by Gisat repositories. It is not an application repository.

## Rules

- Every workflow in `.github/workflows/` must stay `workflow_dispatch`-only. Consuming
  repositories copy a workflow and add their own triggers.
- Never add automatic triggers (`push`, `pull_request`, `schedule`) to workflows in this
  repository.
- Never add secret values. Reference them as `${{ secrets.NAME }}` and document the name in
  `README.md`.
- Update `README.md` whenever a workflow's triggers, secrets, or prerequisites change.
- Propagate workflow changes to consuming repositories manually; copies are not synchronized.

## Layout

- `.github/workflows/` — the shared workflow files.
- `README.md` — usage instructions and per-workflow requirements.
