#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-scan}"
TARGET_DIR="${INDIEPRISE_PROJECT_DIR:-${GITHUB_WORKSPACE:-.}}"
LOG_DIR="/tmp/indieprise-bootstrap-logs"
mkdir -p "$LOG_DIR"

MIN_SEVERITY="${INDIEPRISE_MIN_SEVERITY:-medium}"
FAIL_ON_CVE="${INDIEPRISE_FAIL_ON_CVE:-false}"
CVE_ONLY="${INDIEPRISE_CVE_ONLY:-false}"
MECHANICAL="${INDIEPRISE_MECHANICAL:-false}"
SKILL="${INDIEPRISE_SKILL:-}"
MAX_COST="${INDIEPRISE_MAX_COST:-}"
OUTPUT_MODE="${INDIEPRISE_OUTPUT_MODE:-pr}"
ALLOW_PUBLIC_PR="${INDIEPRISE_ALLOW_PUBLIC_PR:-false}"
REVIEW_RANGE="${INDIEPRISE_REVIEW_RANGE:-}"
REVIEW_LEVEL="${INDIEPRISE_REVIEW_LEVEL:-medium}"
COMMENT_PR="${INDIEPRISE_COMMENT_PR:-false}"
MODEL="${INDIEPRISE_MODEL:-}"

# Ensure PATH includes ~/.indieprise/bin in case script is invoked standalone.
export PATH="${HOME}/.indieprise/bin:${PATH}"

has_llm_key() {
  [ -n "${INDIEPRISE_LLM_KEY:-}${ANTHROPIC_API_KEY:-}${OPENAI_API_KEY:-}${GEMINI_API_KEY:-}${OPENROUTER_API_KEY:-}" ]
}

post_pr_comment() {
  local marker="$1" body_file="$2"
  if [ "$COMMENT_PR" != "true" ] || [ -z "${PR_NUMBER:-}" ] || [ ! -s "$body_file" ]; then
    return 0
  fi
  if ! command -v gh >/dev/null 2>&1; then
    echo "::warning::gh CLI not available — skipping PR comment"
    return 0
  fi

  local full_body="/tmp/indieprise-pr-comment.md"
  {
    echo "<!-- ${marker} -->"
    cat "$body_file"
  } > "$full_body"

  local existing_id=""
  existing_id=$(gh api "repos/${GITHUB_REPOSITORY}/issues/${PR_NUMBER}/comments" \
    --jq ".[] | select(.body | contains(\"<!-- ${marker} -->\")) | .id" 2>/dev/null | head -1 || true)

  if [ -n "$existing_id" ]; then
    gh api -X PATCH "repos/${GITHUB_REPOSITORY}/issues/comments/${existing_id}" -F "body=@${full_body}" >/dev/null 2>&1 \
      && echo "Updated existing PR #${PR_NUMBER} comment (${existing_id})" \
      || echo "::warning::Failed to update PR #${PR_NUMBER} comment"
  else
    gh pr comment "$PR_NUMBER" --body-file "$full_body" >/dev/null 2>&1 \
      && echo "Posted comment on PR #${PR_NUMBER}" \
      || echo "::warning::Failed to post PR #${PR_NUMBER} comment"
  fi
}

render_cve_summary() {
  local cve_json="$1" out_md="$2"
  local total
  total=$(jq -r '.total_findings // 0' "$cve_json" 2>/dev/null || echo "0")
  local deps
  deps=$(jq -r '.total_dependencies // 0' "$cve_json" 2>/dev/null || echo "0")

  {
    echo "### Migrataur CVE Scan (\`min-severity: ${MIN_SEVERITY}\`)"
    echo ""
    echo "- **Dependencies scanned:** ${deps}"
    echo "- **Vulnerabilities found:** ${total}"
    echo ""
    if [ "$total" -gt 0 ]; then
      echo "| Severity | Package | Advisory | Fix Version | Summary |"
      echo "|---|---|---|---|---|"
      jq -r '.findings[:30][] | "| \(.severity // "-") | `\(.package // "-")` | `\(.vuln_id // "-")` | `\(.fixed_version // "—")` | \((.summary // "") | gsub("\\|"; "/") | gsub("\n"; " ")) |"' "$cve_json" 2>/dev/null || true
      echo ""
    else
      echo "No vulnerabilities found at or above \`${MIN_SEVERITY}\` severity."
      echo ""
    fi
    if [ -z "${INDIEPRISE_API_KEY:-}" ]; then
      echo "> **Auto-fix these CVEs & unlock 191 migration skills:** add \`INDIEPRISE_API_KEY\` from [indieprise.com/settings/api-keys](https://indieprise.com/settings/api-keys) and switch to \`mode: migrate\`."
      echo ""
    fi
  } > "$out_md"
}

