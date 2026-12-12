# Plan: Shared Renovate preset from app-esaWorldCerealProcesses

## Context

`Gisat/app-esaWorldCerealProcesses` tuned its `renovate.json` after onboarding:

- group all patch updates into one PR and all minor updates into another;
- keep each major update in its own PR;
- group `eslint` and `@eslint/js` majors so their peer versions move together;
- disable Dependency Dashboard approval, so Renovate opens branches and PRs directly;
- cap `typescript` below `6.1.0` because typescript-eslint and ts-jest do not support newer
  versions.

The TypeScript cap is repository-specific: it is tied to that repository's devDependency
constraints and is explicitly temporary. Most of the remaining rules are reusable across Gisat
repositories. The blanket major-ungrouping rule is not: it would override `config:recommended`'s
curated peer groups (React, Jest, eslint), splitting majors that must move together. Renovate
supports repository-hosted presets, so consumers can use
`extends: ["github>Gisat/env-github-workflows//renovate-preset.json"]`, which loads
`renovate-preset.json` from the default branch. This repository is public, so the Mend Renovate app
can read the preset.

## Changes

1. Add `renovate-preset.json` at the repository root with the generic tuning only: no TypeScript
   cap, no schedule or timezone, no automerge. Group patch and minor updates, but leave majors to
   Renovate's defaults so `config:recommended`'s curated groups stay intact.
2. Document the preset in `README.md` (`## Renovate`): consumer snippet, what the preset does,
   what it deliberately omits, and how to add repository-specific rules.
3. Update `docs/onboarding-new-repository.md` step 5 to extend the preset instead of copying the
   grouping rules.
4. Update `AGENTS.md` purpose, layout, and rules to cover the preset as a shared contract.
5. Point this repository's own `renovate.json` at the preset, drop its schedule and timezone, and
   keep the action and container grouping rules.

## Files Modified

- `renovate-preset.json` (new)
- `renovate.json`
- `README.md`
- `docs/onboarding-new-repository.md`
- `AGENTS.md`
- `plans/shared-renovate-preset.md` (this file)

## Verification

- Validate JSON: `jq empty renovate-preset.json renovate.json`.
- Validate Renovate config:
  `npx --yes --package renovate renovate-config-validator --strict --no-global renovate-preset.json renovate.json`.
- Review the README and onboarding links and snippets.
