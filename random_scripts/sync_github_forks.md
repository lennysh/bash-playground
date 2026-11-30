# sync_github_forks.sh

Discovers every **forked** repository owned by a GitHub user or org and syncs each fork's default branch with its upstream (parent) repo. Syncing happens server-side via `gh repo sync` (same as the "Sync fork" button on GitHub), so nothing is cloned locally.

## Requirements

- Bash
- [GitHub CLI](https://cli.github.com/) (`gh`), authenticated (`gh auth login`)

## Usage

```bash
./sync_github_forks.sh [options]
```

| Option | Meaning |
|--------|---------|
| `-o, --owner <name>` | User/org whose forks to sync (default: authenticated user) |
| `-n, --dry-run` | List what would be synced without changing anything |
| `-f, --force` | Hard reset diverged forks to match upstream (**discards fork-only commits**) |
| `-l, --limit <num>` | Max repos to list (default: 1000) |
| `-h, --help` | Show help |

**Examples:**

```bash
./sync_github_forks.sh --dry-run        # preview
./sync_github_forks.sh                  # fast-forward sync all forks
./sync_github_forks.sh --owner my-org   # forks owned by an org
```

## Output

| Label | Meaning |
|-------|---------|
| `[OK]` | Fork synced (or already up to date) |
| `[FAIL]` | Sync failed. Usually the fork has diverged from upstream; error is shown |
| `[SKIP]` | Archived fork, or upstream repo is not accessible |
| `[DRY]` | Dry run: would be synced |

Ends with a summary. Exit code is non-zero if any sync failed.

## Notes

- Only the fork's **default branch** is synced, using the upstream's default branch.
- Without `--force`, only fast-forward updates are applied, so a diverged fork is never overwritten.
- Archived forks are read-only and are skipped.
