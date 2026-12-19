# Onboarding a new repository to the Gisat shared workflows

**Audience:** an agent or maintainer setting up a new Gisat repository.

**Source of truth:** `Gisat/env-github-workflows`. The workflows there are reusable
(`on: workflow_call`) and are referenced with `uses:`. Never copy them into the target
repository, and never edit them from the target repository.

This is the single entry point for new-repository setup. The per-workflow details live in
[`README.md`](../README.md); this guide is the ordered checklist that ties them together,
including dependency updates via **Renovate** (not Dependabot).

---

## What gets set up

A target repository gets small **caller workflows** that invoke the shared workflows, plus a
`renovate.json`. Create only the callers the repository actually needs.

| Component | File in the target repository | Purpose |
|---|---|---|
| PR Checks | `.github/workflows/pr-checks.yml` | lint, format check, build, test, Docker build |
| PR Agent | `.github/workflows/pr-agent.yml` | automated pull-request review and gated auto-approval |
| Release | `.github/workflows/release.yml` | semantic-release + GHCR image |
| Issues sync | `.github/workflows/issues-sync.yml` | GitHub issues → Notion |
| Renovate | `renovate.json` (extends the shared preset) | dependency updates (replaces Dependabot) |

## Agent checklist

1. Confirm the target repository is in the `Gisat` organization and that this repository's
   workflows are accessible to it (step 1).
2. Create only the caller workflows the repository needs (step 2).
3. Add the required secrets (step 3) and repository prerequisites (step 4). For PR Agent this
   includes the "Allow GitHub Actions to create and approve pull requests" setting; add
   `checks: write` if the review-status check is enabled, and `checks: read` plus
   `statuses: read` if auto-approval is enabled (use `statuses: write` instead when
   `require_ci: false`, to publish `pr-agent/ci-deferred` for PRs with no CI).
4. Decide whether to enable PR-Agent auto-approval (default off) and configure branch protection so
   the approval actually matters.
5. Commit `renovate.json` and install the Renovate app (step 5).
6. Run the verification checklist (step 6).

Hard rules:

- Never commit secret values. Reference them as `${{ secrets.NAME }}`.
- Never copy a shared workflow into the target repository.
- Never add `push`, `pull_request`, `schedule`, or `workflow_dispatch` triggers to the shared
  workflows in `Gisat/env-github-workflows`; triggers belong in the caller. The one exception is
  `.github/workflows/pr-agent-self.yml`, which reviews this repository's own pull requests.
- Do not add `.github/dependabot.yml`. Use Renovate.

---

## 1. Access (one-time)

- The target repository must be in the `Gisat` organization.
- In `Gisat/env-github-workflows`, *Settings → Actions → General → Access* must be
  **Accessible from repositories in the Gisat organization**. Otherwise the `uses:` call fails
  with "workflow not found".
- The PR Agent caller detects the default branch at runtime with
  `github.event.repository.default_branch`, so its CI wait and `require_ci` gating work on `main` or
  `master`. Workflow triggers (`on:`) cannot use expressions, so set the literal `branches` in the
  PR Checks and Release caller examples to the repository's default branch. Adapt the shared
  workflow here only if a non-default branch needs different behaviour.

Reusable workflows are resolved from this repository's default branch, so `@main` is the supported
ref. Pin to a tag or commit SHA instead once release tags exist here.

---

## 2. Caller workflows

Create these in the target repository under `.github/workflows/`. Each caller owns the trigger,
the `GITHUB_TOKEN` permissions, and the secrets; the shared workflow only downgrades permissions,
never elevates them.

### 2.1 PR Checks

```yaml
name: PR Checks

on:
  pull_request:
    # PR Checks runs for PRs to the default branch only. Set `branches` to your default branch
    # (`main` or `master`); workflow triggers cannot use expressions. Stack layers targeting
    # next/* intentionally have no CI; PR-Agent's require_ci: false handles their auto-approval.
    branches: [main]
  # Add this when the repository uses a merge queue:
  # merge_group:

permissions:
  contents: read
  actions: write

jobs:
  checks:
    uses: Gisat/env-github-workflows/.github/workflows/pr-checks.yml@main
    with:
      node-version: '22'
      run-docker-build: false
```

