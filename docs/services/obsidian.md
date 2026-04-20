# Obsidian

## Purpose

Keep personal notes and AI session notes in one plain Obsidian vault that syncs between Windows machines through the existing Nextcloud desktop client.

## Runtime / Startup

- Runtime: local desktop app
- Start mechanism: manual app launch on each Windows machine
- Login dependency: yes, because the vault lives in the local Nextcloud desktop sync root

## Config / Data Paths

- Recommended vault location: inside the local Nextcloud sync root, for example `C:\Users\<user>\Nextcloud\Notes\Obsidian`
- Recommended AI note subfolders: `Inbox/AI/Codex` and `Inbox/AI/ChatGPT`
- Repo pattern: local git clone per machine
- Local config pattern: local `.env` per machine

## Access / Exposure

- Access is through the local Obsidian desktop app on each machine.
- Sync happens through the local Nextcloud client, not through a dedicated Obsidian service.

## Setup Notes

1. Clone the automation repo locally on the Windows machine.
2. Let Nextcloud fully sync the vault folder to that machine.
3. Open the synced folder as an existing vault in Obsidian.
4. Point the repo-local `.env` at that vault path.
5. Run the config test and install the scheduled task.

## AI Session Capture

Primary scripts:

- `scripts/new-obsidian-ai-note.ps1`
- `scripts/new-codex-note.ps1`
- `scripts/new-chatgpt-note.ps1`
- `scripts/obsidian/sync-codex-sessions-to-obsidian.ps1`
- `scripts/obsidian/install-codex-obsidian-sync-task.ps1`
- `scripts/obsidian/test-codex-obsidian-sync-config.ps1`

Expected configuration:

- `OBSIDIAN_VAULT_PATH`
- `OBSIDIAN_CODEX_NOTES_DIR`
- `OBSIDIAN_CHATGPT_NOTES_DIR`
- `CODEX_HOME` optional with `%USERPROFILE%\.codex` fallback
- `OBSIDIAN_PROMPT_SYNC_REPO_ROOT` optional for launcher stability

## Sync Rules

- Use one sync engine for the vault: Nextcloud.
- Do not also use OneDrive, Syncthing, LiveSync, iCloud, or Obsidian Sync on the same vault folder.
- Avoid editing the same note on two machines before Nextcloud has caught up.
- Do not treat the repo checkout itself as a Nextcloud-synced working copy.

## Current Risks

- Sync quality depends on the local Nextcloud desktop client.
- ChatGPT capture is still semi-automatic in v1.
- The Codex importer depends on the local `.codex` session format staying compatible.
