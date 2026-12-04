# Shared GitHub Workflows

Single source of truth for GitHub Actions workflows used across Gisat repositories.

The workflows in `.github/workflows/` are **reusable workflows** (`on: workflow_call`). They are
never copied into consuming repositories and never run on their own here. A consuming repository
adds a small caller workflow that invokes the shared workflow with `uses:`.

New repository? Start with
[`docs/onboarding-new-repository.md`](docs/onboarding-new-repository.md) for the end-to-end setup
checklist, including Renovate for dependency updates.

```
consuming-repo/.github/workflows/pr-checks.yml   (caller: trigger + permissions + secrets)
                    |
                    +-- uses: Gisat/env-github-workflows/.github/workflows/pr-checks.yml@main
```

## How to use a workflow

1. **Create a caller workflow** in the consuming repository, for example
   `.github/workflows/pr-checks.yml`, with the trigger that repository needs.
2. **Reference the shared workflow**:

   ```yaml
   uses: Gisat/env-github-workflows/.github/workflows/<file>.yml@main
   ```

   Reusable workflows are resolved from the default branch of this repository, so `@main` is the
   supported ref. Pin to a tag or commit SHA instead once release tags exist here.
3. **Grant permissions.** The caller's `GITHUB_TOKEN` permissions are the upper bound. A called
   workflow can only downgrade them, never elevate them, so the caller must grant everything the
   shared workflow needs.
4. **Pass secrets.** Either map them explicitly under `secrets:` or use `secrets: inherit`. The
   secrets must already exist in the consuming repository or organization. Organization-level
   secrets are **not** automatically visible to a called workflow: defining them at the
   organization level only makes them readable by the caller repository, so the caller must still
   pass them explicitly or with `secrets: inherit`. A secret that is not passed resolves to an
   empty string, and `required: true` only verifies that the caller passed it, not that it has a
   value.
5. **Meet the prerequisites** for that workflow (package scripts, `Dockerfile`,
   `.releaserc.json`, GitHub App, etc.).

The shared workflows use `github.repository` and `github.ref` from the caller, so they operate on
the calling repository. They assume the default branch is `main`; pass different values through
inputs where available, otherwise adapt the workflow here.

## Repository access

This repository is private, so GitHub must allow its reusable workflows to be used by other
repositories: *Settings → Actions → General → Access* must be set to **Accessible from
repositories in the Gisat organization**. The consuming repository must be in the same
organization.

## Available workflows