For `be-gisdata`-style backend services, keep the same caller and provide the test environment
through repository-owned phase scripts. The shared workflow runs `.github/ci/<phase>.sh` when
present and otherwise falls back to npm. Both PR Checks and Release execute phases through the
shared `.github/actions/ci-phase` composite action, so the contract below is identical in both:

| Phase | Repository script | Fallback |
|---|---|---|
| install | `.github/ci/install.sh` | `npm ci` |
| lint | `.github/ci/lint.sh` | `npm run lint` |
| format check | `.github/ci/format-check.sh` | `npm run format:check` |
| build | `.github/ci/build.sh` | `npm run build` |
| test | `.github/ci/test.sh` | `npm test` |

`be-gisdata` keeps its caller small and puts GDAL/PostGIS logic in `.github/ci/test.sh`:

```yaml
name: PR Checks

on:
  pull_request:
    branches: [master]

permissions:
  contents: read
  actions: write

jobs:
  checks:
    uses: Gisat/env-github-workflows/.github/workflows/pr-checks.yml@main
    with:
      node-version: '24'
      run-format-check: false
      run-build: true
```

`.github/ci/test.sh` in `be-gisdata`:

```bash
#!/usr/bin/env bash
set -euo pipefail

cleanup() {
  docker compose -f docker-compose.test.yml down --volumes --remove-orphans || true
}
trap cleanup EXIT

docker compose -f docker-compose.test.yml up -d --wait
docker build --target builder -t be-gisdata:test .

docker run --rm --network host \
  -e AUTH_REQUIRED=false \
  -e DB_HOST=localhost \
  -e DB_PORT=5432 \
  -e DB_NAME=gisdata \
  -e DB_USER=postgres \
  -e DB_PASSWORD=admin \
  be-gisdata:test npm test
```

`docker-compose.test.yml` in `be-gisdata`:

```yaml
services:
  postgis:
    image: postgis/postgis:18-3.6
    environment:
      POSTGRES_DB: gisdata
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: admin
    ports:
      - "5432:5432"
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d gisdata"]
      interval: 10s
      timeout: 5s
      retries: 10
```

`be-gisdata`'s `Dockerfile` `builder` stage includes GDAL (via micromamba), dev dependencies,
source/tests, and the build output. An explicit `FROM builder AS test` stage can be targeted
instead. Do not target the `runner` stage: it has production dependencies only and cannot run
the test suite. The test container uses `--network host` to reach PostGIS on `localhost:5432`;
tests and `vitest.config.*` must not be excluded by `.dockerignore`. Scripts run from the
repository root with `bash`, must be non-interactive, exit non-zero on failure, and clean up any
containers or services they start.

### 2.2 PR Agent

```yaml
name: PR Agent

on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]

permissions:
  contents: read
  issues: write
  pull-requests: write
  checks: read
  # statuses: write covers the read the CI gate needs and publishes pr-agent/ci-deferred
  # for PRs with no CI.
  statuses: write

# Do not add a caller-level concurrency group with cancel-in-progress: true. Cancelling this
# run also cancels the called pr-agent.yml job and leaves a cancelled `review / pr_agent` check
# run on the PR head. PR-Agent counts a cancelled check run as a CI failure and a check run
# cannot be deleted, so that head SHA could never auto-approve. pr-agent.yml serializes reviews
# per PR instead of cancelling them.

jobs:
  # PR Checks runs only on PRs to the default branch (main or master). Wait for it there;
  # stacked PRs (next/*) have no CI and skip the wait.
  wait-for-checks:
    if: ${{ github.base_ref == github.event.repository.default_branch }}
    permissions:
      actions: read
    uses: Gisat/env-github-workflows/.github/workflows/wait-for-checks.yml@main
    with:
      workflows: pr-checks.yml

  review:
    needs: wait-for-checks
    # Run even when the wait was skipped for a stacked PR.
    if: ${{ !cancelled() }}
    uses: Gisat/env-github-workflows/.github/workflows/pr-agent.yml@main
    # This example enables auto-approval. Set auto_approve: false (the shared workflow default)
    # for a review-only caller.
    with:
      auto_approve: true
      max_changed_lines: 400
      max_changed_files: 20
      # default branch: CI runs, so require it (the wait above made it complete).
      # stacked: no CI, so publish pr-agent/ci-deferred and let branch protection enforce CI.
      require_ci: ${{ github.base_ref == github.event.repository.default_branch }}
    secrets:
      REQUESTY_API_KEY: ${{ secrets.REQUESTY_API_KEY }}
```

