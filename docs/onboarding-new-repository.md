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
| PR Checks | `.github/workflows/pr-checks.yml` | lint, format check, test, Docker build |
| PR Agent | `.github/workflows/pr-agent.yml` | automated pull-request review |
| Release | `.github/workflows/release.yml` | semantic-release + GHCR image |
| Issues sync | `.github/workflows/issues-sync.yml` | GitHub issues → Notion |
| Renovate | `renovate.json` | dependency updates (replaces Dependabot) |

## Agent checklist

1. Confirm the target repository is in the `Gisat` organization and that this repository's
   workflows are accessible to it (step 1).
2. Create only the caller workflows the repository needs (step 2).
3. Add the required secrets (step 3) and repository prerequisites (step 4).
4. Commit `renovate.json` and install the Renovate app (step 5).
5. Run the verification checklist (step 6).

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
- The shared workflows assume the default branch is `main`. If the target repository uses a
  different default branch, pass different values through inputs where available, otherwise adapt
  the shared workflow here.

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

jobs:
  review:
    uses: Gisat/env-github-workflows/.github/workflows/pr-agent.yml@main
    secrets:
      REQUESTY_API_KEY: ${{ secrets.REQUESTY_API_KEY }}
```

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

---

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

`GITHUB_TOKEN` is provided automatically; no secret is needed for it.

Organization-level secrets are **not** automatically visible to a called workflow. Defining them at
the organization level only makes them readable by the caller repository, so the caller must still
pass them explicitly or with `secrets: inherit`. A secret that is not passed resolves to an empty
string, and `required: true` only verifies that the caller passed it, not that it has a value.

---

## 4. Repository prerequisites

### PR Checks

- `package-lock.json` committed (`npm ci` is used).
- `package.json` scripts named exactly `lint`, `format:check`, and `test`.
- A `Dockerfile` at the repository root when `run-docker-build` is left enabled.
- Caller grants `contents: read` and `actions: write` (`actions: write` is required by the
  `type=gha` Docker cache).

### PR Agent

- Caller triggers on `pull_request`; the shared workflow reads `github.event.pull_request`.
- Caller grants `contents: read`, `issues: write`, and `pull-requests: write`.
- PRs from forks and PRs opened by bots are skipped by design.

### Release

- `package.json` with a `build` script.
- `"private": true` in `package.json` if the package must not be published to npm.
- A `Dockerfile` at the repository root for the image build.
- Conventional commit messages (`feat:`, `fix:`, …) on `main`.
- A `.releaserc.json` (or equivalent semantic-release config). The workflow expects the exec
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

### Issues sync

- A GitHub App installed on the repository (or organization) with access to issues. The shared
  workflow mints a short-lived token from it.
- A Notion integration with access to the three data sources referenced by the `*_DS` secrets.

---

## 5. Renovate (instead of Dependabot)

Renovate is not a workflow and is not inherited from `Gisat/env-github-workflows`. Each repository
installs the Renovate app (or a self-hosted runner) and commits its own `renovate.json`. Do **not**
add `.github/dependabot.yml`.

1. Commit `renovate.json` at the repository root:

   ```json
   {
     "$schema": "https://docs.renovatebot.com/renovate-schema.json",
     "extends": ["config:recommended"]
   }
   ```

   Optionally group updates to reduce PR noise:

   ```json
   {
     "$schema": "https://docs.renovatebot.com/renovate-schema.json",
     "extends": ["config:recommended"],
     "packageRules": [
       { "matchManagers": ["github-actions"], "groupName": "GitHub Actions" },
       {
         "matchManagers": ["github-actions"],
         "matchDatasources": ["docker"],
         "groupName": "Container actions"
       }
     ]
   }
   ```

2. Install the [Mend Renovate app](https://github.com/apps/renovate) on the repository (or run
   Renovate yourself) with permission to open pull requests. A config file alone does nothing.
3. Merge the config to the default branch; Renovate reads it from there.

Renovate updates:

- repository actions referenced as `owner/repo@ref`, including commit-SHA pins with a same-line
  version comment (for example `actions/checkout@<sha> # v7`);
- digest-pinned container actions such as
  `uses: docker://image:tag@sha256:...`, updating tag and digest together (Dependabot cannot update
  `docker://` references);
- `FROM` images in Dockerfiles and service images in Compose files.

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
   - PR Checks runs `lint`, `format:check`, `test`, and `docker-build` as configured.
   - PR Agent posts a review. It is skipped for forks and bot-authored PRs by design.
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
| PR Checks fails at `npm ci` | `package-lock.json` is missing or out of date. |
| PR Checks `lint`/`test` not found | `package.json` scripts are not named exactly `lint`, `format:check`, `test`. |
| Release does not bump | No conventional commits on `main`, or `.releaserc.json` is missing/invalid. |
| Release cannot push | `DEPLOY_KEY` is missing or lacks write access. |
| Renovate does nothing | App not installed, config not on the default branch, or the app lacks access to the repository. |

---

## 8. Contract reference

| Workflow | File | Caller trigger | Caller permissions | Inputs | Secrets |
|---|---|---|---|---|---|
| PR Checks | `pr-checks.yml` | `pull_request` (+ `merge_group` if queued) | `contents: read`, `actions: write` | `node-version`, `run-lint`, `run-format-check`, `run-test`, `run-docker-build`, `docker-image-tag` | none |
| PR Agent | `pr-agent.yml` | `pull_request` | `contents: read`, `issues: write`, `pull-requests: write` | `max_inline_threads` (default `3`) | `REQUESTY_API_KEY` |
| Release | `release.yml` | `push` to `main` (+ `workflow_dispatch`) | `contents`, `issues`, `pull-requests`, `packages`, `actions` write | `node-version` | `DEPLOY_KEY` |
| Issues sync | `issues-sync.yml` | `schedule` (+ `workflow_dispatch`) | none required | none | `NOTION_SYNC_APP_ID`, `NOTION_SYNC_APP_KEY`, `NOTION_TOKEN`, `NOTION_TASK_DS`, `NOTION_PROJECT_DS`, `NOTION_USERS_DS` |

---

## 9. Related documentation

- [`README.md`](../README.md) — per-workflow caller examples, inputs, secrets, and behaviour.
- [`docs/research/automated-pr-review-and-merge.md`](research/automated-pr-review-and-merge.md) —
  research on gated auto-approval, rulesets, merge queue, and rollout.
