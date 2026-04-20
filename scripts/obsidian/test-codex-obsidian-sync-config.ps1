param(
    [string]$RepoRoot,
    [string]$VaultPath,
    [string]$NotesDir,
    [string]$CodexHome,
    [int]$MaxSessions = 5
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$commonPath = Join-Path $PSScriptRoot 'obsidian-sync-common.ps1'
. $commonPath

$RepoRoot = Resolve-ObsidianPromptSyncRepoRoot -ScriptRoot $PSScriptRoot -ExplicitRepoRoot $RepoRoot
$localEnv = Get-LocalEnvMap -RepoRoot $RepoRoot
$resolvedVaultPath = Get-ObsidianVaultPath -LocalEnv $localEnv -ExplicitVaultPath $VaultPath
$NotesDir = Get-ObsidianNotesDir -LocalEnv $localEnv -Source 'codex' -ExplicitNotesDir $NotesDir

if ([string]::IsNullOrWhiteSpace($CodexHome)) {
    $CodexHome = Get-CodexHomePath -LocalEnv $localEnv
}

$CodexHome = [System.IO.Path]::GetFullPath($CodexHome)
$targetNotesRoot = [System.IO.Path]::GetFullPath((Join-Path $resolvedVaultPath $NotesDir))
$syncScriptPath = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot 'sync-codex-sessions-to-obsidian.ps1'))

$checks = New-Object System.Collections.Generic.List[object]

$checks.Add([PSCustomObject]@{
    name = 'repo_root_exists'
    ok = (Test-Path -LiteralPath $RepoRoot)
    detail = $RepoRoot
})

$checks.Add([PSCustomObject]@{
    name = 'vault_path_exists'
    ok = (Test-Path -LiteralPath $resolvedVaultPath)
    detail = $resolvedVaultPath
})

$checks.Add([PSCustomObject]@{
    name = 'codex_home_exists'
    ok = (Test-Path -LiteralPath $CodexHome)
    detail = $CodexHome
})

$checks.Add([PSCustomObject]@{
    name = 'notes_root_parent_accessible'
    ok = (Test-IsWritableParentPath -Path $targetNotesRoot)
    detail = $targetNotesRoot
})

$previewResult = @(
    & $syncScriptPath `
        -RepoRoot $RepoRoot `
        -VaultPath $resolvedVaultPath `
        -NotesDir $NotesDir `
        -CodexHome $CodexHome `
        -MaxSessions $MaxSessions `
        -PreviewOnly `
        -PassThru
)

$checks.Add([PSCustomObject]@{
    name = 'sync_preview_ran'
    ok = $true
    detail = ('Previewed {0} session(s).' -f $previewResult.Count)
})

$result = [PSCustomObject]@{
    repoRoot = $RepoRoot
    vaultPath = $resolvedVaultPath
    notesDir = $NotesDir
    codexHome = $CodexHome
    targetNotesRoot = $targetNotesRoot
    syncScriptPath = $syncScriptPath
    checks = $checks.ToArray()
    preview = @($previewResult | Select-Object -First 3)
    success = (@($checks | Where-Object { -not $_.ok }).Count -eq 0)
}

if (-not $result.success) {
    $failed = @($checks | Where-Object { -not $_.ok } | ForEach-Object { $_.name }) -join ', '
    throw ('Configuration test failed: {0}' -f $failed)
}

$result