This one caller covers both cases. On PRs to the default branch the wait runs and `require_ci` is `true`, so
PR-Agent approves only after CI has finished and is green. On stacked PRs (`next/*`) the wait is
skipped, `require_ci` is `false`, and the published `pr-agent/ci-deferred` status lets the review
approve without CI while branch protection governs the stack trunk. PR-Agent's gate still vetoes on
a pending or failing check run and does not re-evaluate, which is why the wait is required wherever
CI runs.

For a review-only caller, remove `checks: read` and `statuses: read`, and set
`auto_approve: false` (the shared workflow default). The three base scopes are enough for a plain
review. The shared workflow inherits the token scopes from the job that calls it rather than
declaring its own. Add `checks: read` and `statuses: read` when enabling `auto_approve`: the gate
reads check runs and the combined commit status. Use `statuses: write` instead of `statuses: read`
only when setting `require_ci: false`, because write also publishes `pr-agent/ci-deferred` for PRs
with no CI. Add `checks: write` when enabling
`publish_review_status` (write also covers the auto-approval read). An explicit `permissions:` block
sets every unlisted scope to `none`, so omitting `statuses` makes PR-Agent's combined commit-status
call fail with `403 Resource not accessible by integration`; the CI gate then reports
`status unavailable` and auto-approval is vetoed. Grant only the scopes PR-Agent needs, and set
them on the calling job.

Auto-approval requires `checks: read` and `statuses: read` (use `statuses: write` instead when
`require_ci: false`, since write also publishes `pr-agent/ci-deferred` for PRs with no CI), and the
repository or organisation setting **Allow
GitHub Actions to create and approve pull requests**. It submits an approving review; it does not
merge. Auto-approval is off by default; set `auto_approve: true` to enable it. Publishing the
`PR Agent - Review` check is also opt-in (`publish_review_status: true`, plus `checks: write`).
When either feature is enabled the verdict also appears in the review summary; with both off, the
review has no merge recommendation.

PR-Agent reads CI once and never re-evaluates when CI finishes, so a review that starts at the same
time as PR Checks sees `pending` and never auto-approves on the first pass. The `wait-for-checks`
job makes the review start after CI completes; grant it `actions: read` and gate it on
`github.base_ref == github.event.repository.default_branch`. When the base has no CI (for example a stacked `next/*` PR),
`require_ci: false` publishes `pr-agent/ci-deferred` and branch protection is the CI gate.
Do not trigger `pr-agent.yml` from `workflow_run` or `check_suite: completed` instead: the reusable
workflow reads `github.event.pull_request` for its concurrency group, job condition, and PR
context, and those events have no pull-request payload. Do not add a caller-level `concurrency`
group with `cancel-in-progress: true`: it cancels the called review and leaves a cancelled check
run on the head. If a group is required, keep it distinct from the reusable workflow's
`pr-agent-<number>` group and set `cancel-in-progress: false`. Name only separate workflow files in
the wait job: if PR Checks and PR Agent are jobs in the same caller file, use `needs:` on the
checks job instead, because waiting on the caller's own file would observe a run that cannot finish
until the review does.

### 2.3 Release

```yaml
name: Release

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: write
  issues: write
  pull-requests: write
  packages: write
  actions: write

jobs:
  release:
    uses: Gisat/env-github-workflows/.github/workflows/release.yml@main
    with:
      # Use linux/amd64,linux/arm64 for multi-arch images (sets up QEMU).
      platforms: linux/amd64
    secrets:
      DEPLOY_KEY: ${{ secrets.DEPLOY_KEY }}
```

