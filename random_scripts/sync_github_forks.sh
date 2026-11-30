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

# Syncing upstream commits that touch .github/workflows/ requires the
# `workflow` token scope; warn up front instead of failing per-repo.
if ! gh auth status 2>&1 | grep -i 'token scopes' | grep -q "'workflow'"; then
  echo "Warning: gh token lacks the 'workflow' scope. Forks whose upstream changed"
  echo "         GitHub Actions workflows will fail to sync. To fix, run:"
  echo "           gh auth refresh -s workflow"
  echo ""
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
FAILED_SCOPE=()
FAILED_DIVERGED=()
FAILED_OTHER=()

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
    FAILED=$((FAILED + 1))
    if grep -q '`workflow` scope' <<< "$output"; then
      echo "[FAIL]   $fork ($branch) <- $parent"
      echo "         upstream changed GitHub Actions workflows; token needs 'workflow' scope"
      FAILED_SCOPE+=("$fork")
      continue
    fi

    # gh's error here can be misleading (e.g. a 404), so ask the compare API
    # whether the fork has commits upstream doesn't.
    up_branch=$(gh api "repos/$parent" --jq .default_branch </dev/null 2>/dev/null || true)
    cmp=$(gh api "repos/$parent/compare/${up_branch:-$branch}...${fork%%/*}:${fork#*/}:$branch" \
      --jq '"\(.status) \(.ahead_by) \(.behind_by)"' </dev/null 2>/dev/null || true)
    read -r cmp_status cmp_ahead cmp_behind <<< "$cmp"

    echo "[FAIL]   $fork ($branch) <- $parent"
    if [ "${cmp_status:-}" = "diverged" ]; then
      echo "         diverged: fork has $cmp_ahead commit(s) not in upstream, $cmp_behind behind"
      FAILED_DIVERGED+=("$fork")
    else
      printf '         %s\n' "$output"
      FAILED_OTHER+=("$fork")
    fi
  fi
done <<< "$FORKS"

echo ""
echo "=========================================================="
if [ "$DRY_RUN" -eq 1 ]; then
  echo "Dry run complete. Would sync: $((TOTAL - SKIPPED)), skipped: $SKIPPED"
else
  echo "Synced: $SYNCED | Skipped: $SKIPPED | Failed: $FAILED"
  if [ "${#FAILED_SCOPE[@]}" -gt 0 ]; then
    echo ""
    echo "Needs 'workflow' token scope (run: gh auth refresh -s workflow):"
    printf '  - %s\n' "${FAILED_SCOPE[@]}"
  fi
  if [ "${#FAILED_DIVERGED[@]}" -gt 0 ]; then
    echo ""
    echo "Diverged from upstream (--force hard resets, DISCARDING fork-only commits):"
    printf '  - %s\n' "${FAILED_DIVERGED[@]}"
  fi
  if [ "${#FAILED_OTHER[@]}" -gt 0 ]; then
    echo ""
    echo "Other failures (see errors above):"
    printf '  - %s\n' "${FAILED_OTHER[@]}"
  fi
fi
echo "=========================================================="

[ "$FAILED" -eq 0 ]
