# Plan: Keep shared workflow @main calls unpinned in Renovate

## Context

`renovate-preset.json` enables `pinDigests` globally, which includes GitHub Actions reusable
workflow calls. Renovate therefore tries to pin consumer calls such as
`uses: Gisat/env-github-workflows/.github/workflows/pr-checks.yml@main` to a commit SHA, but
shared workflows are consumed from `@main` and should stay on that ref.

## Changes

1. Add a `packageRules` entry to `renovate-preset.json` matching `github-actions` reusable
   workflow dependencies (`matchDepTypes: ["workflow"]`) for `Gisat/env-github-workflows` with
   `currentValue` `main`, and set `pinDigests: false`.
2. Update the preset description, `README.md`, and `docs/onboarding-new-repository.md` to
   document the exemption and that other reusable workflows can still opt out per repository.
3. Add this plan.

## Files Modified

- `renovate-preset.json`
- `README.md`
- `docs/onboarding-new-repository.md`
- `plans/renovate-preset-main-workflows.md` (this file)

## Verification

- Validate JSON: `jq empty renovate-preset.json renovate.json`.
- Validate Renovate config:
  `npx --yes --package renovate renovate-config-validator --strict --no-global renovate-preset.json renovate.json`.
- Scan modified files: `gitleaks detect --no-git --source <file> --redact 100`.