### 2.4 Issues sync (only if the repository mirrors issues to Notion)

```yaml
name: Sync issues to Notion

on:
  schedule:
    - cron: '40 */4 * * *'
  workflow_dispatch:

jobs:
  sync:
    uses: Gisat/env-github-workflows/.github/workflows/issues-sync.yml@main
    secrets:
      NOTION_SYNC_APP_ID: ${{ secrets.NOTION_SYNC_APP_ID }}
      NOTION_SYNC_APP_KEY: ${{ secrets.NOTION_SYNC_APP_KEY }}
      NOTION_TOKEN: ${{ secrets.NOTION_TOKEN }}
      NOTION_TASK_DS: ${{ secrets.NOTION_TASK_DS }}
      NOTION_PROJECT_DS: ${{ secrets.NOTION_PROJECT_DS }}
      NOTION_USERS_DS: ${{ secrets.NOTION_USERS_DS }}
```

## 3. Secrets

Set these as repository or organization secrets in the target repository, then pass them
explicitly (or use `secrets: inherit`).

| Secret | Used by | Purpose |
|---|---|---|
| `REQUESTY_API_KEY` | PR Agent | API key for the Requesty router |
| `DEPLOY_KEY` | Release | SSH deploy key with write access to the repository |
| `NOTION_SYNC_APP_ID` | Issues sync | Client ID of the GitHub App used to mint a token |
| `NOTION_SYNC_APP_KEY` | Issues sync | Private key of that GitHub App |
| `NOTION_TOKEN` | Issues sync | Notion integration token |
| `NOTION_TASK_DS` | Issues sync | Notion data source ID for tasks |
| `NOTION_PROJECT_DS` | Issues sync | Notion data source ID for projects |
| `NOTION_USERS_DS` | Issues sync | Notion data source ID for users |

`GITHUB_TOKEN` is provided automatically; no secret is needed for it. PR-Agent auto-approval also
depends on the repository or organisation setting **Allow GitHub Actions to create and approve pull
requests**.

Organization-level secrets are **not** automatically visible to a called workflow. Defining them at
the organization level only makes them readable by the caller repository, so the caller must still
pass them explicitly or with `secrets: inherit`. A secret that is not passed resolves to an empty
string, and `required: true` only verifies that the caller passed it, not that it has a value.

---

## 4. Repository prerequisites

### PR Checks

- `package-lock.json` committed when using the default `npm ci` fallback; provide
  `.github/ci/install.sh` if the repository needs another install command (for example
  `npm install` or pnpm). The npm dependency cache is enabled only when an npm lockfile exists.
- `package.json` scripts named `lint`, `format:check`, and `test` when using fallbacks; provide
  the matching `.github/ci/<phase>.sh` script to override a phase. Set `run-format-check: false`
  when there is no `format:check` script. Add a `build` script or `.github/ci/build.sh` and set
  `run-build: true` for backend services.
- A `Dockerfile` at the repository root when `run-docker-build` is left enabled.
- Caller grants `contents: read` and `actions: write` (`actions: write` is required by the
  `type=gha` Docker cache).
- For a `be-gisdata`-style repository, add `.github/ci/test.sh` that builds the test image from
  the repository `Dockerfile` (the `builder` stage or an explicit `test` stage), starts its
  services (for example PostGIS via Docker Compose), and runs `npm test` inside the container.
  Keep GDAL/micromamba, service containers, and test environment in the consumer repository.
  The `runner` stage is production-only and cannot run tests.
- Phase scripts run from the repository root with `bash`, need no executable bit, must be
  non-interactive, and must exit non-zero on failure and clean up services they start.
- PR Checks executes phases through the shared `.github/actions/ci-phase` composite action, using
  the same phase contract as Release.
- The shared PR Checks workflow has no service or native-dependency inputs; it stays generic
  across Next.js applications and Node.js backends.

### PR Agent

