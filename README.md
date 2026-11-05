# Shared GitHub Workflows

Single source of truth for the GitHub Actions workflows used across Gisat repositories.

This repository is a **template**. It does not run anything by itself: every workflow here is
`workflow_dispatch`-only. A repository that needs a workflow copies it into its own
`.github/workflows/` and adds the trigger that repository actually needs.

## How to use a workflow

1. **Copy the workflow** into the consuming repository:

   ```bash
   mkdir -p .github/workflows

   # The repository is private, so use the authenticated API rather than raw.githubusercontent.com
   gh api repos/Gisat/env-github-workflows/contents/.github/workflows/release.yml \
     -H "Accept: application/vnd.github.raw" > .github/workflows/release.yml
   ```

   Repeat for each workflow you need. Do not copy the whole `.github` directory — only the
   files listed below.

2. **Add the trigger.** Replace the `on:` block with the event that should run the workflow in
   that repository. The recommended trigger for each workflow is documented below.

3. **Configure the required secrets** (repository or organization level). Never commit secret
   values. Use *Settings → Secrets and variables → Actions*, or:

   ```bash
   gh secret set REQUESTY_API_KEY --repo <owner>/<repo>
   ```

4. **Satisfy the prerequisites** listed for that workflow (package scripts, `Dockerfile`,
   `.releaserc.json`, GitHub App, etc.).

5. **Validate** with a manual run first: *Actions → \<workflow\> → Run workflow*.

The workflows assume the default branch is `main`. If the consuming repository uses a different
default branch, update every `main` occurrence (triggers, `branches` filters, `release.branches`).

## Available workflows

| Workflow | File | Add this trigger in the consuming repo |
|----------|------|----------------------------------------|
| [Sync GitHub Issues to Notion](#sync-github-issues-to-notion) | `issues-sync.yml` | `schedule` (+ keep `workflow_dispatch`) |
| [PR Agent](#pr-agent) | `pr-agent.yml` | `pull_request` |
| [PR Checks](#pr-checks) | `pr-checks.yml` | `pull_request` |
| [Release](#release) | `release.yml` | `push` to `main` (+ keep `workflow_dispatch`) |

---

## Sync GitHub Issues to Notion

Mirrors repository issues into Notion via
[`Gisat/ptr-github-issues-for-notion`](https://github.com/Gisat/ptr-github-issues-for-notion).

**Trigger to add**

```yaml
on:
  schedule:
    - cron: '40 */4 * * *'
  workflow_dispatch:
```

**Secrets**

| Secret | Purpose |
|--------|---------|
| `NOTION_SYNC_APP_ID` | Client ID of the GitHub App used to mint a token |
| `NOTION_SYNC_APP_KEY` | Private key of that GitHub App |
| `NOTION_TOKEN` | Notion integration token |
| `NOTION_TASK_DS` | Notion data source ID for tasks |
| `NOTION_PROJECT_DS` | Notion data source ID for projects |
| `NOTION_USERS_DS` | Notion data source ID for users |

**Prerequisites**

- A GitHub App installed on the repository (or organization) with access to issues. The
  workflow mints a short-lived token from it for the sync action.
- A Notion integration with access to the three data sources referenced by the `*_DS` secrets.

---

## PR Agent

Automated pull-request review using
[`the-pr-agent/pr-agent`](https://github.com/the-pr-agent/pr-agent).

**Trigger to add**

```yaml
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]
```

**Secrets**

| Secret | Purpose |
|--------|---------|
| `REQUESTY_API_KEY` | API key for the Requesty router (`OPENAI_KEY` in the workflow) |

`GITHUB_TOKEN` is provided automatically; no secret is needed for it.

**Prerequisites**

- The `permissions` block in the workflow must be kept: `contents: read`, `issues: write`,
  `pull-requests: write`.
- Keep the `pull_request` trigger. The `concurrency` group reads
  `github.event.pull_request.number`, which only exists for pull-request events.

**Behaviour to be aware of**

- PRs from forks are skipped (`github.event.pull_request.head.repo.full_name == github.repository`).
- PRs opened by bots are skipped (`github.event.sender.type != 'Bot'`).
- Model, fallback models, and review thresholds are set through `CONFIG__*`, `PR_REVIEWER__*`
  and `GITHUB_ACTION_CONFIG__*` environment variables in the workflow. Adjust `CONFIG__MODEL`
  there if a repository should use a different model.

---

## PR Checks

Lint, format check, test, and Docker build for Node.js projects.

**Trigger to add**

```yaml
on:
  pull_request:
    branches:
      - main
```

**Secrets**

None.

**Prerequisites**

- `package-lock.json` committed (`npm ci` is used).
- `package.json` scripts named exactly `lint`, `format:check`, and `test`.
- A `Dockerfile` at the repository root for the `docker-build` job.

**Customize per repository**

- `branches` filter if the default branch is not `main`.
- The `docker-build` image tag (`app-damstabilityinspector:test` is specific to the source
  application) and the `cache-from`/`cache-to` `scope=base` value, so repositories do not share
  a cache scope.
- Remove the `docker-build` job for repositories without a `Dockerfile`, or the jobs whose
  scripts do not exist.
- `permissions.actions: write` is needed by the `type=gha` Docker cache; keep it only if the
  Docker job is kept.

---

## Release

Semantic release plus a GHCR image build, driven by conventional commits.

**Trigger to add**

```yaml
on:
  push:
    branches:
      - main
  workflow_dispatch:
```

**Secrets**

| Secret | Purpose |
|--------|---------|
| `DEPLOY_KEY` | SSH deploy key with write access to the repository |

`GITHUB_TOKEN` is provided automatically and is used for the GitHub release and the GHCR push;
the workflow's `permissions` block already grants `contents`, `issues`, `pull-requests`,
`packages`, and `actions` write.

**Prerequisites**

- `package.json` with a `build` script.
- `"private": true` in `package.json` if the package must not be published to npm
  (`@semantic-release/npm` skips publishing in that case).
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

- A deploy key is required because the workflow checks out with `ssh-key` and semantic-release
  pushes the version bump and changelog commit back to `main`.

**Behaviour to be aware of**

- A `push` to `main` runs semantic-release and then builds/pushes `ghcr.io/<owner>/<repo>` with
  semver and `latest` tags.
- A manual `workflow_dispatch` run does **not** create a release. It reuses the latest `v*` tag
  and only (re)builds the image if that tag does not already exist in GHCR.
- Images are pushed to GHCR as `ghcr.io/${{ github.repository }}`; the package must allow the
  repository's `GITHUB_TOKEN` to write to it.

---

## Maintenance

- Change a workflow here first, then propagate the change to consuming repositories. This
  repository is the source of truth; copies in other repositories are not updated automatically.
- Keep the workflow filenames stable so copies are easy to diff against this repository.
- Never add real secret values to a workflow file. Reference them as
  `${{ secrets.NAME }}` and document the name in the table above.
