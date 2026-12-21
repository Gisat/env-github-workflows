# Plan: Expose GitHub runtime variables in the PR Checks test job

## Context
- `be-gisdata`'s `.github/ci/test.sh` builds the Docker `builder` stage, duplicating the base layers built by the `docker-build` job and the Release workflow.
- Those jobs populate the `type=gha` cache (`scope=base`, `mode=max`), but a plain `run:` or composite shell step does not receive `ACTIONS_RUNTIME_TOKEN`/`ACTIONS_CACHE_URL`/`ACTIONS_RESULTS_URL`, so repository test scripts cannot consume the cache.
- `crazy-max/ghaction-github-runtime` is the workaround recommended by Docker's GHA cache documentation.

## Changes
1. Add a `crazy-max/ghaction-github-runtime@878d8b7a6623bf7103d29f99dc61bf060c1253a5` (`v4.1.0`) step to the `test` job in `.github/workflows/pr-checks.yml`, before the `Test` phase.
2. Document in `README.md` that the `test` job exposes `ACTIONS_*` runtime variables to repository-owned test scripts.

## Files Modified
- `.github/workflows/pr-checks.yml`
- `README.md`
- `plans/expose-runtime-vars-test-job.md` (new)

## Verification
- YAML validation of `.github/workflows/pr-checks.yml`.
- `gitleaks detect --no-git --source <file> --redact 100` on changed files.
- Confirm on the `be-gisdata` PR that the `test` job restores the `scope=base` cache and passes.
