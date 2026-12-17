# cleanup_old_files.sh

Deletes files whose names start with a `YYYY-MM-DD_` date stamp once that date is older than a retention period. The age comes from the date in the **filename**, not the file's modification time. It is meant to be reused: pass a different directory (and retention period) for each scheduled job.

## Requirements

- Bash
- GNU `date` (for `date -d`). The default on Linux. macOS needs `coreutils` (`gdate`).

## Usage

```bash
./cleanup_old_files.sh <directory_path> [days_to_keep] [--dry-run]
```

| Argument | Meaning |
|----------|---------|
| `<directory_path>` | Directory to clean. **Required**, so a scheduled job never falls back to its working directory |
| `[days_to_keep]` | Retention period in days, as a whole number (default: `30`) |
| `--dry-run` | Show what would be deleted without deleting anything. Can go anywhere on the command line |
| `-h, --help` | Show usage |

**Examples:**

```bash
./cleanup_old_files.sh /path/to/logs --dry-run   # preview, 30-day retention
./cleanup_old_files.sh /path/to/logs 30          # delete files dated more than 30 days ago
./cleanup_old_files.sh /path/to/backups 90       # different directory, 90-day retention
```

## Matching rules

- Only files directly in `<directory_path>` are checked. Subdirectories are not searched.
- Only regular files named `YYYY-MM-DD_*` match (e.g. `2026-01-15_backup.tar.gz`). Everything else is left alone.
- Filenames with an invalid date (e.g. `2026-02-31_x`) are skipped.
- The cutoff is midnight at the start of the day `days_to_keep` days ago. A file is deleted if its filename date is **before** that day. With `30`, a file dated exactly 30 days ago is kept.
- `0` deletes every matching file dated before today.

## Output

| Label | Meaning |
|-------|---------|
| `[WOULD DELETE]` | Dry run: file would be deleted |
| `[DELETING]` | File is being deleted |

A header shows the target directory, retention period, cutoff date, and whether it is a dry run.

Exits with code `1` on bad arguments (missing directory, non-numeric days, unknown option), a missing directory, or if the cutoff date can't be calculated.

## Scheduling

Use one entry per directory. Always pass an absolute path.

**cron:**

```cron
0 2 * * * /path/to/cleanup_old_files.sh /path/to/logs 30 >> /path/to/cleanup_logs.log 2>&1
0 3 * * * /path/to/cleanup_old_files.sh /path/to/backups 90 >> /path/to/cleanup_backups.log 2>&1
```

**systemd** (one templated service, instance name = directory with `/` escaped):

```ini
# ~/.config/systemd/user/cleanup-old-files@.service
[Unit]
Description=Clean up old dated files in %I

[Service]
Type=oneshot
ExecStart=/path/to/cleanup_old_files.sh %I 30
```

```bash
systemctl --user start "cleanup-old-files@$(systemd-escape --path /path/to/logs).service"
```

Pair it with a matching `.timer` unit to run it on a schedule.

Run with `--dry-run` first when adding a new directory.
