#!/usr/bin/env bash
set -euo pipefail

# Discover all forked repos owned by a GitHub user/org, check each one against
# its upstream (parent) repo, and sync only the forks that are behind,
# server-side via `gh repo sync`. Optionally disable GitHub Actions on forks.

usage() {
  cat <<EOF
Usage: $0 [options]

Options:
  -o, --owner <name>   GitHub user/org whose forks to sync (default: authenticated user)
  -n, --dry-run        Show each fork's status and what would be synced, but don't sync
  -f, --force          Hard reset diverged forks to match upstream (DESTRUCTIVE)
  -l, --limit <num>    Max number of repos to list (default: 1000)
  -d, --disable-actions
                       Disable GitHub Actions on the selected forks (before syncing)
      --no-sync        Don't sync; use with --disable-actions for an Actions-only run
  -r, --repo <name>    Only act on this fork (repeatable; 'repo' or 'owner/repo')
  -x, --exclude <name> Skip this fork (repeatable; 'repo' or 'owner/repo')
  -h, --help           Show this help

Examples:
  $0 --dry-run
  $0 --disable-actions --no-sync --exclude my-active-fork
  $0 --disable-actions --repo some-fork --repo other-fork
EOF
}

OWNER=""
DRY_RUN=0
FORCE=0
LIMIT=1000
DISABLE_ACTIONS=0
NO_SYNC=0
REPOS=()
EXCLUDES=()

while [ $# -gt 0 ]; do
  case "$1" in
    -o|--owner)   OWNER="${2:?Missing value for $1}"; shift 2 ;;
    -n|--dry-run) DRY_RUN=1; shift ;;
    -f|--force)   FORCE=1; shift ;;
    -l|--limit)   LIMIT="${2:?Missing value for $1}"; shift 2 ;;
    -d|--disable-actions) DISABLE_ACTIONS=1; shift ;;
    --no-sync)    NO_SYNC=1; shift ;;
    -r|--repo)    REPOS+=("${2:?Missing value for $1}"); shift 2 ;;
    -x|--exclude) EXCLUDES+=("${2:?Missing value for $1}"); shift 2 ;;
    -h|--help)    usage; exit 0 ;;
    *) echo "Error: Unknown option '$1'"; usage; exit 1 ;;
  esac
done

if [ "$NO_SYNC" -eq 1 ] && [ "$DISABLE_ACTIONS" -eq 0 ]; then
  echo "Error: --no-sync without --disable-actions leaves nothing to do."
  exit 1
fi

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
if [ "$NO_SYNC" -eq 0 ] && ! gh auth status 2>&1 | grep -i 'token scopes' | grep -q "'workflow'"; then
  echo "Warning: gh token lacks the 'workflow' scope. Forks whose upstream changed"
  echo "         GitHub Actions workflows will fail to sync. To fix, run:"
  echo "           gh auth refresh -s workflow"
  echo ""
fi

# Fields are separated by ASCII unit separator (\x1f), not tabs: bash merges
# consecutive whitespace delimiters, which would shift fields when one is empty.
SEP=$'\x1f'