render_scan_summary() {
  local scan_json="$1" cve_json="$2" out_md="$3"
  {
    echo "## Indieprise Migrataur Scan"
    echo ""
    if [ -f "$scan_json" ] && jq empty "$scan_json" 2>/dev/null; then
      echo "### Detected Stack"
      echo ""
      jq -r '
        (.analyze.detections // [])[] |
        "- **\(.language // "unknown")** (`\(.build_system // "unknown")`): " +
        ((.frameworks // []) | map("\(.name)\(if .version then " " + .version else "" end)") | if length > 0 then join(", ") else "no frameworks detected" end)
      ' "$scan_json" 2>/dev/null || true
      echo ""

      local outdated_count
      outdated_count=$(jq -r '(.check_updates.outdated // .outdated // []) | length' "$scan_json" 2>/dev/null || echo "0")
      if [ "$outdated_count" -gt 0 ]; then
        echo "### Outdated Dependencies (${outdated_count})"
        echo ""
        echo "| Package | Current | Latest |"
        echo "|---|---|---|"
        jq -r '(.check_updates.outdated // .outdated // [])[:25][] | "| `\(.name // .package // "-")` | `\(.current // "-")` | `\(.latest // "-")` |"' "$scan_json" 2>/dev/null || true
        echo ""
      fi
    fi

    if [ -f "$cve_json" ] && jq empty "$cve_json" 2>/dev/null; then
      render_cve_summary "$cve_json" "${out_md}.cve"
      cat "${out_md}.cve"
      rm -f "${out_md}.cve"
    fi
  } > "$out_md"
}

require_api_key() {
  if [ -z "${INDIEPRISE_API_KEY:-}" ]; then
    echo "::error::INDIEPRISE_API_KEY is required for mode '${MODE}'. Create an API key at https://indieprise.com/settings/api-keys and pass it via the 'api-key' input or INDIEPRISE_API_KEY secret."
    exit 1
  fi
}

case "$MODE" in
  cve)
    echo "::group::Run migrataur cve-scan (zero-auth)"
    REPORT_DIR="${TARGET_DIR}/.migrataur"
    mkdir -p "$REPORT_DIR"
    CVE_JSON="${REPORT_DIR}/cve-report.json"
    CVE_MD="${REPORT_DIR}/cve-report.md"

    set +e
    migrataur cve-scan --json --min-severity "$MIN_SEVERITY" "$TARGET_DIR" \
      >"$CVE_JSON" 2>"$LOG_DIR/migrataur-cve.stderr"
    EXIT_CODE=$?
    set -e

    if [ $EXIT_CODE -ne 0 ]; then
      echo "::error::migrataur cve-scan failed (exit $EXIT_CODE)"
      cat "$LOG_DIR/migrataur-cve.stderr"
      cat "$CVE_JSON"
      exit $EXIT_CODE
    fi

    CVE_COUNT=$(jq -r '.total_findings // 0' "$CVE_JSON" 2>/dev/null || echo "0")
    render_cve_summary "$CVE_JSON" "$CVE_MD"
    cat "$CVE_MD"
    [ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$CVE_MD" >> "$GITHUB_STEP_SUMMARY"
    post_pr_comment "indieprise-cve-scan" "$CVE_MD"

    echo "report_dir=${REPORT_DIR}" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "cve_count=${CVE_COUNT}" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "SCAN_REPORT_DIR=${REPORT_DIR}" >> "${GITHUB_ENV:-/dev/null}"
    echo "::endgroup::"

    if [ "$FAIL_ON_CVE" = "true" ] && [ "$CVE_COUNT" -gt 0 ]; then
      echo "::error::Found ${CVE_COUNT} CVE(s) at or above '${MIN_SEVERITY}' severity (fail-on-cve=true)."
      exit 1
    fi
    ;;

  scan)
    require_api_key
    echo "::group::Run migrataur scan + cve-scan"
    REPORT_DIR="${TARGET_DIR}/.migrataur"
    mkdir -p "$REPORT_DIR"
    SCAN_JSON="${REPORT_DIR}/scan.json"
    CVE_JSON="${REPORT_DIR}/cve-report.json"
    SUMMARY_MD="${REPORT_DIR}/summary.md"

    set +e
    migrataur cve-scan --json --min-severity "$MIN_SEVERITY" "$TARGET_DIR" \
      >"$CVE_JSON" 2>"$LOG_DIR/migrataur-cve.stderr"
    CVE_EXIT=$?

    migrataur scan --json "$TARGET_DIR" \
      >"$SCAN_JSON" 2>"$LOG_DIR/migrataur-scan.stderr"
    SCAN_EXIT=$?
    set -e

    if [ $SCAN_EXIT -ne 0 ]; then
      echo "::error::migrataur scan failed (exit $SCAN_EXIT)"
      cat "$LOG_DIR/migrataur-scan.stderr"
      cat "$SCAN_JSON"
      exit $SCAN_EXIT
    fi
    if [ $CVE_EXIT -ne 0 ]; then
      echo "::warning::migrataur cve-scan exited with $CVE_EXIT (continuing with scan results)"
      cat "$LOG_DIR/migrataur-cve.stderr"
    fi

    # Also run full migration hop planning (--scan-only) when requested or LLM key present.
    set +e
    migrataur migrate --project-dir "$TARGET_DIR" --scan-only --json \
      >"$LOG_DIR/migrataur-plan.stdout" 2>"$LOG_DIR/migrataur-plan.stderr"
    PLAN_EXIT=$?
    set -e
    if [ $PLAN_EXIT -ne 0 ]; then
      echo "::warning::migrataur --scan-only plan generation exited with $PLAN_EXIT (deterministic scan + CVE results still available)"
      cat "$LOG_DIR/migrataur-plan.stderr"
    fi

    CVE_COUNT=$(jq -r '.total_findings // 0' "$CVE_JSON" 2>/dev/null || echo "0")
    render_scan_summary "$SCAN_JSON" "$CVE_JSON" "$SUMMARY_MD"

    if [ -f "${REPORT_DIR}/scan-report.md" ]; then
      {
        echo ""
        echo "### Migration Plan Report"
        echo ""
        cat "${REPORT_DIR}/scan-report.md"
      } >> "$SUMMARY_MD"
    fi

    cat "$SUMMARY_MD"
    [ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$SUMMARY_MD" >> "$GITHUB_STEP_SUMMARY"
    post_pr_comment "indieprise-scan" "$SUMMARY_MD"

    echo "report_dir=${REPORT_DIR}" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "cve_count=${CVE_COUNT}" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "SCAN_REPORT_DIR=${REPORT_DIR}" >> "${GITHUB_ENV:-/dev/null}"
    echo "::endgroup::"

    if [ "$FAIL_ON_CVE" = "true" ] && [ "$CVE_COUNT" -gt 0 ]; then
      echo "::error::Found ${CVE_COUNT} CVE(s) at or above '${MIN_SEVERITY}' severity (fail-on-cve=true)."
      exit 1
    fi
    ;;

  migrate)
    require_api_key
    if [ "$ALLOW_PUBLIC_PR" != "true" ] && { [ "$OUTPUT_MODE" = "pr" ] || [ "$OUTPUT_MODE" = "patch-and-pr" ]; }; then
      echo "::group::Public repo safety check"
      VISIBILITY=$(gh repo view "$GITHUB_REPOSITORY" --json visibility -q .visibility 2>/dev/null || echo "UNKNOWN")
      echo "Repo visibility: $VISIBILITY"
      if [ "$VISIBILITY" = "PUBLIC" ]; then
        echo "::error::PR creation disabled on public repos by default. Set 'allow-public-pr: true' or use 'output-mode: patch' to override."
        exit 1
      fi
      echo "::endgroup::"
    fi

    # Ensure git identity exists for commits/branches created by migrataur.
    if ! git config user.email >/dev/null 2>&1; then
      git config user.name "indieprise[bot]"
      git config user.email "indieprise[bot]@users.noreply.github.com"
    fi

    echo "::group::Run migrataur migrate"
    REPORT_DIR="${TARGET_DIR}/.migrataur"
    mkdir -p "$REPORT_DIR"

    ARGS=(migrate --project-dir "$TARGET_DIR" --output-mode "$OUTPUT_MODE" --min-severity "$MIN_SEVERITY" --json)
    if [ "$MECHANICAL" = "true" ] || ! has_llm_key; then
      echo "Running in deterministic --mechanical mode (Tier 1 transforms, zero LLM cost)"
      ARGS+=(--mechanical)
    fi
    [ "$CVE_ONLY" = "true" ] && ARGS+=(--cve-only)
    [ -n "$SKILL" ] && ARGS+=(--skill "$SKILL")
    [ -n "$MAX_COST" ] && ARGS+=(--max-cost "$MAX_COST")

    set +e
    RUST_LOG=info migrataur "${ARGS[@]}" \
      >"$LOG_DIR/migrataur-migrate.stdout" 2>"$LOG_DIR/migrataur-migrate.stderr"
    MIG_EXIT=$?
    set -e

    cat "$LOG_DIR/migrataur-migrate.stdout"
    if [ $MIG_EXIT -ne 0 ]; then
      echo "::error::migrataur migrate failed (exit $MIG_EXIT)"
      cat "$LOG_DIR/migrataur-migrate.stderr"
      exit $MIG_EXIT
    fi

    if [ -f "${REPORT_DIR}/migration-report.md" ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
      cat "${REPORT_DIR}/migration-report.md" >> "$GITHUB_STEP_SUMMARY"
    fi

    echo "report_dir=${REPORT_DIR}" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "cve_count=0" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "::endgroup::"
    ;;

  review)
    require_api_key
    echo "::group::Run prexplainer review"
    REPORT_DIR="${TARGET_DIR}/.prexplainer"
    mkdir -p "$REPORT_DIR"
    REVIEW_MD="${REPORT_DIR}/review.md"

    RANGE="$REVIEW_RANGE"
    if [ -z "$RANGE" ]; then
      if [ -n "${PR_BASE_SHA:-}" ] && [ -n "${PR_HEAD_SHA:-}" ]; then
        RANGE="${PR_BASE_SHA}..${PR_HEAD_SHA}"
      else
        RANGE="HEAD~1..HEAD"
      fi
    fi

    ARGS=(review --path "$TARGET_DIR" --range "$RANGE" --format markdown --level "$REVIEW_LEVEL" --consent)
    [ -n "$MODEL" ] && ARGS+=(--model "$MODEL")

    echo "Reviewing range ${RANGE} (level=${REVIEW_LEVEL})..."
    set +e
    prexplainer "${ARGS[@]}" >"$REVIEW_MD" 2>"$LOG_DIR/prexplainer-review.stderr"
    REV_EXIT=$?
    set -e

    if [ $REV_EXIT -ne 0 ]; then
      echo "::error::prexplainer review failed (exit $REV_EXIT)"
      cat "$LOG_DIR/prexplainer-review.stderr"
      cat "$REVIEW_MD"
      exit $REV_EXIT
    fi

    cat "$REVIEW_MD"
    [ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$REVIEW_MD" >> "$GITHUB_STEP_SUMMARY"
    post_pr_comment "indieprise-prexplainer-review" "$REVIEW_MD"

    echo "report_dir=${REPORT_DIR}" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "cve_count=0" >> "${GITHUB_OUTPUT:-/dev/null}"
    echo "::endgroup::"
    ;;

  *)
    echo "::error::Unknown mode: '${MODE}'. Valid modes are 'scan', 'cve', 'migrate', or 'review'."
    exit 1
    ;;
esac

echo "INDIEPRISE_LOG_DIR=${LOG_DIR}" >> "${GITHUB_ENV:-/dev/null}"
