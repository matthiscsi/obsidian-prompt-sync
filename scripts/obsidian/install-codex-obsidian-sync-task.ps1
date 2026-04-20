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
$wscriptPath = [System.IO.Path]::GetFullPath((Join-Path $env:WINDIR 'System32\wscript.exe'))
$launcherPath = Join-Path $env:USERPROFILE '.codex\run-codex-obsidian-sync.vbs'
$legacyLauncherPath = Join-Path $env:USERPROFILE '.codex\run-codex-obsidian-sync.cmd'
$taskName = 'obsidian-prompt-sync-codex'
$taskDescription = 'Hidden low-priority sync of local Codex sessions into the Nextcloud-backed Obsidian vault.'
$startBoundary = (Get-Date).AddMinutes(1).ToString("yyyy-MM-dd'T'HH:mm:ss")
$currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

if (-not (Test-Path -LiteralPath $syncScriptPath)) {
    throw ("Sync script not found: {0}" -f $syncScriptPath)
}

if (-not (Test-Path -LiteralPath $powershellPath)) {
    throw ("powershell.exe not found: {0}" -f $powershellPath)
}

if (-not (Test-Path -LiteralPath $wscriptPath)) {
    throw ("wscript.exe not found: {0}" -f $wscriptPath)
}

if (-not (Test-Path -LiteralPath $resolvedVaultPath)) {
    throw ("Configured Obsidian vault path does not exist yet: {0}" -f $resolvedVaultPath)
}

if (-not (Test-Path -LiteralPath $codexHome)) {
    throw ("Configured CODEX_HOME does not exist yet: {0}" -f $codexHome)
}

$escapedPowerShellPath = $powershellPath.Replace('"', '""')
$escapedSyncScriptPath = $syncScriptPath.Replace('"', '""')
$escapedRepoRoot = $RepoRoot.Replace('"', '""')
$launcherLines = @(
    'Dim shell',
    'Set shell = CreateObject("WScript.Shell")',
    ('shell.Run """" & "{0}" & """ -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File """" & "{1}" & """" -RepoRoot """" & "{2}" & """" -IncludeArchived -BackgroundMode", 0, False' -f $escapedPowerShellPath, $escapedSyncScriptPath, $escapedRepoRoot)
)
$launcherContent = [string]::Join("`r`n", $launcherLines) + "`r`n"

$taskXmlPath = Join-Path ([System.IO.Path]::GetTempPath()) ('obsidian-prompt-sync-{0}.xml' -f [guid]::NewGuid().ToString('N'))
$taskXml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>$taskDescription</Description>
  </RegistrationInfo>
  <Triggers>
    <TimeTrigger>
      <Repetition>
        <Interval>PT${IntervalMinutes}M</Interval>
        <StopAtDurationEnd>false</StopAtDurationEnd>
      </Repetition>
      <StartBoundary>$startBoundary</StartBoundary>
      <Enabled>true</Enabled>
    </TimeTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$currentUser</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>true</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <DisallowStartOnRemoteAppSession>false</DisallowStartOnRemoteAppSession>
    <UseUnifiedSchedulingEngine>true</UseUnifiedSchedulingEngine>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT30M</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>$wscriptPath</Command>
      <Arguments>"$launcherPath"</Arguments>
    </Exec>
  </Actions>
</Task>
"@

[System.IO.Directory]::CreateDirectory((Split-Path -Path $launcherPath -Parent)) | Out-Null
[System.IO.File]::WriteAllText($launcherPath, $launcherContent, (New-Object System.Text.UTF8Encoding($false)))
[System.IO.File]::WriteAllText($taskXmlPath, $taskXml, (New-Object System.Text.UnicodeEncoding($false, $true)))

if (Test-Path -LiteralPath $legacyLauncherPath) {
    Remove-Item -LiteralPath $legacyLauncherPath -Force
}

try {
    schtasks /Delete /TN $taskName /F | Out-Null
} catch {
    # Ignore delete failures if the task does not exist yet.
}

try {
    $createArgs = @(
        '/Create',
        '/TN', $taskName,
        '/XML', $taskXmlPath,
        '/F'
    )

    schtasks @createArgs | Out-Null
} finally {
    if (Test-Path -LiteralPath $taskXmlPath) {
        Remove-Item -LiteralPath $taskXmlPath -Force
    }
}

Write-Host ('Installed scheduled task `{0}` to sync Codex sessions to Obsidian every {1} minutes.' -f $taskName, $IntervalMinutes)
Write-Host 'Task mode: hidden, low-priority, and overlap-safe (IgnoreNew).'
Write-Host ('Repo root: {0}' -f $RepoRoot)
Write-Host ('Vault path: {0}' -f $resolvedVaultPath)
Write-Host ('CODEX_HOME: {0}' -f $codexHome)