- Caller triggers on `pull_request`; the shared workflow reads `github.event.pull_request`.
- Caller grants `contents: read`, `issues: write`, and `pull-requests: write`. Add `checks: read`
  and `statuses: read` when enabling `auto_approve` (use `statuses: write` instead when
  `require_ci: false`, since write covers the read and publishes `pr-agent/ci-deferred` for PRs
  with no CI). Add `checks: write` when enabling
  `publish_review_status`; the shared workflow inherits the calling job's permissions.
- When `auto_approve` is enabled, call `wait-for-checks.yml` for PRs where CI runs (gate the wait
  job on `github.base_ref == github.event.repository.default_branch`) and grant it `actions: read`. Without it the review races PR
  Checks, sees `pending`, and never approves on the first pass.
- For a PR whose base has no CI (for example a `next/*` stack base), skip the wait, set
  `require_ci: false`, and grant `statuses: write`. The workflow publishes `pr-agent/ci-deferred`;
  branch protection must require the CI checks, otherwise a red-CI PR could merge on PR-Agent's
  approval alone. `require_ci: false` is honored only off the default branch (on the default branch
  the status is not published and auto-approval fails closed) and does not override a pending or
  failing check run.
- Do not use `cancel-in-progress: true` for the review or for any workflow that publishes checks
  on the PR head. A cancelled run leaves a cancelled check run that PR-Agent counts as a CI
  failure; check runs cannot be deleted, so that head SHA can never auto-approve. `pr-agent.yml`
  and `pr-checks.yml` serialize instead of cancelling.
- Enable **Allow GitHub Actions to create and approve pull requests** in the repository or
  organisation Actions settings. Without it, PR-Agent reviews but cannot submit the approving
  review. If the organisation forces this off, the shared workflow must be extended to mint a
  GitHub App token; it currently uses `GITHUB_TOKEN`.
- Branch protection requires at least one approval and dismisses stale approvals on push. Without
  a required approval, auto-approval is only a review record.
- Auto-approval is opt-in (`auto_approve: false` by default). It submits an approval only when the
  review is full, every file was reviewed, CI is green on the reviewed head (or `require_ci: false`
  published `pr-agent/ci-deferred` and branch protection enforces CI), the head is current with
  its base, all authors are human, no sensitive paths or risky shapes were touched, changed lines
  are within `max_changed_lines` (default `400`, the evidence-based ceiling) and changed files are
  within `max_changed_files` (default `20`), the `needs-human-review` label is absent, model risk
  is `low`, the merge recommendation is `no_concerns_found`, and there are no findings. A PR above
  either size cap is still reviewed but is labelled `needs-human-review` and is never
  auto-approved; the label is also a gate, so auto-approval stays disabled until a human clears it.
- Auto-approval approves; it does not merge. Enable auto-merge or a merge queue separately.
- The `PR Agent - Review` check is opt-in (`publish_review_status: true`, plus `checks: write`).
  Do not require that check unless it is also published on `merge_group`.
- If **Require conversation resolution** is enabled, note that PR-Agent's own inline threads are not
  auto-resolved on GitHub yet. Either leave it off, set `PR_REVIEWER__INLINE_KEY_ISSUES=false` in the
  shared workflow, or resolve the threads manually.
- PRs from forks and PRs opened by bots are skipped by design. A bot push to a human-authored PR is
  still reviewed.

### Release

- `package.json` with a `build` script that runs without runtime secrets or services, or
  `.github/ci/build.sh` to override the build phase; `.github/ci/install.sh` overrides `npm ci`
  the same way as in PR Checks. Both phases run through the shared `.github/actions/ci-phase`
  composite action, so the phase contract is identical to PR Checks.
