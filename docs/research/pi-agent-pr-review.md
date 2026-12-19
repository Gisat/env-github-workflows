# Pi agent as a PR review action (replacing PR-Agent)

**Status:** Research
**Date:** 2026-12-19
**Scope:** Gisat organisation — shared workflows in `Gisat/env-github-workflows`
**Question:** Can a custom GitHub Action based on the Pi coding agent replace PR-Agent for pull-request reviews?

---

## 1. Verdict

**Yes, it is technically feasible.** Pi provides everything needed to build a PR review
action: headless execution (`--print`, JSON, RPC, or the TypeScript SDK), custom tools and
extensions, configurable OpenAI-compatible providers, and a model catalog with thinking
levels and retries. Several community projects already run PR reviews on Pi.

**However, swapping the review engine is not a drop-in replacement for the current
`pr-agent.yml`.** The current workflow depends on PR-Agent for much more than the model
call: deterministic gates, gated auto-approval, persistent finding state and fingerprint
deduplication, inline threads, large-PR chunking, review-status checks, and a hardened
container runtime. A Pi-based action would have to implement that harness itself (or
accept feature gaps).

**Recommendation:** do not replace PR-Agent in place yet. If there is a strategic reason
to own the review pipeline (custom policy, repo exploration, vendor independence, cost),
build a small Gisat-owned action and run it in **shadow mode** alongside PR-Agent first.
If the only goal is a different model or lower cost, changing PR-Agent's model settings is
far less work.

---

## 2. What Pi provides

Pi is developed at [`earendil-works/pi`](https://github.com/earendil-works/pi) (formerly
`badlogic/pi-mono`), MIT licensed. Current release at the time of writing: **v1.10.0**
(2026-12-11). The CLI package is `@earendil-works/pi-coding-agent`; it requires
**Node.js 22.19 or newer**. Linux/macOS/Windows standalone binaries and a source archive
are published on GitHub releases with `SHA256SUMS`; an installer is at `pi.dev`.

### 2.1 Headless interfaces

| Interface | Use |
|---|---|
| `pi --print "prompt"` | One-shot run; final assistant text on stdout; nonzero exit on error, abort, or output-token cutoff. |
| `pi --mode json` | JSONL event stream on stdout for structured progress; failure appears in events rather than the exit code. |
| `pi --mode rpc` | Long-lived JSONL command/event protocol. |
| `@earendil-works/pi-coding-agent` SDK | `createAgentSession()` embeds the agent in a Node/Bun process with direct access to sessions, tools, events, and model runtime. |

Relevant CLI controls: `--model provider/id`, `--thinking off|minimal|low|medium|high|xhigh|max`,
`--tools` / `--exclude-tools`, `--no-session`, `--extension`, `--no-extensions`,
`--no-skills`, `--no-prompt-templates`, `--no-context-files`, `--approve` / `--no-approve`,
and `--agent-dir`. Print mode writes errors to stderr; JSON mode reserves stdout for
protocol records.

### 2.2 Tools, extensions, and SDK

- Built-in tools: `read`, `bash`, `edit`, `write` by default; `grep`, `find`, `ls` are
  available and selectable. The default set includes `bash`, `edit`, and `write`, so a
  review run must explicitly restrict tools.
- Extensions and SDK `customTools` can register tools such as `add_inline_comment`,
  `resolve_review_thread`, or `submit_review`. `tool_call` hooks can inspect or block calls.
- Extensions can also subscribe to lifecycle events, register commands, and provide
  virtual models (custom routing, including routing on retry).
- Pi supports prompt templates, skills, and context files (`AGENTS.md`, `CLAUDE.md`).
  Context files load **regardless of project trust**; `.pi` resources are trust-gated.
  In CI on an untrusted PR checkout, disable context files and project resources.

### 2.3 Model and provider support

Pi ships many built-in providers (Anthropic, OpenAI, OpenRouter, DeepSeek, Gemini, etc.)
with API-key environment variables. **Requesty is not a built-in provider**, but Pi
supports custom OpenAI-compatible endpoints through `models.json` (or a provider
extension). A custom provider can interpolate `$REQUESTY_API_KEY`, set
`api: "openai-completions"`, declare models with `reasoning`, `contextWindow`, `maxTokens`,
`thinkingLevelMap`, and compatibility flags such as `supportsReasoningEffort` and
`thinkingFormat`.

