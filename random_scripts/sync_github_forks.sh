#!/usr/bin/env bash
set -euo pipefail

# Discover all forked repos owned by a GitHub user/org and sync each one's
# default branch with its upstream (parent) repo, server-side via `gh repo sync`.

usage() {
  cat <<EOF
Usage: $0 [options]

Options:
  -o, --owner <name>   GitHub user/org whose forks to sync (default: authenticated user)
  -n, --dry-run        List forks that would be synced, but don't sync
  -f, --force          Hard reset diverged forks to match upstream (DESTRUCTIVE)
  -l, --limit <num>    Max number of repos to list (default: 1000)
  -h, --help           Show this help
EOF
}

OWNER=""
DRY_RUN=0
FORCE=0
LIMIT=1000

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--owner)   OWNER="${2:?Missing value for $1}"; shift 2 ;;
    -n|--dry-run) DRY_RUN=1; shift ;;
    -f|--force)   FORCE=1; shift ;;
    -l|--limit)   LIMIT="${2:?Missing value for $1}"; shift 2 ;;
    -h|--help)    usage; exit 0 ;;
    *) echo "Error: Unknown option '$1'"; usage; exit 1 ;;
  esac
done

if ! command -v gh >/dev/null 2>&1; then
  echo "Error: 'gh' (GitHub CLI) is not installed."
  exit 1
fi

if ! gh auth status >/dev/null 2>&1; then
  echo "Error: 'gh' is not authenticated. Run: gh auth login"
  exit 1
fi

# Fetch forks as tab-separated: fork  parent  branch  archived
# shellcheck disable=SC2086
FORKS=$(gh repo list $OWNER --fork --limit "$LIMIT" \
  --json nameWithOwner,parent,defaultBranchRef,isArchived \
  --jq '.[] | [
          .nameWithOwner,
          (if .parent then "\(.parent.owner.login)/\(.parent.name)" else "" end),
          (.defaultBranchRef.name // ""),
          .isArchived
        ] | @tsv')

if [ -z "$FORKS" ]; then
  echo "No forked repositories found."
  exit 0
fi

TOTAL=$(printf '%s\n' "$FORKS" | wc -l)

echo "=========================================================="
echo "Forks found: $TOTAL"
[ "$DRY_RUN" -eq 1 ] && echo "Mode:        DRY RUN (no changes)"
[ "$FORCE" -eq 1 ]   && echo "Mode:        FORCE (diverged branches will be hard reset)"
echo "=========================================================="
echo ""

SYNCED=0
SKIPPED=0
FAILED=0
FAILED_LIST=()

SYNC_ARGS=()
[ "$FORCE" -eq 1 ] && SYNC_ARGS+=(--force)

while IFS=$'\t' read -r fork parent branch archived; do
  [ -z "$fork" ] && continue

  if [ "$archived" = "true" ]; then
    echo "[SKIP]   $fork (archived)"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  if [ -z "$parent" ]; then
    echo "[SKIP]   $fork (upstream not accessible)"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY]    $fork ($branch) <- $parent"
    continue
  fi

  # Read from /dev/null so gh can't consume the loop's stdin
  if output=$(gh repo sync "$fork" "${SYNC_ARGS[@]}" </dev/null 2>&1); then
    echo "[OK]     $fork ($branch) <- $parent"
    SYNCED=$((SYNCED + 1))
  else
    echo "[FAIL]   $fork ($branch) <- $parent"
    printf '         %s\n' "$output"
    FAILED=$((FAILED + 1))
    FAILED_LIST+=("$fork")
  fi
done <<< "$FORKS"

echo ""
echo "=========================================================="
if [ "$DRY_RUN" -eq 1 ]; then
  echo "Dry run complete. Would sync: $((TOTAL - SKIPPED)), skipped: $SKIPPED"
else
  echo "Synced: $SYNCED | Skipped: $SKIPPED | Failed: $FAILED"
  if [ "$FAILED" -gt 0 ]; then
    echo ""
    echo "Failed forks (often diverged; re-run with --force to hard reset):"
    printf '  - %s\n' "${FAILED_LIST[@]}"
  fi
fi
echo "=========================================================="

[ "$FAILED" -eq 0 ]
