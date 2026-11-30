# sync_github_forks.sh

Discovers every **forked** repository owned by a GitHub user or org, checks each one against its upstream (parent) repo, and syncs **only the forks that are behind**. Syncing happens server-side via `gh repo sync` (same as the "Sync fork" button on GitHub), so nothing is cloned locally.

## Requirements

- Bash
- [GitHub CLI](https://cli.github.com/) (`gh`), authenticated (`gh auth login`)
- The token needs the `workflow` scope to sync upstream changes under `.github/workflows/`. Add it with `gh auth refresh -s workflow`. The script warns at startup if it's missing.

## Usage

```bash
./sync_github_forks.sh [options]
```

| Option | Meaning |
|--------|---------|
| `-o, --owner <name>` | User/org whose forks to sync (default: authenticated user) |
| `-n, --dry-run` | Show each fork's status and what would be synced, without changing anything |
| `-f, --force` | Also sync diverged forks with a hard reset (**discards fork-only commits**) |
| `-l, --limit <num>` | Max repos to list (default: 1000) |
| `-h, --help` | Show help |

**Examples:**

```bash
./sync_github_forks.sh --dry-run        # preview
./sync_github_forks.sh                  # fast-forward sync forks that are behind
./sync_github_forks.sh --owner my-org   # forks owned by an org
```

## Output

| Label | Meaning |
|-------|---------|
| `[CURRENT]` | Fork already has everything from upstream (identical, or only ahead). Not synced |
| `[OK]` | Fork was behind and has been synced. Shows how many commits it was behind |
| `[DIVERGED]` | Fork has its own commits and is also behind. Not synced unless `--force` |
| `[FAIL]` | Sync failed. The cause is shown: missing `workflow` scope, or the raw `gh` error |
| `[SKIP]` | Archived fork, or upstream repo is not accessible |
| `[DRY]` | Dry run: fork is behind and would be synced |

Ends with a summary that groups failures by cause, with the fix for each group. Exit code is non-zero if any sync failed.

## Notes

- Only the fork's **default branch** is synced, using the upstream's default branch.
- Each fork is checked first with GitHub's compare API (upstream `HEAD` vs the fork's default branch), which costs one API call per fork. `gh repo sync` is only called for forks that are behind.
- Without `--force`, diverged forks are reported and left alone. Forks that are only ahead are never synced, even with `--force`, because there's nothing to pull.
- If the status check fails, the script tries the sync anyway.
- A common cause of divergence is a scheduled GitHub Actions workflow running **in the fork** and committing to it. Disabling Actions on the fork prevents this.
- Archived forks are read-only and are skipped.
