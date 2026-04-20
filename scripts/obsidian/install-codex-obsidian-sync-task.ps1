param(
    [string]$RepoRoot,
    [int]$IntervalMinutes = 15
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$commonPath = Join-Path $PSScriptRoot 'obsidian-sync-common.ps1'
. $commonPath

if ($IntervalMinutes -lt 5) {
    throw 'IntervalMinutes must be at least 5 minutes.'
}

$RepoRoot = Resolve-ObsidianPromptSyncRepoRoot -ScriptRoot $PSScriptRoot -ExplicitRepoRoot $RepoRoot
$localEnv = Get-LocalEnvMap -RepoRoot $RepoRoot
$resolvedVaultPath = Get-ObsidianVaultPath -LocalEnv $localEnv -ExplicitVaultPath ''
$codexHome = Get-CodexHomePath -LocalEnv $localEnv
$syncScriptPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'sync-codex-sessions-to-obsidian.ps1'))
$powershellPath = [System.IO.Path]::GetFullPath((Join-Path $PSHOME 'powershell.exe'))
$launcherPath = Join-Path $env:USERPROFILE '.codex\run-codex-obsidian-sync.cmd'

if (-not (Test-Path -LiteralPath $syncScriptPath)) {
    throw ("Sync script not found: {0}" -f $syncScriptPath)
}

if (-not (Test-Path -LiteralPath $powershellPath)) {
    throw ("powershell.exe not found: {0}" -f $powershellPath)
}

if (-not (Test-Path -LiteralPath $resolvedVaultPath)) {
    throw ("Configured Obsidian vault path does not exist yet: {0}" -f $resolvedVaultPath)
}

if (-not (Test-Path -LiteralPath $codexHome)) {
    throw ("Configured CODEX_HOME does not exist yet: {0}" -f $codexHome)
}

$taskName = 'obsidian-prompt-sync-codex'
$startTime = (Get-Date).AddMinutes(1).ToString('HH:mm')

$launcherLines = @(
    '@echo off',
    ('set "OBSIDIAN_PROMPT_SYNC_REPO_ROOT={0}"' -f $RepoRoot),
    ('"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}" -RepoRoot "{2}" -IncludeArchived' -f $powershellPath, $syncScriptPath, $RepoRoot)
)
$launcherContent = [string]::Join("`r`n", $launcherLines) + "`r`n"

[System.IO.Directory]::CreateDirectory((Split-Path -Path $launcherPath -Parent)) | Out-Null
[System.IO.File]::WriteAllText($launcherPath, $launcherContent, (New-Object System.Text.UTF8Encoding($false)))

try {
    schtasks /Delete /TN $taskName /F | Out-Null
} catch {
    # Ignore delete failures if the task does not exist yet.
}

$createArgs = @(
    '/Create',
    '/TN', $taskName,
    '/SC', 'MINUTE',
    '/MO', [string]$IntervalMinutes,
    '/TR', $launcherPath,
    '/ST', $startTime,
    '/RL', 'LIMITED',
    '/F'
)

schtasks @createArgs | Out-Null

Write-Host ('Installed scheduled task `{0}` to sync Codex sessions to Obsidian every {1} minutes.' -f $taskName, $IntervalMinutes)
Write-Host ('Repo root: {0}' -f $RepoRoot)
Write-Host ('Vault path: {0}' -f $resolvedVaultPath)
Write-Host ('CODEX_HOME: {0}' -f $codexHome)
