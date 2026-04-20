# Obsidian Prompt Sync

This repository turns local Codex and ChatGPT capture into plain Markdown notes inside one Obsidian vault that is shared through Nextcloud across your Windows laptops and desktops.

The repo itself is meant to be cloned locally on each machine. Only the generated notes live in the Nextcloud-backed vault.

## What Lives Here

- Codex session to Obsidian sync scripts
- Windows scheduled task installer for automatic Codex sync
- A configuration test script for onboarding a new Windows machine
- Manual Codex and ChatGPT note scaffolding helpers
- Obsidian workflow documentation
- Experimental ChatGPT browser export

## Main Entry Points

- `scripts/obsidian/sync-codex-sessions-to-obsidian.ps1`
- `scripts/obsidian/cleanup-existing-codex-notes.ps1`
- `scripts/obsidian/install-codex-obsidian-sync-task.ps1`
- `scripts/obsidian/uninstall-codex-obsidian-sync-task.ps1`
- `scripts/obsidian/test-codex-obsidian-sync-config.ps1`
- `scripts/new-codex-note.ps1`
- `scripts/new-chatgpt-note.ps1`
- `docs/obsidian-capture.md`

## How The Setup Works

- Each Windows machine has its own local git clone of this repo.
- Each machine keeps its own local `.env`.
- Each machine reads its own local Codex sessions from `%USERPROFILE%\.codex` by default.
- All machines write generated Markdown notes into the same Obsidian vault folder inside the local Nextcloud desktop sync root.
- Nextcloud syncs the vault content between machines.

## What To Sync With Nextcloud

Sync via Nextcloud:

- your Obsidian vault
- the generated Markdown notes inside that vault

Do not rely on Nextcloud for:

- this repository checkout
- task scheduler state
- local `.env` files
- local `%USERPROFILE%\.codex` session files

## Required Configuration

Set these values in the process environment or in a repo-local `.env` on each machine:

```dotenv
OBSIDIAN_VAULT_PATH=C:\Users\<user>\Nextcloud\Notes\Obsidian
OBSIDIAN_CODEX_NOTES_DIR=Inbox/AI/Codex
OBSIDIAN_CHATGPT_NOTES_DIR=Inbox/AI/ChatGPT
CODEX_HOME=
OBSIDIAN_PROMPT_SYNC_REPO_ROOT=
```

Notes:

- `CODEX_HOME` is optional. If empty, the scripts fall back to `%USERPROFILE%\.codex`.
- `OBSIDIAN_PROMPT_SYNC_REPO_ROOT` is optional. The installer and launcher can use it to pin the local repo checkout path for the current machine.
- CLI arguments win over process environment variables, which win over `.env`, which win over built-in defaults.

## Onboarding A New Windows Machine

1. Clone this repo into any local folder on that machine.
2. Copy `.env.example` to `.env`.
3. Point `OBSIDIAN_VAULT_PATH` at the local Nextcloud-synced Obsidian vault path for that machine.
4. Run the configuration test:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\test-codex-obsidian-sync-config.ps1
```

5. Install the scheduled task:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\install-codex-obsidian-sync-task.ps1
```

6. Run one manual sync:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\sync-codex-sessions-to-obsidian.ps1 -IncludeArchived
```

## Automatic Codex Sync

The default automatic path is Windows Task Scheduler plus the local Codex session files on each machine.

- task name: `obsidian-prompt-sync-codex`
- default cadence: every 15 minutes
- launcher location: `%USERPROFILE%\.codex\run-codex-obsidian-sync.vbs`

The launcher is generated from the local repo checkout and should be recreated by rerunning the installer after moving the repo.
The installed task now runs hidden through `wscript.exe`, lowers the sync process priority, and ignores overlapping runs instead of stacking them.

Codex notes now use a shorter readable filename format:

- `<title-slug>_<day>-<time>.md`
- example: `maak-nextcloud-sync-universeel_20-1743.md`

The filename no longer includes `codex`, the full date prefix, or the session id in the common case. If two notes would collide, the scripts add a minimal suffix only when necessary.

Remove the automation cleanly on a machine with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\uninstall-codex-obsidian-sync-task.ps1
```

That removes:

- the Windows scheduled task `obsidian-prompt-sync-codex`
- the launcher file `%USERPROFILE%\.codex\run-codex-obsidian-sync.vbs`
- the legacy launcher file `%USERPROFILE%\.codex\run-codex-obsidian-sync.cmd` if it exists

It does not remove:

- your repo clone
- your local `.env`
- your Obsidian notes
- your `%USERPROFILE%\.codex` session data

To migrate already-imported Codex notes to the current naming and formatting:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\cleanup-existing-codex-notes.ps1
```

## Manual Note Creation

Create a manual Codex note:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\new-codex-note.ps1 `
  -Title "Codex to Obsidian workflow" `
  -Project "example-project"
```

Create a manual ChatGPT note:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\new-chatgpt-note.ps1 `
  -Title "Research summary" `
  -Project "example-project"
```

## Troubleshooting

- If `OBSIDIAN_VAULT_PATH` is missing, the scripts stop with a clear error.
- If the config test fails, fix `.env` first before installing the scheduler.
- If the vault looks stale in Obsidian, confirm that the local Nextcloud desktop client finished syncing.
- If you move the repo checkout, rerun `install-codex-obsidian-sync-task.ps1` so the launcher points at the new location.