A candidate configuration mirroring the current PR-Agent model chain (untested against
Requesty):

```json
{
  "$schema": "https://pi.dev/schemas/models.schema.json",
  "providers": {
    "requesty": {
      "baseUrl": "https://router.requesty.ai/v1",
      "api": "openai-completions",
      "apiKey": "$REQUESTY_API_KEY",
      "models": [
        {
          "id": "fireworks/deepseek-v4.1-flash-1214",
          "name": "DeepSeek V4.1 Flash 1214",
          "reasoning": true,
          "contextWindow": 500000,
          "maxTokens": 131072,
          "thinkingLevelMap": { "xhigh": "xhigh", "max": "max" },
          "compat": { "supportsReasoningEffort": true, "thinkingFormat": "openai" }
        },
        {
          "id": "deepinfra/deepseek-v4.1-flash-1017",
          "name": "DeepSeek V4.1 Flash 1017",
          "reasoning": true,
          "contextWindow": 500000,
          "maxTokens": 131072,
          "thinkingLevelMap": { "xhigh": "xhigh", "max": "max" },
          "compat": { "supportsReasoningEffort": true, "thinkingFormat": "openai" }
        }
      ]
    }
  }
}
```

Open questions to verify before relying on this: whether Requesty accepts the
`fireworks/...` and `deepinfra/...` IDs through OpenAI chat-completions streaming with
tool calls, whether `reasoning_effort: "max"` passes through as expected, and whether the
500K/128K limits match Pi's accounting.

Pi has built-in retry settings (`retry.enabled`, `retry.maxRetries`,
`retry.provider.timeoutMs`, `httpIdleTimeoutMs`). It does not expose a simple
`fallback_models` list equivalent to PR-Agent; a fallback chain would need a virtual-model
router on retry or wrapper logic.

### 2.4 Isolation and security

Pi explicitly has **no built-in permission system** and runs with the permissions of the
launching user/process. Its security docs recommend containerization or sandboxing and
treating model-generated commands as untrusted. Extensions run inside the Pi process with
the same permissions. Prompt injection from files, PR text, comments, and command output is
called out as a first-class risk.

---

## 3. Existing prior art