- `"private": true` in `package.json` if the package must not be published to npm.
- A `Dockerfile` at the repository root for the image build.
- Conventional commit messages (`feat:`, `fix:`, …) on `main`.
- A `.releaserc.json` (or `.releaserc`; semantic-release accepts both) config. The workflow expects the exec
  plugin to write `.release-version`, which it then reads:

  ```json
  {
    "branches": ["main"],
    "tagFormat": "v${version}",
    "plugins": [
      ["@semantic-release/commit-analyzer", { "preset": "conventionalcommits" }],
      ["@semantic-release/release-notes-generator", { "preset": "conventionalcommits" }],
      "@semantic-release/changelog",
      "@semantic-release/npm",
      [
        "@semantic-release/git",
        {
          "assets": ["package.json", "package-lock.json", "CHANGELOG.md"],
          "message": "chore(release): ${nextRelease.version} [skip ci]\n\n${nextRelease.notes}"
        }
      ],
      [
        "@semantic-release/exec",
        { "prepareCmd": "echo ${nextRelease.version} > .release-version" }
      ],
      "@semantic-release/github"
    ]
  }
  ```

- A deploy key (`DEPLOY_KEY`) with write access, because the workflow checks out with `ssh-key`
  and semantic-release pushes the version bump and changelog commit back to `main`.
- The GHCR package must allow the repository's `GITHUB_TOKEN` to write to it.
- Set `platforms` to `linux/amd64,linux/arm64` when the image must be multi-arch; the default is
  `linux/amd64`.

### Issues sync

- A GitHub App installed on the repository (or organization) with access to issues. The shared
  workflow mints a short-lived token from it.
- A Notion integration with access to the three data sources referenced by the `*_DS` secrets.

---

## 5. Renovate (instead of Dependabot)

Renovate is not a workflow. Each repository installs the Renovate app (or a self-hosted runner)
and commits its own `renovate.json`; the tuned rules come from this repository's
[`renovate-preset.json`](../renovate-preset.json) preset. Do **not** add `.github/dependabot.yml`.

1. Commit `renovate.json` at the repository root:

   ```json
   {
     "$schema": "https://docs.renovatebot.com/renovate-schema.json",
     "extends": ["github>Gisat/env-github-workflows//renovate-preset.json"]
   }
   ```

   The preset enables `pinDigests` globally, pinning digest-capable dependencies (Docker images
   and GitHub Actions) to tag plus digest so they update together. It groups patch and minor
   updates into one PR each, leaves major updates to Renovate's defaults so curated groups such as
   `eslint`, React, or Jest move their peer versions together, and opens PRs directly (no
   Dependency Dashboard approval).
   It sets no schedule or timezone and enables no automerge; add those to this file if the
   repository needs them. Add repository-specific package rules here too, never in the shared
   preset. For example, a temporary TypeScript cap:

   ```json
   {
     "packageRules": [
       {
         "description": "Cap TypeScript below 6.1 until typescript-eslint and ts-jest support it.",
         "matchPackageNames": ["typescript"],
         "allowedVersions": "<6.1.0"
       }
     ]
   }
   ```

2. Install the [Mend Renovate app](https://github.com/apps/renovate) on the repository (or run
   Renovate yourself) with permission to open pull requests. A config file alone does nothing.
3. Merge the config to the default branch; Renovate reads it from there.

The preset is resolved from the default branch of `Gisat/env-github-workflows`, so the target
repository does not copy the rules. That repository is public, which lets the Renovate app read
the preset.

Renovate updates:

- repository actions referenced as `owner/repo@ref`, including commit-SHA pins with a same-line
  version comment (for example `actions/checkout@<sha> # v7`);
- digest-pinned container actions such as
  `uses: docker://image:tag@sha256:...`, updating tag and digest together (Dependabot cannot update
  `docker://` references);
- `FROM` images in Dockerfiles and service images in Compose files;
- version-pinned Debian/APK packages in `Dockerfile` (`apt-get install pkg=version` or
  `apk add pkg=version`), provided the repository's `renovate.json` configures the matching
  `registryUrls` for the base image's suite. Unpinned packages and micromamba/conda `create-args`
  are not updated automatically.

Pin `uses:` container references as **tag plus digest**, not a bare digest, so Renovate can follow
the release line and update both parts together.

A repository that only calls the shared PR Agent workflow does not need its own copy of the
PR-Agent image pin; that pin lives in `Gisat/env-github-workflows`.

---

## 6. Verification

