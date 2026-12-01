# sync_github_forks.sh

Discovers every **forked** repository owned by a GitHub user or org, checks each one against its upstream (parent) repo, and syncs **only the forks that are behind**. It can also disable GitHub Actions on all or specific forks. Syncing happens server-side via `gh repo sync` (same as the "Sync fork" button on GitHub), so nothing is cloned locally.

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
| `-d, --disable-actions` | Disable GitHub Actions on the selected forks. Runs before the sync, so the sync push doesn't trigger workflows |
| `--no-sync` | Skip syncing. Use with `--disable-actions` for an Actions-only run |
| `-r, --repo <name>` | Only act on this fork. Repeatable. `repo` or `owner/repo` |
| `-x, --exclude <name>` | Skip this fork. Repeatable. `repo` or `owner/repo` |
| `-h, --help` | Show help |

**Examples:**

```bash
./sync_github_forks.sh --dry-run        # preview
./sync_github_forks.sh                  # fast-forward sync forks that are behind
./sync_github_forks.sh --owner my-org   # forks owned by an org

# Disable Actions on every fork except two, without syncing
./sync_github_forks.sh --disable-actions --no-sync -x my-active-fork -x other-fork

# Disable Actions on specific forks only, then sync them
./sync_github_forks.sh --disable-actions -r some-fork -r owner/another-fork
```

`--repo` and `--exclude` apply to the whole run, syncing included. To disable Actions on a subset but sync everything, run the script twice: once with `--disable-actions --no-sync` and your filters, then a plain sync.

## Output

| Label | Meaning |
|-------|---------|
| `[CURRENT]` | Fork already has everything from upstream (identical, or only ahead). Not synced |
| `[OK]` | Fork was behind and has been synced. Shows how many commits it was behind |
| `[DIVERGED]` | Fork has its own commits and is also behind. Not synced unless `--force` |
| `[FAIL]` | Sync failed. The cause is shown: missing `workflow` scope, or the raw `gh` error |
| `[SKIP]` | Archived fork, or upstream repo is not accessible |
| `[ACTIONS]` | Actions was disabled on the fork, or was already disabled |
| `[DRY]` | Dry run: fork would be synced, or would have Actions disabled |

Ends with a summary that groups failures by cause, with the fix for each group. Exit code is non-zero if any sync failed.

## Notes

- Only the fork's **default branch** is synced, using the upstream's default branch.
- Each fork is checked first with GitHub's compare API (upstream `HEAD` vs the fork's default branch), which costs one API call per fork. `gh repo sync` is only called for forks that are behind.
- Without `--force`, diverged forks are reported and left alone. Forks that are only ahead are never synced, even with `--force`, because there's nothing to pull.
- If the status check fails, the script tries the sync anyway.
- A common cause of divergence is a scheduled GitHub Actions workflow running **in the fork** and committing to it. Disabling Actions on the fork prevents this.
- Archived forks are read-only and are skipped.
- An unknown name in `--repo` or `--exclude` stops the script before it changes anything, so a typo can't make it act on a fork you meant to leave alone.
- Why disable Actions on forks: PR checks run in the upstream repo, so a fork's own workflows mostly just run on every sync push (or on a schedule). They use Actions minutes (billed for private repos) and send failure emails. Keep them on for forks where you want CI on your own branches.
- To turn Actions back on for a fork: `gh api -X PUT repos/<owner>/<repo>/actions/permissions -F enabled=true`, or Settings → Actions in the repo.
