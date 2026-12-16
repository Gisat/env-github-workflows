# Plan: Enable general digest pinning in the shared Renovate preset

## Context

The shared preset should enable Renovate's `pinDigests` generally, not only for the `docker`
datasource. `pinDigests` adds the digest (Docker SHA256 or GitHub Actions commit SHA) to a
versioned reference and keeps it updated when the tag moves. A top-level `pinDigests: true`
applies to every digest-capable dependency: Docker images and GitHub Actions repository actions
and reusable workflow calls. Non-digest ecosystems such as npm and PyPI are unaffected.

Because pinning now covers GitHub Actions, consuming repositories' reusable workflow calls are
pinned to a commit SHA by default. The README documents how a repository can opt those calls out
with a `matchDepTypes: ["workflow"], pinDigests: false` rule.

## Changes

1. Replace `docker:pinDigests` in `renovate-preset.json` with top-level `"pinDigests": true`.
2. Update the preset description, `README.md`, and `docs/onboarding-new-repository.md` to document
   the general pinning scope and the reusable workflow call pinning, including the opt-out rule.

## Files Modified

- `renovate-preset.json`
- `README.md`
- `docs/onboarding-new-repository.md`
- `plans/renovate-tag-digest-together.md` (this file)

## Verification

- Validate JSON: `jq empty renovate-preset.json renovate.json`.
- Validate Renovate config:
  `npx --yes --package renovate renovate-config-validator --strict --no-global renovate-preset.json renovate.json`.
- Scan modified files: `gitleaks detect --no-git --source <file> --redact 100`.
