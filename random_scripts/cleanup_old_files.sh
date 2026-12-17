#!/usr/bin/env bash

# Usage: ./cleanup_old_files.sh <directory_path> [days_to_keep] [--dry-run]
# Example: ./cleanup_old_files.sh /path/to/logs 30 --dry-run
#
# Deletes files in <directory_path> (non-recursive) named YYYY-MM-DD_* whose
# filename date is older than [days_to_keep] (default: 30).

usage() {
    echo "Usage: $(basename "$0") <directory_path> [days_to_keep] [--dry-run]" >&2
    exit 1
}

DRY_RUN=false
POSITIONAL=()

# --dry-run may appear anywhere; everything else is positional
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        -h|--help) usage ;;
        -*) echo "Error: Unknown option '$arg'." >&2; usage ;;
        *) POSITIONAL+=("$arg") ;;
    esac
done

# Target dir is required so scheduled jobs never fall back to the cwd
(( ${#POSITIONAL[@]} >= 1 && ${#POSITIONAL[@]} <= 2 )) || usage

TARGET_DIR="${POSITIONAL[0]}"
DAYS="${POSITIONAL[1]:-30}"

if [[ ! "$DAYS" =~ ^[0-9]+$ ]]; then
    echo "Error: days_to_keep must be a non-negative integer (got '$DAYS')." >&2
    exit 1
fi

# Validate target directory
if [[ ! -d "$TARGET_DIR" ]]; then
    echo "Error: Directory '$TARGET_DIR' does not exist." >&2
    exit 1
fi

# Calculate cutoff timestamp (00:00:00 of N days ago)
CUTOFF_EPOCH=$(date -d "$DAYS days ago 00:00:00" +%s 2>/dev/null)

if [[ -z "$CUTOFF_EPOCH" ]]; then
    echo "Error: Unable to calculate cutoff date. Ensure GNU 'date' is available." >&2
    exit 1
fi

CUTOFF_DATE_STR=$(date -d "@$CUTOFF_EPOCH" '+%Y-%m-%d')
echo "Target Directory : $TARGET_DIR"
echo "Retention Period : $DAYS days (Deleting files dated prior to $CUTOFF_DATE_STR)"
if [ "$DRY_RUN" = true ]; then
    echo "Mode             : DRY RUN (No files will actually be deleted)"
fi
echo "--------------------------------------------------------"

# Enable nullglob so the loop skips smoothly if no files match
shopt -s nullglob

# Match non-recursively for YYYY-MM-DD_* pattern
for file_path in "$TARGET_DIR"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]_*; do
    # Skip if not a regular file
    [[ -f "$file_path" ]] || continue

    filename=$(basename "$file_path")
    date_part="${filename:0:10}"

    # Parse date from filename into epoch seconds
    file_epoch=$(date -d "$date_part" +%s 2>/dev/null)

    # Skip if the date string in the filename was invalid (e.g., 2023-02-31)
    if [[ -z "$file_epoch" ]]; then
        continue
    fi

    # Delete if the date in the filename is older than the cutoff date
    if (( file_epoch < CUTOFF_EPOCH )); then
        if [ "$DRY_RUN" = true ]; then
            echo "[WOULD DELETE] $filename (File date: $date_part)"
        else
            echo "[DELETING]     $filename (File date: $date_part)"
            rm -- "$file_path"
        fi
    fi
done

shopt -u nullglob
