param(
    [string]$TaskName = 'obsidian-prompt-sync-codex',
    [string]$LauncherPath = (Join-Path $env:USERPROFILE '.codex\run-codex-obsidian-sync.vbs'),
    [string]$LegacyLauncherPath = (Join-Path $env:USERPROFILE '.codex\run-codex-obsidian-sync.cmd'),
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$taskRemoved = $false
$launcherRemoved = $false
$legacyLauncherRemoved = $false
$launcherDirectory = Split-Path -Path $LauncherPath -Parent

$queryArgs = @(
    '/Query',
    '/TN', $TaskName
)

$taskExists = $true
try {
    schtasks @queryArgs | Out-Null
} catch {
    $taskExists = $false
}

if ($taskExists) {
    $deleteArgs = @(
        '/Delete',
        '/TN', $TaskName,
        '/F'
    )

    schtasks @deleteArgs | Out-Null
    $taskRemoved = $true
}

if (Test-Path -LiteralPath $LauncherPath) {
    Remove-Item -LiteralPath $LauncherPath -Force
    $launcherRemoved = $true
}

if (Test-Path -LiteralPath $LegacyLauncherPath) {
    Remove-Item -LiteralPath $LegacyLauncherPath -Force
    $legacyLauncherRemoved = $true
}

$result = [PSCustomObject]@{
    taskName = $TaskName
    taskRemoved = $taskRemoved
    launcherPath = $LauncherPath
    launcherRemoved = $launcherRemoved
    legacyLauncherPath = $LegacyLauncherPath
    legacyLauncherRemoved = $legacyLauncherRemoved
    launcherDirectory = $launcherDirectory
}

if ($PassThru) {
    $result
} else {
    if ($taskRemoved) {
        Write-Host ('Removed scheduled task `{0}`.' -f $TaskName)
    } else {
        Write-Host ('Scheduled task `{0}` was not present.' -f $TaskName)
    }

    if ($launcherRemoved) {
        Write-Host ('Removed launcher file: {0}' -f $LauncherPath)
    } else {
        Write-Host ('Launcher file was not present: {0}' -f $LauncherPath)
    }

    if ($legacyLauncherRemoved) {
        Write-Host ('Removed legacy launcher file: {0}' -f $LegacyLauncherPath)
    } elseif ($LegacyLauncherPath -ne $LauncherPath) {
        Write-Host ('Legacy launcher file was not present: {0}' -f $LegacyLauncherPath)
    }

    Write-Host 'Kept repo files, local .env, Obsidian notes, and CODEX_HOME data unchanged.'
}
