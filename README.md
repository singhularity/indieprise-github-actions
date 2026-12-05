# indieprise-github-actions

Zero-install GitHub Actions composite action for the **Indieprise** suite — run **Migrataur** (migration scanning, CVE detection, automated migration PRs) and **PRExplainer** (severity-graded PR code reviews) directly in CI.

## Highlights

- **Zero local installs & no private-repo PAT required** — downloads verified, SHA-256 checksummed binaries directly from public Cloudflare R2 (`linux-amd64` and `linux-arm64`), cached by resolved release version.
- **No Ollama or Node agent overhead** — uses Migrataur (`v0.8+`) and PRExplainer (`v0.11+`) native Rust CLIs directly.
- **4 modes in one action:**
  - `scan` — stack detection, outdated dependencies, CVE scan, and migration hop planning with a Markdown GitHub Step Summary.
  - `cve` — fast OSV.dev dependency vulnerability scan with optional `fail-on-cve` CI gating.
  - `migrate` — automated migration PRs (deterministic `--mechanical` Tier 1 mode at zero LLM cost by default, or full Tier 1–3 with an optional LLM key).
  - `review` — PRExplainer PR code reviews posted to the Step Summary and optionally as a sticky PR comment.

## Quick Start

### 1. Instant CVE Gate — **zero install, zero signup, zero secrets**

Drop this into `.github/workflows/cve-gate.yml` on any repo and get OSV.dev CVE tables on every PR in seconds:

```yaml
name: CVE Gate
on: [pull_request]

jobs:
  cve:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write
    steps:
      - uses: actions/checkout@v4
      - uses: singhularity/indieprise-github-actions/run@main
        with:
          mode: cve
          min-severity: high
          fail-on-cve: true
          comment-pr: true
```

To unlock **full migration scanning (`mode: scan`), automated fix PRs (`mode: migrate`), and PRExplainer PR reviews (`mode: review`)**, create an API key at [indieprise.com/settings/api-keys](https://indieprise.com/settings/api-keys) and save it as the `INDIEPRISE_API_KEY` repository secret.

### 2. Weekly migration & CVE scan

```yaml
name: Indieprise Scan
on:
  schedule:
    - cron: '0 6 * * 1'   # Mondays 06:00 UTC
  workflow_dispatch:

jobs:
  scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: singhularity/indieprise-github-actions/run@main
        with:
          mode: scan
          api-key: ${{ secrets.INDIEPRISE_API_KEY }}
```

### 3. Automated migration PR (zero-LLM mechanical or full Tier 1–3)

```yaml
name: Indieprise Migrate
on:
  workflow_dispatch:
    inputs:
      cve-only:
        type: boolean
        default: false

jobs:
  migrate:
    runs-on: ubuntu-latest
    permissions:
      contents: write
      pull-requests: write
    steps:
      - uses: actions/checkout@v4
      - uses: singhularity/indieprise-github-actions/run@main
        with:
          mode: migrate
          api-key: ${{ secrets.INDIEPRISE_API_KEY }}
          llm-key: ${{ secrets.ANTHROPIC_API_KEY }}   # omit for zero-LLM --mechanical mode
          cve-only: ${{ inputs.cve-only }}
```

### 4. Automated PR review with PRExplainer

```yaml
name: PRExplainer Review
on: [pull_request]

jobs:
  review:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      pull-requests: write
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - uses: singhularity/indieprise-github-actions/run@main
        with:
          mode: review
          api-key: ${{ secrets.INDIEPRISE_API_KEY }}
          comment-pr: true
```

## Inputs

| Input | Default | Description |
|-------|---------|-------------|
| `mode` | `scan` | `scan` \| `cve` \| `migrate` \| `review` |
| `api-key` | `""` | Indieprise API key (`ipk_...`). Also reads `INDIEPRISE_API_KEY` or legacy `INDIEPRISE_CONFIG_KEY` env var. |
| `project-dir` | `GITHUB_WORKSPACE` | Path to project root |
| `llm-key` | `""` | Optional Anthropic, OpenAI, Gemini, or OpenRouter key (auto-detected from prefix) |
| `model` | `""` | Optional LLM model override |
| `migrataur-version` | `latest` | Migrataur release version on R2 |
| `prexplainer-version` | `latest` | PRExplainer release version on R2 |
| `min-severity` | `medium` | Minimum CVE severity (`critical` \| `high` \| `medium` \| `low`) |
| `fail-on-cve` | `false` | Fail step when CVEs >= `min-severity` are detected |
| `cve-only` | `false` | In `migrate` mode, run only CVE fix hops |
| `mechanical` | `false` | In `migrate` mode, run deterministic Tier 1 transforms only (auto-enabled if no LLM key is set) |
| `skill` | `""` | Force a specific migration skill (e.g. `vite-7-to-8`) |
| `max-cost` | `""` | Maximum LLM spend in USD for Tier 3 steps |
| `output-mode` | `pr` | `migrate` output: `pr` \| `patch` \| `report-only` \| `patch-and-pr` |
| `allow-public-pr` | `false` | Allow `migrate` to open PRs on public repositories |
| `review-range` | auto | Git commit range for `review` mode (auto-detected on `pull_request`) |
| `review-level` | `medium` | Finding level for `review`: `critical` \| `medium` \| `all` |
| `comment-pr` | `false` | Post/update a sticky summary comment on PRs |

## Outputs

| Output | Description |
|--------|-------------|
| `report-dir` | Path to generated report artifacts (`.migrataur` or `.prexplainer`) |
| `cve-count` | Number of CVE findings detected (`scan` / `cve`) |
| `migrataur-version` | Resolved Migrataur version installed |
| `prexplainer-version` | Resolved PRExplainer version installed |

## Safety

By default, `migrate` refuses to open PRs on public repositories unless `allow-public-pr: true` is explicitly configured (or `output-mode: patch` is used).