| Workflow | File | Recommended caller trigger |
|----------|------|----------------------------|
| [Sync GitHub Issues to Notion](#sync-github-issues-to-notion) | `issues-sync.yml` | `schedule` (+ `workflow_dispatch`) |
| [PR Agent](#pr-agent) | `pr-agent.yml` | `pull_request` |
| [PR Checks](#pr-checks) | `pr-checks.yml` | `pull_request` |
| [Release](#release) | `release.yml` | `push` to `main` (+ `workflow_dispatch`) |

Renovate is not a workflow and cannot be shared here; see
[Renovate](#renovate) for the per-repository configuration.

---

## Sync GitHub Issues to Notion

Mirrors repository issues into Notion via
[`Gisat/ptr-github-issues-for-notion`](https://github.com/Gisat/ptr-github-issues-for-notion).

**Caller example**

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

**Inputs** — none.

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

- A GitHub App installed on the repository (or organization) with access to issues. The shared
  workflow mints a short-lived token from it for the sync action.
- A Notion integration with access to the three data sources referenced by the `*_DS` secrets.

---

## PR Agent

Automated pull-request review using
[`the-pr-agent/pr-agent`](https://github.com/the-pr-agent/pr-agent).

**Caller example**

```yaml
name: PR Agent

on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]

permissions:
  contents: read
  issues: write
  pull-requests: write
  checks: write

jobs:
  review:
    uses: Gisat/env-github-workflows/.github/workflows/pr-agent.yml@main
    secrets:
      REQUESTY_API_KEY: ${{ secrets.REQUESTY_API_KEY }}
```

**Inputs**

| Input | Required | Default | Purpose |
|-------|----------|---------|---------|
| `max_inline_threads` | no | `3` | Maximum number of findings reported per review (PR-Agent's `num_max_findings`), which also bounds the inline threads posted. Must be a positive integer; the workflow fails before reviewing otherwise. |
| `auto_approve` | no | `false` | Submit an approving review when the gated checks pass. Opt-in: set to `true` to enable; keep `false` for review-only or shadow mode. |
| `max_changed_lines` | no | `100` | Maximum changed lines for auto-approval. Larger pull requests are reviewed but never auto-approved. |

**Secrets**

| Secret | Purpose |
|--------|---------|
| `REQUESTY_API_KEY` | API key for the Requesty router (`OPENAI_KEY` in the workflow) |

`GITHUB_TOKEN` is provided automatically; no secret is needed for it.

**Prerequisites**

- The caller must trigger on `pull_request`. The shared workflow's `concurrency` group and its
  skip condition read `github.event.pull_request`, which only exist for pull-request events.
- The caller must grant `contents: read`, `issues: write`, `pull-requests: write`, and
  `checks: write`.
- The repository or organisation must allow **GitHub Actions to create and approve pull requests**
  (Settings → Actions → General → Workflow permissions). Without it, PR-Agent reviews but cannot
  submit the approving review. For an organisation-wide GitHub App identity, extend the workflow to
  mint an App token instead of using `GITHUB_TOKEN`.

**Self-review.** This repository reviews its own pull requests with
`.github/workflows/pr-agent-self.yml`, which calls the shared workflow locally. It is the only
event-triggered workflow in this repository.

**Behaviour to be aware of**

- PRs from forks are skipped (`github.event.pull_request.head.repo.full_name == github.repository`).
- PRs opened by bots are skipped (`github.event.pull_request.user.type != 'Bot'`). A bot push to a
  human-authored PR is still reviewed.
- The default review step uses Claude Sonnet 5.5 at medium effort. If that step fails, a backup
  step retries with DeepSeek V4.1 Flash 1017 at high effort. Both steps use Grok 4.7 and Kimi
  K3.1 Pro as in-run fallback models.
- Pushes trigger a full `/review`, not an incremental `/review -i`. Incremental reviews only see
  the delta since the previous run and produced false positives that claimed surviving code had
  been removed.
- Every review posts findings inline. `persistent_inline_comments` fingerprints each finding and
  `persistent_finding_state` makes the model repeat still-open findings verbatim, so a finding
  that already has a thread is skipped instead of re-posted on later runs. A genuinely new finding
  opens a new thread. `max_inline_threads` caps findings per review, and therefore the threads
  posted.
- The review policy mirrors the local `/review` command: only security, performance, business
  logic, deploy safety, duplication, and dead-code tracks; style, naming, formatting, lint-only,
  and generic refactors are out of scope; findings must be high-confidence with a concrete
  trigger scenario.
- Each hunk is sent with up to 40 extra lines of preceding context, and PR-Agent may expand to
  the enclosing function. Earlier findings are kept in the prompt, and a human-resolved inline
  thread suppresses the same finding unless the code changes.
- Model, fallback models, and review thresholds are set through `CONFIG__*`, `PR_REVIEWER__*`
  and `GITHUB_ACTION_CONFIG__*` environment variables in the shared workflow. Adjust
  `CONFIG__MODEL` there if a repository should use a different model.
- Reviews run with a 500k-token per-call context. If a diff still exceeds that budget, PR-Agent
  splits it into up to 8 parallel chunk reviews and merges the results instead of dropping files.

**Auto-approval**

When `auto_approve` is true (opt-in), PR-Agent submits an approving review only when all of
these hold:

- the review is a full review, not an incremental one;
- every file was reviewed; no chunk failed and no file was truncated;
- CI on the reviewed head is green;
- the head is current with its base;
- all authors are human;
- no sensitive paths or risky changes were touched;
- the changed-line count is within `max_changed_lines`;
- the model risk level is `low`;
- the merge recommendation is `no_concerns_found`;
- there are no findings.

The model can veto an approval, but it cannot override a failed deterministic check. The approval
is withdrawn on every push and granted again only after a clean full re-review.

`publish_merge_recommendation_status` publishes the `PR Agent - Review` check as success
(`no_concerns_found`), neutral (`needs_review`), or failure (`changes_required`). It is
informational and is not required by default; requiring it would also require publishing it on
`merge_group`. Auto-approval is off by default; set `auto_approve: true` to enable the approving
review while keeping the review and the check.

---

## PR Checks

Lint, format check, test, and Docker build for Node.js projects.

**Caller example**

```yaml
name: PR Checks

on:
  pull_request:
    branches: [main]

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

**Inputs**

| Input | Type | Default | Purpose |
|-------|------|---------|---------|
| `node-version` | string | `lts/*` | Node.js version for `actions/setup-node` |
| `run-lint` | boolean | `true` | Run the `lint` job |
| `run-format-check` | boolean | `true` | Run the `format-check` job |
| `run-test` | boolean | `true` | Run the `test` job |
| `run-docker-build` | boolean | `true` | Run the `docker-build` job |
| `docker-image-tag` | string | `local/app:test` | Local tag for the built image |

**Secrets** — none.

**Prerequisites**

- `package-lock.json` committed (`npm ci` is used).
- `package.json` scripts named exactly `lint`, `format:check`, and `test`.
- A `Dockerfile` at the repository root when `run-docker-build` is left enabled.
- The caller must grant `contents: read` and `actions: write` (`actions: write` is required by the
  `type=gha` Docker cache).

---

## Release

Semantic release plus a GHCR image build, driven by conventional commits.

**Caller example**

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

**Inputs**

| Input | Type | Default | Purpose |
|-------|------|---------|---------|
| `node-version` | string | `lts/*` | Node.js version for `actions/setup-node` |

**Secrets**

| Secret | Purpose |
|--------|---------|
| `DEPLOY_KEY` | SSH deploy key with write access to the calling repository |

`GITHUB_TOKEN` is provided automatically and is used for the GitHub release and the GHCR push.
The caller must grant `contents`, `issues`, `pull-requests`, `packages`, and `actions` write.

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

- When the caller runs on `push` to `main`, semantic-release creates the release and then
  builds/pushes `ghcr.io/<owner>/<repo>` with semver and `latest` tags.
- When the caller runs on `workflow_dispatch`, no release is created. The workflow reuses the
  latest `v*` tag and only (re)builds the image if that tag does not already exist in GHCR.
- Images are pushed to `ghcr.io/${{ github.repository }}`; the package must allow the
  repository's `GITHUB_TOKEN` to write to it.
- For a stack of dependent pull requests that should produce a single release, see
  [Stacked pull requests with releases (release train)](#stacked-pull-requests-with-releases-release-train).

---

## Stacked pull requests with releases (release train)

Use a release train when a stack of dependent pull requests should produce **one** release, not
one release per merged layer. The stack targets a long-lived integration branch (for example
`next` or `release/<name>`) instead of `main`. Nothing triggers a release while layers merge into
that branch. When the whole train is ready, a single promotion pull request merges the
integration branch into `main`, and the existing `push` trigger on `main` creates the release.

```text
feat/ui    → PR #3 (base: feat/api)
feat/api   → PR #2 (base: feat/core)
feat/core  → PR #1 (base: next)          ← stack trunk
next       → promotion PR → main         ← only this merge triggers Release
```

The [Release](#release) caller stays exactly as shown above:
`on: push: branches: [main]`. Do not add `pull_request` or other triggers to `release.yml`;
triggers belong in the caller.

**How to set it up**

1. Create the integration branch from `main` (for example `next`). Protect it like `main` if it
   must gate merges.
2. Start the stack with the integration branch as its trunk:

   ```bash
   gh stack init --base next core
   ```

   On the GitHub website, create the bottom pull request against `next`; each higher pull request
   targets the branch below it. Stacks must stay in the same repository; cross-fork stacks are
   not supported.
3. Let the layers merge into `next` in order. GitHub evaluates stacked pull requests against the
   stack base, so configure required reviews, status checks, and CODEOWNERS for `next` (or at
   least for the promotion pull request).
4. When the train is complete, open one promotion pull request `next → main` and merge it. That
   merge is the only event that triggers the Release workflow.
5. Keep `next` in sync with `main` (merge or rebase `main` into it) so the promotion pull request
   stays mergeable.

**semantic-release and the promotion merge**

The Release workflow derives the version from the commits that land on `main`:

- **Merge commit or rebase:** the individual conventional commits from the stack land on `main`
  and are analysed normally.
- **Squash:** the promotion pull request collapses to one commit on `main`, so its title must be
  a conventional commit (for example `feat: add …` or `fix: …`). The individual layer commits
  are collapsed and not analysed.

Use a merge commit or rebase when the stack's `feat`/`fix` history should drive the version bump;
use squash only when the promotion pull request title fully describes the release.

**Trade-offs**

- Adds an integration branch and a promotion pull request to the process.
- `next` must be kept current with `main`, otherwise the promotion pull request accumulates
  conflicts.
- Only work merged through the promotion pull request is released. A stack merged directly into
  `main` still triggers a release per merge, because that is what the `push` trigger sees.

---

## Renovate

Dependency updates are handled by [Renovate](https://docs.renovatebot.com/) through
`renovate.json` at the repository root. Renovate is not a workflow and is not inherited from this
repository: each consuming repository installs the Renovate app (or a self-hosted runner) and
commits its own `renovate.json`. This repository's config keeps the actions and container images
used by the shared workflows current. For the full new-repository checklist, see
[`docs/onboarding-new-repository.md`](docs/onboarding-new-repository.md).

Renovate updates:

- repository actions referenced as `owner/repo@ref`, including commit-SHA pins that carry a
  same-line version comment (for example `actions/checkout@<sha> # v7`);
- digest-pinned container actions such as
  `uses: docker://pragent/pr-agent:0.51.0-github_action@sha256:...`, updating the tag and digest
  together (Dependabot cannot update `docker://` references);
- `FROM` images in Dockerfiles and service images in Compose files through its `docker` manager.

Minimal config for a consuming repository:

```json
{
  "$schema": "https://docs.renovatebot.com/renovate-schema.json",
  "extends": ["config:recommended"]
}
```

Notes:

- Install the [Mend Renovate app](https://github.com/apps/renovate) (or run Renovate yourself)
  with permission to open pull requests. A config file alone does nothing.
- Renovate reads the config from the repository's default branch, so commit `renovate.json` there.
- Pin `uses:` container references to a tag plus digest, not a bare digest, so Renovate can follow
  the release line and update both parts together.

---

## Maintenance

- Change a workflow here only. Consuming repositories reference it directly, so no copies exist
  to keep in sync.
- Treat the `on: workflow_call` interface (inputs and secrets) as a contract. Adding optional
  inputs is safe; renaming or removing them breaks callers.
- Never add real secret values to a workflow file. Reference them as `${{ secrets.NAME }}` and
  document the name in the tables above.
- Keep these workflows `workflow_call`-only. Do not add `push`, `pull_request`, `schedule`, or
  `workflow_dispatch` triggers here; triggers belong in the caller workflows.
