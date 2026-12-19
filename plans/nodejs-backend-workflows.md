# Plan: Node.js backend support focused on be-gisdata

## Context

The shared workflows in `Gisat/env-github-workflows` target Next.js applications: PR Checks runs
`lint`, `format:check`, `test`, and a Docker build with `npm ci`, and has no build job.

`Gisat/be-gisdata` is the most complex backend consumer inspected. It needs:

- `npm run build` (`tsc && tsc-alias`), and has no `format:check` script;
- tests that shell out to GDAL (`ogr2ogr`, `ogrinfo`) and need PostGIS;
- a Dockerfile whose `base` stage installs GDAL via micromamba and whose `builder` stage has dev
  dependencies, source/tests, and the build output;
- multi-arch release images (`linux/amd64,linux/arm64`).

The shared workflow must stay dependency-agnostic. Repository-specific services, GDAL/micromamba,
and test environment belong in the consumer repository, not in `pr-checks.yml`.

## Design

Use a thin shared orchestrator plus a repository-owned phase-script contract:

| Phase | Repository script | Fallback |
|---|---|---|
| install | `.github/ci/install.sh` | `npm ci` |
| lint | `.github/ci/lint.sh` | `npm run lint` |
| format check | `.github/ci/format-check.sh` | `npm run format:check` |
| build | `.github/ci/build.sh` | `npm run build` |
| test | `.github/ci/test.sh` | `npm test` |

Most repositories are Next.js applications and keep the zero-config npm fallback. `be-gisdata`
adds `.github/ci/test.sh` (and its own Docker Compose/PostGIS files) to build the Dockerfile
test/builder image and run tests inside it. This keeps GDAL and service definitions in the
consumer repository and shares dependency definitions with the runtime image.

## Changes

1. `.github/workflows/pr-checks.yml`
   - Add optional `run-build` job (`npm run build` fallback).
   - Replace command-override inputs with the fixed `.github/ci/<phase>.sh` contract and npm
     fallbacks.
   - Keep the workflow free of service, GDAL, and repository-specific inputs.
2. `.github/workflows/release.yml`
   - Add optional `platforms` input (default `linux/amd64`), pass it to
     `docker/build-push-action`, and set up QEMU before Buildx for non-default platforms.
3. `README.md`
   - Document the phase-script contract, the `be-gisdata` test script and Compose example, and
     the Release `platforms` input.
4. `docs/onboarding-new-repository.md`
   - Document the phase-script contract, `be-gisdata` caller/script/Compose example, updated
     prerequisites, verification, troubleshooting, and contract reference.
5. `plans/nodejs-backend-workflows.md`
   - This plan.

## Files Modified

- `.github/workflows/pr-checks.yml`
- `.github/workflows/release.yml`
- `README.md`
- `docs/onboarding-new-repository.md`
- `plans/nodejs-backend-workflows.md`

## Verification

- Validate workflow YAML with PyYAML and `actionlint`.
- Confirm existing inputs and permissions remain backward compatible.
- Confirm action pins use full commit SHAs with version comments.
- Confirm no secrets or repository-specific dependencies are added to shared workflows.
- Confirm documentation matches the workflow contract and the `be-gisdata` pattern.