After the callers and `renovate.json` are committed:

1. YAML parses:
   ```bash
   python3 -c "import yaml,glob; [yaml.safe_load(open(f)) for f in glob.glob('.github/workflows/*.yml')]"
   ```
   (or run `actionlint` if installed).
2. The secrets exist under *Settings → Secrets and variables → Actions*.
3. Open a pull request:
   - PR Checks runs `lint`, `format:check`, `build` (when `run-build: true`), `test` (when
     `run-test: true`), and `docker-build` as configured. For `be-gisdata`, confirm
     `.github/ci/test.sh` runs tests inside the built image against PostGIS.
   - PR Agent posts a review. It is skipped for forks and bot-authored PRs by design.
   - If auto-approval is enabled and the PR is clean and within the gates, PR Agent submits an
     approving review. Check the PR's review status, and the `PR Agent - Review` check when
     `publish_review_status: true`.
   - With `require_ci: false`, confirm `pr-agent/ci-deferred` is published and a red CI still
     blocks the merge.
   - For a repository that uses stack branches, repeat with a PR targeting the stack trunk (for
     example `next/*`) and confirm PR Checks does not run, `pr-agent/ci-deferred` is published,
     and PR Agent can approve when the review is clean.
4. Merge a conventional commit to `main`:
   - Release creates a `v*` tag, updates `CHANGELOG.md`, and pushes the GHCR image.
5. Run the Issues sync workflow manually (`workflow_dispatch`) if configured.
6. After installing Renovate, confirm a Dependency Dashboard issue appears and that Renovate can
   open a PR.

---

## 7. Troubleshooting

