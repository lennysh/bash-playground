# sync_github_forks.sh

Discovers every **forked** repository owned by a GitHub user or org and syncs each fork's default branch with its upstream (parent) repo. Syncing happens server-side via `gh repo sync` (same as the "Sync fork" button on GitHub), so nothing is cloned locally.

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
| `[FAIL]` | Sync failed. The cause is shown: missing `workflow` scope, diverged (with ahead/behind counts), or the raw `gh` error |
| `[SKIP]` | Archived fork, or upstream repo is not accessible |
| `[DRY]` | Dry run: would be synced |

Ends with a summary that groups failures by cause, with the fix for each group. Exit code is non-zero if any sync failed.

## Notes

- Only the fork's **default branch** is synced, using the upstream's default branch.
- Without `--force`, only fast-forward updates are applied, so a diverged fork is never overwritten.
- A diverged fork may show up in `gh` as a misleading `HTTP 404 ... refs/heads%2F<branch>`. The script checks the compare API and reports it as diverged instead.
- A common cause of divergence is a scheduled GitHub Actions workflow running **in the fork** and committing to it. Disabling Actions on the fork prevents this.
- Archived forks are read-only and are skipped.