# Fetch forks, one per line: fork SEP parent SEP archived SEP branch
# shellcheck disable=SC2086
FORKS=$(gh repo list $OWNER --fork --limit "$LIMIT" \
  --json nameWithOwner,parent,defaultBranchRef,isArchived \
  --jq '.[] | [
          .nameWithOwner,
          (if .parent then "\(.parent.owner.login)/\(.parent.name)" else "" end),
          (.isArchived | tostring),
          (.defaultBranchRef.name // "")
        ] | join("\u001f")')

if [ -z "$FORKS" ]; then
  echo "No forked repositories found."
  exit 0
fi

# True if fork name $1 (owner/repo) matches any of the remaining args,
# given as either 'owner/repo' or just 'repo'.
matches() {
  local fork="$1" pattern
  shift
  for pattern in "$@"; do
    if [ "$pattern" = "$fork" ] || [ "$pattern" = "${fork#*/}" ]; then
      return 0
    fi
  done
  return 1
}

# Fail on unknown --repo/--exclude names; a typo in --exclude would otherwise
# silently act on a fork you meant to leave alone.
ALL_NAMES=$(cut -d "$SEP" -f1 <<< "$FORKS")
for name in "${REPOS[@]}" "${EXCLUDES[@]}"; do
  found=0
  while read -r f; do
    if matches "$f" "$name"; then found=1; break; fi
  done <<< "$ALL_NAMES"
  if [ "$found" -eq 0 ]; then
    echo "Error: '$name' is not one of the forks found."
    exit 1
  fi
done

if [ "${#REPOS[@]}" -gt 0 ] || [ "${#EXCLUDES[@]}" -gt 0 ]; then
  filtered=""
  while IFS= read -r line; do
    fork="${line%%"$SEP"*}"
    if [ "${#REPOS[@]}" -gt 0 ] && ! matches "$fork" "${REPOS[@]}"; then continue; fi
    if [ "${#EXCLUDES[@]}" -gt 0 ] && matches "$fork" "${EXCLUDES[@]}"; then continue; fi
    filtered+="$line"$'\n'
  done <<< "$FORKS"
  FORKS="${filtered%$'\n'}"
  if [ -z "$FORKS" ]; then
    echo "No forks left after applying --repo/--exclude."
    exit 0
  fi
fi

TOTAL=$(printf '%s\n' "$FORKS" | wc -l)

echo "=========================================================="
echo "Forks selected: $TOTAL"
[ "$DRY_RUN" -eq 1 ]         && echo "Mode:        DRY RUN (no changes)"
[ "$DISABLE_ACTIONS" -eq 1 ] && echo "Mode:        DISABLE ACTIONS"
[ "$NO_SYNC" -eq 1 ]         && echo "Mode:        NO SYNC"
[ "$FORCE" -eq 1 ]           && echo "Mode:        FORCE (diverged forks will be hard reset)"
echo "=========================================================="
echo ""

SYNCED=0
CURRENT=0
SKIPPED=0
FAILED=0
WOULD_SYNC=0
DIVERGED=()
FAILED_SCOPE=()
FAILED_OTHER=()
ACT_DISABLED=0
ACT_ALREADY=0
ACT_WOULD=0
ACT_FAILED=()

SYNC_ARGS=()
[ "$FORCE" -eq 1 ] && SYNC_ARGS+=(--force)

while IFS="$SEP" read -r fork parent archived branch; do
  [ -z "$fork" ] && continue
  label="$fork ($branch) <- $parent"

  if [ "$archived" = "true" ]; then
    echo "[SKIP]   $fork (archived)"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  # Disable Actions first, so the sync push below doesn't trigger workflows.
  if [ "$DISABLE_ACTIONS" -eq 1 ]; then
    enabled=$(gh api "repos/$fork/actions/permissions" --jq .enabled </dev/null 2>/dev/null || echo unknown)
    if [ "$enabled" = "false" ]; then
      echo "[ACTIONS] $fork: already disabled"
      ACT_ALREADY=$((ACT_ALREADY + 1))
    elif [ "$DRY_RUN" -eq 1 ]; then
      echo "[DRY]    $fork: would disable Actions"
      ACT_WOULD=$((ACT_WOULD + 1))
    elif out=$(gh api -X PUT "repos/$fork/actions/permissions" -F enabled=false </dev/null 2>&1); then
      echo "[ACTIONS] $fork: disabled"
      ACT_DISABLED=$((ACT_DISABLED + 1))
    else
      echo "[FAIL]   $fork: could not disable Actions"
      printf '         %s\n' "$out"
      ACT_FAILED+=("$fork")
      FAILED=$((FAILED + 1))
    fi
  fi

  [ "$NO_SYNC" -eq 1 ] && continue

  if [ -z "$parent" ]; then
    echo "[SKIP]   $fork (upstream not accessible)"
    SKIPPED=$((SKIPPED + 1))
    continue
  fi

  # Compare upstream's default branch (HEAD) with the fork's default branch.
  # status is one of: identical, ahead, behind, diverged.
  # Read from /dev/null so gh can't consume the loop's stdin.
  cmp=$(gh api "repos/$parent/compare/HEAD...${fork%%/*}:${fork#*/}:$branch" \
    --jq '"\(.status) \(.ahead_by) \(.behind_by)"' </dev/null 2>/dev/null || true)
  read -r status ahead behind <<< "$cmp"
  status="${status:-unknown}"

  case "$status" in
    identical)
      echo "[CURRENT] $label"
      CURRENT=$((CURRENT + 1))
      continue
      ;;
    ahead)
      echo "[CURRENT] $label (fork is $ahead ahead, nothing to pull)"
      CURRENT=$((CURRENT + 1))
      continue
      ;;
    diverged)
      if [ "$FORCE" -eq 0 ]; then
        echo "[DIVERGED] $label ($ahead fork-only commit(s), $behind behind)"
        DIVERGED+=("$fork")
        continue
      fi
      detail="diverged, $behind behind; FORCE will discard $ahead commit(s)"
      ;;
    behind)  detail="$behind behind" ;;
    *)       detail="status unknown, attempting sync" ;;
  esac

  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY]    $label ($detail)"
    WOULD_SYNC=$((WOULD_SYNC + 1))
    continue
  fi

  if output=$(gh repo sync "$fork" "${SYNC_ARGS[@]}" </dev/null 2>&1); then
    echo "[OK]     $label ($detail)"
    SYNCED=$((SYNCED + 1))
  else
    FAILED=$((FAILED + 1))
    echo "[FAIL]   $label ($detail)"
    if grep -q '`workflow` scope' <<< "$output"; then
      echo "         upstream changed GitHub Actions workflows; token needs 'workflow' scope"
      FAILED_SCOPE+=("$fork")
    else
      printf '         %s\n' "$output"
      FAILED_OTHER+=("$fork")
    fi
  fi