| Project | Form | What it does | Gaps for Gisat |
|---|---|---|---|
| [`qtsolv/pireviewer`](https://github.com/qtsolv/pireviewer) | Docker GitHub Action using the Pi SDK | Fetches PR metadata, diff, and unresolved threads via Octokit; custom tools `add_inline_comment` and `resolve_review_thread`; posts inline review comments; updates its review/comment in place; truncates diff at 60K chars | Very small project (1 star); no deterministic gates or auto-approval; model lookup uses the built-in registry only; no chunking; resolves threads automatically |
| [`butttons/pi-action-runner`](https://github.com/butttons/pi-action-runner) | Composite action (Bun) | Comment-triggered `@pi review`, inline replies, issues, discussions; retries and guaranteed visible comments; optional dora code index | Comment-triggered, not automatic push reviews; posts a PR-level comment rather than inline review threads; heavier install (dora, SCIP); no auto-approval; Pi `^1.4.0` |
| [`KrystalDeFi/pi-reviewer-action`](https://github.com/KrystalDeFi/pi-reviewer-action) | Shell action around `pi --print` | Agent uses `gh` to fetch diff and post comments | Archived/frozen; old package name (`@mariozechner/pi-coding-agent`); model-driven GitHub calls with no deterministic guardrails |
| [`mattzcarey/shippie`](https://github.com/mattzcarey/shippie) | Prebuilt review agent on flue + Pi; GitHub Action | Agentic review loop, MCP tools, rules files, on-demand trigger | Its own workflow/framework, not a thin custom action; PR-Agent gate/approval parity unclear |
| [`bluebear-io/baloo-bear`](https://github.com/bluebear-io/baloo-bear) | Self-hosted GitHub App using Pi RPC | Inline comments, severity routing, opt-in auto-approve, discussion tracking, false-positive pass, sandboxing | Requires hosting a service and GitHub App; not an Action |
| [`pfrybar-agent/depreview`](https://github.com/pfrybar-agent/depreview) | Docker CI job using Pi | Dependency-upgrade reviewer with two-step review/publish trust boundary, read-only tools, `result.json` contract, turn budgets, comment only | Scoped to dependency PRs; tested on Gitea, not GitHub; advisory only (no approval/status) |

The community actions are useful references, but none is a mature drop-in replacement for
`pr-agent.yml`. `pireviewer` is the closest match for inline review mechanics and
`depreview` is the best reference for the security boundary.

---

## 4. What a Gisat-owned Pi action would need

### 4.1 Packaging

Two practical forms:

- **Docker action pinned by digest** (matches the current PR-Agent deployment and Renovate
  handling): image contains a pinned Pi version, a pinned Node runtime, `gh`/Octokit, and
  the review harness; published to GHCR and referenced as
  `docker://ghcr.io/gisat/pi-review:<version>@sha256:...`. This also gives the agent a
  container boundary.
- **Composite/JS action** installing a pinned Pi release binary or npm package on the
  runner. Faster to build, but Pi then runs directly on the runner with the job's
  permissions and environment.

### 4.2 Two-step trust boundary

The safest design separates the model from the GitHub token:

1. **Review step** (holds only `REQUESTY_API_KEY`):
   - Check out the PR head with `persist-credentials: false` and enough history for the
     base diff.
   - Run Pi with a fixed system prompt, fixed model config, and **read-only tools**
     (`read`, `grep`, `find`, `ls`; no `bash`, `edit`, `write`), or a container with a
     read-only checkout if `bash` is required.
   - Disable project-supplied resources: `--no-approve --no-context-files
     --no-extensions --no-skills --no-prompt-templates` (or the SDK equivalents with an
     explicit resource loader). This prevents a malicious PR's `AGENTS.md` or `.pi/`
     files from steering the reviewer.
   - Register a custom `submit_review` tool that records structured findings (path, line,
     side, severity, body, summary, verdict) into a file such as `result.json`. Validate
     paths/lines against the PR diff as they are recorded.
   - Enforce a turn budget and wall-clock timeout; fail closed on truncation or error.
2. **Publish step** (separate process, holds `GITHUB_TOKEN`, never runs the model):
   - Re-validate `result.json` as untrusted data: schema, finding cap, valid diff
     positions, no stale head.
   - Fetch existing bot review threads/comments, deduplicate, update the summary in place,
     and post inline comments through the Reviews API.
   - Compute the final verdict in code, combine it with the deterministic gates, and only
     then submit the approving review or publish a check run.

This mirrors `depreview`'s model and avoids giving a prompt-injectable agent a write token.

### 4.3 Feature parity checklist

| Capability today | Source in current setup | Pi action implication |
|---|---|---|
| Review policy / tracks | `PR_REVIEWER__EXTRA_INSTRUCTIONS` | Port into the fixed system prompt; test parity |
| Inline comments + summary | PR-Agent persistent review | Custom tool + Octokit; handle line validation and fallback |
| Persistent finding state / fingerprint dedup | PR-Agent `persistent_comment`, `persistent_finding_state`, `persistent_inline_comments` | Build state handling: read existing bot threads/state and dedup in code or via stable finding IDs |
| Human-resolved thread suppression | PR-Agent persistent state | Read resolved threads; do not reopen unless code regressed |
| Large-PR chunking | PR-Agent `enable_large_pr_chunking`, max 8 calls | Build batching by file/token budget; mark partial reviews and fail closed for auto-approval |
| Context expansion | PR-Agent dynamic context (40/20 lines) | Agent can read surrounding files directly; may reduce false positives but increase tokens |
| CI green / current head / human author / sensitive paths / risky shapes / size caps / label gate | PR-Agent deterministic checks plus workflow shell steps | Much of this is already shell in `pr-agent.yml` and can be reused; verdict/approval logic must move into our code |
| Auto-approval | PR-Agent gated approval | Submit review from publish step only after gates pass; same GitHub Actions approval setting or App token required |
| Review status check | PR-Agent `publish_merge_recommendation_status` | Create our own check run (`checks: write`), or drop the feature |
| `require_ci: false` deferred status | Workflow shell step | Reuse unchanged |
| Serialized concurrency / wait for CI | Workflow concurrency + `wait-for-checks.yml` | Keep identical semantics; a cancelled review job still leaves a cancelled check run that vetoes approval |

### 4.4 Suggested configuration for the workflow contract

Keep the existing caller contract (`auto_approve`, `require_ci`, size caps,
`publish_review_status`, `max_inline_threads`, `REQUESTY_API_KEY`) and replace only the
runtime step, or add a parallel `pi-review.yml` workflow for shadow testing. Keeping the
same inputs and permission model avoids breaking consuming repositories. Note that
`AGENTS.md` requires documenting any new workflow, inputs, secrets, and prerequisites in
`README.md`.

---

## 5. Security risks and mitigations

| Risk | Mitigation |
|---|---|
| Prompt injection via PR title, description, commits, code, `AGENTS.md`, `.pi/` | Treat all PR content as untrusted; disable project resources and context files; restrict tools; keep review policy in the action; use structured output validated in code |
| Agent exfiltrates `REQUESTY_API_KEY` or `GITHUB_TOKEN` | Keep `GITHUB_TOKEN` out of the agent process entirely; use a scoped, spend-limited model key; disable `bash` or sandbox it; restrict network if needed |
| Agent modifies checkout or runs PR code | Read-only tools only, or container with read-only checkout and unprivileged user |
| Malicious extension/package | Load only action-owned extensions; pin Pi version/image digest; verify release `SHA256SUMS` or install with `--ignore-scripts` |
| Model proposes approval on risky PR | Deterministic gates in code cannot be overridden by the model; sensitive paths, risky shapes, size caps, CI, staleness, human-author, and label checks remain mandatory |
| Stale or malformed findings posted | Re-validate `result.json` against the current head and diff in the publish step; skip if the PR moved |
| Cost/latency blow-up from agentic loops | Turn budget, per-call timeout, file/token caps; compare token usage against PR-Agent in shadow mode |
| Community action supply-chain risk | Do not depend on tiny/unmaintained actions in production; vendor only reviewed patterns or build in-house |

---

## 6. Effort and recommendation

**Feasibility:** high for a custom Pi review action; medium for full parity with the
current PR-Agent workflow.

**Main build items:**

1. Action harness (Docker or composite) with pinned Pi and Requesty custom-provider config.
2. Prompt and structured output contract matching the current review policy.
3. Inline comment publishing, in-place summary updates, and finding dedup/state.
4. Deterministic gates and gated auto-approval in code (porting most shell checks from
   `pr-agent.yml`).
5. Large-PR batching/truncation policy and cost controls.
6. Security hardening and tests.

**Suggested path if pursuing:**

1. Build the action in a separate repository or image, review-only, no approval.
2. Run it in shadow mode on this repository alongside `pr-agent.yml` (do not post
   duplicate reviews to PRs; write findings to logs/artifacts first, or post under a
   distinct bot/comment marker).
3. Compare findings, false positives, token cost, latency, and large-PR handling against
   PR-Agent for 2–4 weeks.
4. Only then port the deterministic gates and enable gated auto-approval; keep PR-Agent as
   fallback until metrics justify removing it.

**Do not** adopt one of the existing small community actions as a production replacement
without forking/hardening it; use `qtsolv/pireviewer` for SDK/custom-tool patterns and
`pfrybar-agent/depreview` for the review/publish trust boundary.

---

## 7. References

- Pi repository and README: <https://github.com/earendil-works/pi>
- Pi CLI and modes: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli.md>
- Pi CLI integration: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/cli-integration.md>
- Pi SDK: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/sdk.md>
- Pi providers: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/providers.md>
- Pi models and custom endpoints: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/models.md>
- Pi models configuration: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/models-configuration.md>
- Pi extensions: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/extensions.md>
- Pi virtual models: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/virtual-models.md>
- Pi settings and retries: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/settings.md>
- Pi security: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/security.md>
- Pi containerization: <https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/containerization.md>
- Pi v1.10.0 release: <https://github.com/earendil-works/pi/releases/tag/v1.10.0>
- `qtsolv/pireviewer`: <https://github.com/qtsolv/pireviewer>
- `butttons/pi-action-runner`: <https://github.com/butttons/pi-action-runner>
- `KrystalDeFi/pi-reviewer-action`: <https://github.com/KrystalDeFi/pi-reviewer-action>
- `mattzcarey/shippie`: <https://github.com/mattzcarey/shippie>
- `bluebear-io/baloo-bear`: <https://github.com/bluebear-io/baloo-bear>
- `pfrybar-agent/depreview`: <https://github.com/pfrybar-agent/depreview>
- Existing research: [`automated-pr-review-and-merge.md`](automated-pr-review-and-merge.md)
