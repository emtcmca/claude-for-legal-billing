# Registry sync — how this plugin reaches the claude-for-legal registry

This plugin is **developed here** but **delivered somewhere else**. The two are separate
git repositories with different directory layouts, so `git push` alone cannot move changes
between them. This doc explains the topology and the one command that bridges it.

## The two repos

| Role | Repo | Where the plugin lives |
|------|------|------------------------|
| **Source of truth** (you develop here) | `emtcmca/claude-for-legal-billing` — remote `origin` | repo **root** (`skills/`, `hooks/`, …) |
| **Registry fork** (delivery target) | `emtcmca/claude-for-legal` — remote `registry-fork` | `external_plugins/billing-legal/` |
| **Upstream registry** (the real destination) | `anthropics/claude-for-legal` | `external_plugins/billing-legal/` |

Flow of a change:

```
  develop + commit here (origin/main)
        │
        │  scripts/sync-to-registry.ps1   ← bridges the layout gap
        ▼
  registry-fork  emtcmca/claude-for-legal   branch: add-billing-legal-plugin
        │
        │  (PR #61, already open)
        ▼
  upstream  anthropics/claude-for-legal   main   ← maintainer merges
```

## Why a script instead of a push

The plugin sits at the repo **root** here but under `external_plugins/billing-legal/` in the
registry. A branch can't be pushed across that path difference. The script instead takes a
**snapshot of this repo's committed HEAD** (`git archive`) and drops it into the vendored
`external_plugins/billing-legal/` path on the fork branch, then commits and pushes. Pushing
the fork branch **auto-updates PR #61** — no separate step.

Some paths are deliberately **excluded** from the vendored copy (they are dev-only, not part
of the shipped plugin):

- `.claude/` — never tracked here (machine-local settings); `git archive` omits it automatically.
- `scripts/` and `docs/` — internal sync tooling and this doc; not part of the plugin.
- `.gitignore` — dev-only (guards local billing data). Sibling registry plugins ship none.

`scripts/`, `docs/`, and `.gitignore` are removed from the extracted copy by the script
(`$DropPaths`) before it commits.

## How to sync (the whole flow)

1. **Do your work in this repo** and commit it. Bump the version in
   `.claude-plugin/plugin.json` if the change is user-facing.

   > The script ships **committed HEAD**, not your working tree. Uncommitted changes cause
   > it to stop with an error — commit or stash first.

2. **Dry run** to preview exactly what will change in the registry:

   ```powershell
   # from the repo root: C:\dev\claude-for-legal\billing-legal
   Get-ChildItem .\scripts\*.ps1 | Unblock-File   # first run only, clears the "downloaded" flag
   .\scripts\sync-to-registry.ps1
   ```

   **How to verify it worked:** you'll see a `=== Staged changes ===` block listing the added,
   modified, and deleted files, then `DRY RUN - not pushed`. The temp clone path is printed so
   you can open it and inspect the full diff if you want. Nothing has been pushed yet.

3. **Push** once the preview looks right:

   ```powershell
   .\scripts\sync-to-registry.ps1 -Push
   ```

   **How to verify it worked:** the script prints `Pushed. PR #61 now reflects vX.Y.Z`. Confirm
   on GitHub:

   ```powershell
   gh pr view 61 --repo anthropics/claude-for-legal --json commits `
     -q '.commits[] | "\(.oid[0:8]) \(.messageHeadline)"'
   ```

   The newest commit should be the sync you just pushed.

## After PR #61 merges

Once a maintainer merges PR #61, this `add-billing-legal-plugin` branch flow ends. Future
updates go through **new PRs against `anthropics/claude-for-legal`**. At that point, update the
`$Branch` variable in `scripts/sync-to-registry.ps1` to whatever new branch you open, and the
same dry-run → push flow applies.

## Quick reference

```powershell
.\scripts\sync-to-registry.ps1          # preview only (safe, no push)
.\scripts\sync-to-registry.ps1 -Push    # publish to the fork branch -> updates PR #61
git fetch registry-fork                 # inspect the fork branch locally
```
