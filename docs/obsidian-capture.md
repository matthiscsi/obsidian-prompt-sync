# Obsidian AI Capture

## Purpose

Keep Codex and ChatGPT work recoverable in one Obsidian vault format that stays useful across all of your Windows laptops and desktops.

The storage model is intentionally simple:

- one Markdown note per session
- one shared Obsidian vault inside your Nextcloud desktop sync root
- one local repo clone and one local `.env` per machine

## Architecture

- This repository is cloned locally on each Windows machine.
- Each machine reads its own local Codex session files.
- Each machine writes notes into the same Nextcloud-backed Obsidian vault path for that machine.
- Nextcloud syncs the vault content between devices.

This avoids using Nextcloud as a code sync system for the repo itself and keeps machine-specific paths local.

## Configuration Priority

All scripts use the same config order:

1. CLI parameters
2. process environment variables
3. repo-local `.env`
4. built-in defaults

Shared settings:

- `OBSIDIAN_VAULT_PATH`
- `OBSIDIAN_CODEX_NOTES_DIR`
- `OBSIDIAN_CHATGPT_NOTES_DIR`
- `CODEX_HOME` optional, default `%USERPROFILE%\.codex`
- `OBSIDIAN_PROMPT_SYNC_REPO_ROOT` optional for launcher and installer stability

Recommended example:

```dotenv
OBSIDIAN_VAULT_PATH=C:\Users\<user>\Nextcloud\Notes\Obsidian
OBSIDIAN_CODEX_NOTES_DIR=Inbox/AI/Codex
OBSIDIAN_CHATGPT_NOTES_DIR=Inbox/AI/ChatGPT
CODEX_HOME=
OBSIDIAN_PROMPT_SYNC_REPO_ROOT=
```

## Standard Setup On A New Windows Machine

1. Clone this repo into a normal local folder.
2. Copy `.env.example` to `.env`.
3. Point `OBSIDIAN_VAULT_PATH` to the local Nextcloud-synced Obsidian vault folder.
4. Run the config test:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\test-codex-obsidian-sync-config.ps1
```

5. Install the scheduler:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\install-codex-obsidian-sync-task.ps1
```

6. Run an initial sync:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\sync-codex-sessions-to-obsidian.ps1 -IncludeArchived
```

## Codex Flow

Codex is the primary automation path.

Primary scripts:

- `scripts/obsidian/sync-codex-sessions-to-obsidian.ps1`
- `scripts/obsidian/cleanup-existing-codex-notes.ps1`
- `scripts/obsidian/install-codex-obsidian-sync-task.ps1`
- `scripts/obsidian/uninstall-codex-obsidian-sync-task.ps1`
- `scripts/obsidian/test-codex-obsidian-sync-config.ps1`

Convenience wrappers:

- `scripts/new-codex-note.ps1`
- `scripts/new-obsidian-ai-note.ps1`

The sync importer reads local Codex session JSONL data and generates one Markdown note per session.

Imported fields include:

- thread title
- session id
- created and updated timestamps
- working directory and source session path
- visible user and assistant messages
- tool names used
- extracted shell commands
- referenced paths

Default note layout:

- `Inbox/AI/Codex/YYYY/MM/`
- filename format: `<title-slug>_<day>-<time>.md`
- example: `maak-nextcloud-sync-universeel_20-1743.md`
- a minimal suffix is added only when a real collision would otherwise happen

Preview a sync without writing notes:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\sync-codex-sessions-to-obsidian.ps1 -PreviewOnly
```

Migrate older imported Codex notes to the current filename and formatting scheme:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\cleanup-existing-codex-notes.ps1
```

## Automatic Codex Sync

Windows Task Scheduler is the default automation runner.

- task name: `obsidian-prompt-sync-codex`
- default cadence: every 15 minutes
- launcher: `%USERPROFILE%\.codex\run-codex-obsidian-sync.vbs`

The installer validates:

- repo root exists
- `powershell.exe` path resolves
- vault path exists
- `CODEX_HOME` exists
- sync script exists

The installed task runs hidden, uses a below-normal process priority in background mode, and ignores overlapping runs so it stays less annoying on productivity and gaming machines.

If you move the local repo clone, rerun the installer so the launcher and task use the new path.

To remove the automation from a machine:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\obsidian\uninstall-codex-obsidian-sync-task.ps1
```

The uninstall script removes only:

- the scheduled task
- the generated launcher `.vbs`
- the older `.cmd` launcher if that machine still has it

It leaves the repo clone, `.env`, vault content, and local Codex session files in place.

## ChatGPT Flow

ChatGPT remains semi-automatic in v1.

Primary scripts:

- `scripts/new-chatgpt-note.ps1`
- `scripts/userscripts/chatgpt-obsidian-export.user.js`

Recommended browser workflow:

1. Finish the ChatGPT conversation.
2. Copy the useful answer, summary, or decisions.
3. Run `scripts/new-chatgpt-note.ps1`.
4. Paste or summarize the conversation in the generated note.

This stays robust because it relies on plain Markdown files instead of a hidden browser integration.

## What To Sync Through Nextcloud

Sync through Nextcloud:

- the Obsidian vault folder
- the generated AI notes

Do not use Nextcloud as the primary sync path for:

- the repo checkout
- scheduled task definitions
- local `.env` files
- local `%USERPROFILE%\.codex` data

## Failure Modes And Fallbacks

- If `OBSIDIAN_VAULT_PATH` is missing, scripts fail clearly instead of writing elsewhere.
- If `CODEX_HOME` is missing, scripts fall back to `%USERPROFILE%\.codex`.
- If `%USERPROFILE%\.codex` does not exist yet, the config test and installer call that out early.
- If Obsidian looks stale, verify that the local Nextcloud desktop client finished syncing.
- Do not place the same vault under multiple sync engines.