done <<< "$FORKS"

echo ""
echo "=========================================================="
if [ "$DISABLE_ACTIONS" -eq 1 ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "Actions: would disable $ACT_WOULD | already disabled $ACT_ALREADY"
  else
    echo "Actions: disabled $ACT_DISABLED | already disabled $ACT_ALREADY | failed ${#ACT_FAILED[@]}"
  fi
fi
if [ "$NO_SYNC" -eq 1 ]; then
  [ "$SKIPPED" -gt 0 ] && echo "Skipped: $SKIPPED"
elif [ "$DRY_RUN" -eq 1 ]; then
  echo "Would sync: $WOULD_SYNC | Current: $CURRENT | Diverged: ${#DIVERGED[@]} | Skipped: $SKIPPED"
else
  echo "Synced: $SYNCED | Current: $CURRENT | Diverged: ${#DIVERGED[@]} | Skipped: $SKIPPED | Failed: $FAILED"
fi
if [ "${#ACT_FAILED[@]}" -gt 0 ]; then
  echo ""
  echo "Could not disable Actions (see errors above):"
  printf '  - %s\n' "${ACT_FAILED[@]}"
fi
if [ "${#DIVERGED[@]}" -gt 0 ]; then
  echo ""
  echo "Diverged, not synced (--force hard resets, DISCARDING fork-only commits):"
  printf '  - %s\n' "${DIVERGED[@]}"
fi
if [ "${#FAILED_SCOPE[@]}" -gt 0 ]; then
  echo ""
  echo "Needs 'workflow' token scope (run: gh auth refresh -s workflow):"
  printf '  - %s\n' "${FAILED_SCOPE[@]}"
fi
if [ "${#FAILED_OTHER[@]}" -gt 0 ]; then
  echo ""
  echo "Other failures (see errors above):"
  printf '  - %s\n' "${FAILED_OTHER[@]}"
fi
echo "=========================================================="

[ "$FAILED" -eq 0 ]