| Symptom | Likely cause |
|---|---|
| `workflow not found` / `not found` on `uses:` | Repository not in `Gisat`, or *Access* in this repository is not set to the organization (step 1). |
| A secret is empty at runtime | Not set in the target repository, or not passed by the caller; `required: true` only checks that it was passed. |
| PR Agent does not run | Trigger is not `pull_request`, permissions are missing, or the PR is from a fork/bot. |
| `PR Agent - Review` check is missing | `publish_review_status` is `false` (the default), or the caller did not grant `checks: write`. |
| PR Agent cannot read CI status / auto-approval always vetoes | Caller did not grant `checks: read` and `statuses: read` (or `statuses: write` when `require_ci: false`), or CI on the reviewed head is not green. A missing `statuses` scope surfaces as `403 Resource not accessible by integration` and a `status unavailable` CI gate. |
| PR Agent reviews but never auto-approves | The repository/organisation does not allow GitHub Actions to approve PRs; `checks: read` or `statuses: read` (or `statuses: write` when `require_ci: false`) is missing; where CI runs (PRs to the default branch), the caller did not run `wait-for-checks.yml`, so the review raced PR Checks and saw `pending` (PR-Agent does not re-evaluate on CI completion); the PR has findings, touches a sensitive path, matches an `extra_risky_shapes` pattern, exceeds `max_changed_lines` or `max_changed_files`, has red/stale CI, is not current with base, is a draft, or the review was incremental. |
| `CI on reviewed head: failed` but no workflow failed | An earlier run of a check-producing workflow on the same head SHA was cancelled (for example by a caller `concurrency` group with `cancel-in-progress: true`). PR-Agent counts `cancelled` as a failure and check runs cannot be deleted. Re-run the cancelled workflow run (`gh run rerun <run-id>`) so its check run is replaced, or push a new commit. Do not use `cancel-in-progress: true` on `pr-agent.yml` or `pr-checks.yml`. |
| Auto-approval never happens on a PR with no CI | `require_ci: false` is not set (or `statuses: write` is missing), so PR-Agent's CI gate sees `none` and vetoes. Set `require_ci: false` and grant `statuses: write`; the workflow publishes `pr-agent/ci-deferred`. On a PR where CI runs, keep `require_ci: true` and run `wait-for-checks.yml`; `pr-agent/ci-deferred` does not override a pending or failing check run. See [Deferring CI to branch protection](../README.md#deferring-ci-to-branch-protection). |
| PR Agent approved a PR with red CI and it could merge | Branch protection does not require the CI checks, so deferring CI (`require_ci: false`) is unsafe. Require the CI checks in branch protection, or set `require_ci: true` and use `wait-for-checks.yml` where CI runs. |
| `wait-for-checks` times out or finds no run | `workflows` names a file that does not run for this PR (wrong name, path-filtered, or the caller's own file, which would wait on itself). Use the PR Checks caller file name and pass any additional required CI files in the same input. |
| PR Checks fails at `npm ci` | `package-lock.json` is missing or out of date; add `.github/ci/install.sh` for another install command such as `npm install`. |
| PR Checks `lint`/`test` not found | `package.json` scripts are not named `lint`, `format:check`, `test`; add the matching `.github/ci/<phase>.sh` script or disable the job. |
| PR Checks test fails connecting to PostGIS | In `.github/ci/test.sh`, start PostGIS (for example `docker compose up -d --wait`) and run the test container with `--network host` (or a shared Docker network) using `DB_HOST=localhost` and the published port. |
| PR Checks GDAL tests fail | Run tests inside the repository `Dockerfile` test/builder stage that includes GDAL, not in a plain Node runner. Ensure tests and `vitest.config.*` are not excluded by `.dockerignore`. |
| Release does not bump | No conventional commits on `main`, or `.releaserc.json` is missing/invalid. |
| Release cannot push | `DEPLOY_KEY` is missing or lacks write access. |
| Renovate does nothing | App not installed, config not on the default branch, or the app lacks access to the repository. |

---

## 8. Contract reference

| Workflow | File | Caller trigger | Caller permissions | Inputs | Secrets |
|---|---|---|---|---|---|
| PR Checks | `pr-checks.yml` | `pull_request` (PRs to the default branch; + `merge_group` if queued) | `contents: read`, `actions: write` | `node-version`, `run-lint`, `run-format-check`, `run-build`, `run-test`, `run-docker-build`, `docker-image-tag` | none |
| PR Agent | `pr-agent.yml` | `pull_request` | `contents: read`, `issues: write`, `pull-requests: write` (add `checks: read` and `statuses: read` for `auto_approve`, or `statuses: write` when `require_ci: false`; plus `checks: write` for `publish_review_status`) | `max_inline_threads` (default `3`), `auto_approve` (default `false`), `require_ci` (default `true`; set `false` for PRs with no CI), `max_changed_lines` (default `400`), `max_changed_files` (default `20`), `publish_review_status` (default `false`) | `REQUESTY_API_KEY` |
| Wait for PR Checks | `wait-for-checks.yml` | `pull_request` (called before PR Agent for PRs where CI runs) | `actions: read` | `workflows` (default `pr-checks.yml`), `timeout_seconds` (default `1800`), `start_timeout_seconds` (default `600`), `poll_interval_seconds` (default `15`) | none |
| Release | `release.yml` | `push` to `main` (+ `workflow_dispatch`) | `contents`, `issues`, `pull-requests`, `packages`, `actions` write | `node-version`, `platforms` (default `linux/amd64`) | `DEPLOY_KEY` |
| Issues sync | `issues-sync.yml` | `schedule` (+ `workflow_dispatch`) | none required | none | `NOTION_SYNC_APP_ID`, `NOTION_SYNC_APP_KEY`, `NOTION_TOKEN`, `NOTION_TASK_DS`, `NOTION_PROJECT_DS`, `NOTION_USERS_DS` |

The Renovate preset in `Gisat/env-github-workflows` (`renovate-preset.json`) is also a contract:
consumers extend it with `github>Gisat/env-github-workflows//renovate-preset.json`, so it must
stay generic and valid on `main`.

---

## 9. Related documentation

- [`README.md`](../README.md) — per-workflow caller examples, inputs, secrets, and behaviour.
  - [PR Agent](../README.md#pr-agent), including the auto-approval gates.
- [`docs/research/automated-pr-review-and-merge.md`](research/automated-pr-review-and-merge.md) —
  research on gated auto-approval, rulesets, merge queue, and rollout.
