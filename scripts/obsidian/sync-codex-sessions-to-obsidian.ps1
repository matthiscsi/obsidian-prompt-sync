param(
    [string]$RepoRoot,
    [string]$VaultPath,
    [string]$NotesDir,
    [string]$CodexHome,
    [int]$MaxSessions = 200,
    [switch]$IncludeArchived,
    [switch]$PreviewOnly,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$commonPath = Join-Path $PSScriptRoot 'obsidian-sync-common.ps1'
. $commonPath

function Decode-BasicJsonText {
    param([AllowNull()][string]$Value)

    if ($null -eq $Value) {
        return ''
    }

    $decoded = $Value
    $decoded = $decoded -creplace '\\\\', '__BS__'
    $decoded = $decoded -creplace '\\r', ''
    $decoded = $decoded -creplace '\\n', "`n"
    $decoded = $decoded -creplace '\\t', "`t"
    $decoded = $decoded -creplace '\\"', '"'
    $decoded = $decoded -creplace '\\u003c', '<'
    $decoded = $decoded -creplace '\\u003e', '>'
    $decoded = $decoded -creplace '\\u0026', '&'
    $decoded = $decoded -replace '__BS__', '\'

    return $decoded
}

function Get-MatchValue {
    param(
        [string]$Text,
        [string]$Pattern
    )

    $match = [regex]::Match($Text, $Pattern)
    if ($match.Success) {
        return $match.Groups[1].Value
    }

    return $null
}

function ConvertTo-TranscriptLines {
    param([object[]]$Messages)

    if ($Messages.Count -eq 0) {
        return @('No visible transcript messages were extracted.')
    }

    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($message in $Messages) {
        $roleLabel = if ($message.role -eq 'user') { 'User' } else { 'Assistant' }
        $lines.Add("### [$($message.timestamp)] $roleLabel")
        $lines.Add('')
        foreach ($textLine in (($message.text.TrimEnd()) -split "`r?`n")) {
            $lines.Add($textLine)
        }
        $lines.Add('')
    }

    return $lines
}

function ConvertTo-ObsidianSafeInlineText {
    param([AllowNull()][string]$Value)

    if ($null -eq $Value) {
        return ''
    }

    $safe = $Value
    $safe = $safe -replace '\[\[', '&#91;&#91;'
    $safe = $safe -replace '\]\]', '&#93;&#93;'
    $safe = $safe -replace '\[', '&#91;'
    $safe = $safe -replace '\]', '&#93;'

    return $safe
}

function ConvertTo-ObsidianSafeLines {
    param([AllowNull()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return @()
    }

    return @(($Value -split "`r?`n") | ForEach-Object { ConvertTo-ObsidianSafeInlineText -Value $_ })
}

function Write-TextIfChanged {
    param(
        [string]$Path,
        [string]$Content,
        [switch]$PreviewOnly
    )

    if (Test-Path -LiteralPath $Path) {
        $existing = Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
        if ($existing -eq $Content) {
            return $false
        }
    }

    if ($PreviewOnly) {
        return $true
    }

    $parent = Split-Path -Path $Path -Parent
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $utf8NoBom)
    return $true
}

function Get-ExistingSessionNotePaths {
    param(
        [string]$NotesRoot,
        [string]$SessionId
    )

    if (-not (Test-Path -LiteralPath $NotesRoot)) {
        return @()
    }

    $needle = "session_id: '" + ($SessionId -replace "'", "''") + "'"
    return @(
        Get-ChildItem -LiteralPath $NotesRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue |
            Where-Object {
                try {
                    Select-String -LiteralPath $_.FullName -Pattern $needle -SimpleMatch -Quiet -ErrorAction Stop
                } catch {
                    $false
                }
            } |
            Select-Object -ExpandProperty FullName
    )
}

function Resolve-SessionNotePath {
    param(
        [string]$TargetDir,
        [string]$PreferredFileName,
        [string]$NotesRoot,
        [string]$SessionId
    )

    $preferredPath = Join-Path $TargetDir $PreferredFileName
    $existingPaths = @(Get-ExistingSessionNotePaths -NotesRoot $NotesRoot -SessionId $SessionId | Select-Object -Unique)

    if ($existingPaths.Count -eq 0) {
        return [PSCustomObject]@{
            notePath = $preferredPath
            duplicatePaths = @()
        }
    }

    $selectedPath = $preferredPath
    if ($existingPaths -contains $preferredPath) {
        $selectedPath = $preferredPath
    } else {
        $selectedPath = $existingPaths[0]
    }

    return [PSCustomObject]@{
        notePath = $selectedPath
        duplicatePaths = @($existingPaths | Where-Object { $_ -ne $selectedPath })
    }
}

function Remove-ConflictCopies {
    param(
        [string[]]$Paths,
        [switch]$PreviewOnly
    )

    $removed = New-Object System.Collections.Generic.List[string]
    foreach ($path in @($Paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $path)) {
            continue
        }

        if (-not $PreviewOnly) {
            Remove-Item -LiteralPath $path -Force
        }

        $removed.Add($path)
    }

    return $removed.ToArray()
}

function Get-SessionIndexMap {
    param([string]$CodexHome)

    $result = @{}
    $indexPath = Join-Path $CodexHome 'session_index.jsonl'
    if (-not (Test-Path -LiteralPath $indexPath)) {
        return $result
    }

    foreach ($line in Get-Content -LiteralPath $indexPath -ErrorAction SilentlyContinue) {
        $id = Get-MatchValue -Text $line -Pattern '"id":"([^"]+)"'
        if ([string]::IsNullOrWhiteSpace($id)) {
            continue
        }

        $threadName = Decode-BasicJsonText -Value (Get-MatchValue -Text $line -Pattern '"thread_name":"((?:\\.|[^"])*)"')
        $updatedAt = Get-MatchValue -Text $line -Pattern '"updated_at":"([^"]+)"'
        $result[$id] = [PSCustomObject]@{
            id = $id
            threadName = $threadName
            updatedAt = $updatedAt
        }
    }

    return $result
}

function Get-SessionFiles {
    param(
        [string]$CodexHome,
        [switch]$IncludeArchived
    )

    $allFiles = @()
    $sessionsRoot = Join-Path $CodexHome 'sessions'
    if (Test-Path -LiteralPath $sessionsRoot) {
        $allFiles += Get-ChildItem -LiteralPath $sessionsRoot -Recurse -File -Filter '*.jsonl' -ErrorAction SilentlyContinue
    }

    if ($IncludeArchived) {
        $archivedRoot = Join-Path $CodexHome 'archived_sessions'
        if (Test-Path -LiteralPath $archivedRoot) {
            $allFiles += Get-ChildItem -LiteralPath $archivedRoot -Recurse -File -Filter '*.jsonl' -ErrorAction SilentlyContinue
        }
    }

    return @($allFiles | Sort-Object LastWriteTime -Descending)
}

function Get-SessionRecord {
    param(
        [string]$SessionPath,
        [hashtable]$SessionIndexMap
    )

    $lines = Get-Content -LiteralPath $SessionPath -ErrorAction SilentlyContinue
    if ($lines.Count -eq 0) {
        return $null
    }

    $sessionId = ''
    $createdAt = ''
    $cwd = ''
    $model = ''
    $messages = New-Object System.Collections.Generic.List[object]
    $toolNames = New-Object System.Collections.Generic.List[string]
    $commands = New-Object System.Collections.Generic.List[string]
    $paths = New-Object System.Collections.Generic.List[string]

    foreach ($line in $lines) {
        if ($line -match '"type":"session_meta"' -and [string]::IsNullOrWhiteSpace($sessionId)) {
            $sessionId = Get-MatchValue -Text $line -Pattern '"id":"([^"]+)"'
            $createdAt = Get-MatchValue -Text $line -Pattern '"payload":\{.*?"timestamp":"([^"]+)"'
            $cwd = Decode-BasicJsonText -Value (Get-MatchValue -Text $line -Pattern '"cwd":"((?:\\.|[^"])*)"')
            if (-not [string]::IsNullOrWhiteSpace($cwd)) {
                $paths.Add($cwd)
            }
            continue
        }

        if ($line -match '"type":"turn_context"' -and [string]::IsNullOrWhiteSpace($model)) {
            $model = Get-MatchValue -Text $line -Pattern '"model":"([^"]+)"'
            continue
        }

        if ($line -match '"type":"event_msg".*"payload":\{"type":"(user_message|agent_message)"') {
            $roleType = Get-MatchValue -Text $line -Pattern '"payload":\{"type":"(user_message|agent_message)"'
            $timestamp = Get-MatchValue -Text $line -Pattern '"timestamp":"([^"]+)"'
            $messageText = Decode-BasicJsonText -Value (Get-MatchValue -Text $line -Pattern '"message":"((?:\\.|[^"])*)"')
            if (-not [string]::IsNullOrWhiteSpace($messageText)) {
                $messages.Add([PSCustomObject]@{
                    role = if ($roleType -eq 'user_message') { 'user' } else { 'assistant' }
                    timestamp = $timestamp
                    text = $messageText.Trim()
                })
            }
            continue
        }

        if ($line -match '"type":"response_item".*"payload":\{"type":"function_call"') {
            $toolName = Get-MatchValue -Text $line -Pattern '"name":"([^"]+)"'
            if (-not [string]::IsNullOrWhiteSpace($toolName)) {
                $toolNames.Add($toolName)
            }

            $argumentsText = Decode-BasicJsonText -Value (Get-MatchValue -Text $line -Pattern '"arguments":"((?:\\.|[^"])*)"')
            $commandText = Decode-BasicJsonText -Value (Get-MatchValue -Text $argumentsText -Pattern '"command":"((?:\\.|[^"])*)"')
            $workdirText = Decode-BasicJsonText -Value (Get-MatchValue -Text $argumentsText -Pattern '"workdir":"((?:\\.|[^"])*)"')

            if (-not [string]::IsNullOrWhiteSpace($commandText)) {
                $commands.Add($commandText)
            }

            if (-not [string]::IsNullOrWhiteSpace($workdirText)) {
                $paths.Add($workdirText)
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($sessionId)) {
        return $null
    }

    $threadInfo = if ($SessionIndexMap.ContainsKey($sessionId)) { $SessionIndexMap[$sessionId] } else { $null }
    $threadName = if ($null -ne $threadInfo -and -not [string]::IsNullOrWhiteSpace($threadInfo.threadName)) { $threadInfo.threadName } else { [System.IO.Path]::GetFileNameWithoutExtension($SessionPath) }
    $updatedAt = if ($null -ne $threadInfo -and -not [string]::IsNullOrWhiteSpace($threadInfo.updatedAt)) { $threadInfo.updatedAt } else { (Get-Item -LiteralPath $SessionPath).LastWriteTime.ToString('o') }

    $project = if (-not [string]::IsNullOrWhiteSpace($cwd)) { Split-Path -Path $cwd -Leaf } else { 'codex' }
    $repo = if (-not [string]::IsNullOrWhiteSpace($cwd)) { Split-Path -Path $cwd -Leaf } else { 'codex' }
    $status = 'active'
    if ([string]$SessionPath -like '*archived_sessions*') {
        $status = 'archived'
    }

    $messageArray = @()
    foreach ($entry in $messages) {
        $messageArray += $entry
    }

    $summaryText = if ($messageArray.Count -gt 0) {
        ($messageArray[0].text -replace '\s+', ' ').Trim()
    } else {
        'No visible transcript messages were extracted.'
    }

    $toolText = ((ConvertTo-BulletLines -Items @($toolNames | Select-Object -Unique) -Placeholder 'No tool calls captured.') -join [Environment]::NewLine)
    $pathText = ((ConvertTo-BulletLines -Items @($paths | Select-Object -Unique) -Placeholder 'No paths extracted.') -join [Environment]::NewLine)
    $commandText = ((ConvertTo-BulletLines -Items @($commands | Select-Object -Unique) -Placeholder 'No shell commands extracted.') -join [Environment]::NewLine)
    $transcriptText = ((ConvertTo-TranscriptLines -Messages $messageArray) -join [Environment]::NewLine)

    return [ordered]@{
        sessionId = $sessionId
        createdAt = $createdAt
        updatedAt = $updatedAt
        threadName = $threadName
        cwd = $cwd
        model = $model
        project = $project
        repo = $repo
        status = $status
        sessionPath = $SessionPath
        summaryText = $summaryText
        toolText = $toolText
        pathText = $pathText
        commandText = $commandText
        transcriptText = $transcriptText
    }
}

function New-SessionNoteContent {
    param([hashtable]$Session)

    $tagLines = @(
        "  - 'ai'",
        "  - 'codex'",
        ("  - '{0}'" -f (ConvertTo-Slug -Value $Session.project))
    )

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('---')
    $lines.Add('source: ' + (ConvertTo-YamlSingleQuoted -Value 'codex'))
    $lines.Add('created: ' + (ConvertTo-YamlSingleQuoted -Value $Session.createdAt))
    $lines.Add('updated: ' + (ConvertTo-YamlSingleQuoted -Value $Session.updatedAt))
    $lines.Add('project: ' + (ConvertTo-YamlSingleQuoted -Value $Session.project))
    $lines.Add('repo: ' + (ConvertTo-YamlSingleQuoted -Value $Session.repo))
    $lines.Add('session_id: ' + (ConvertTo-YamlSingleQuoted -Value $Session.sessionId))
    $lines.Add('thread_name: ' + (ConvertTo-YamlSingleQuoted -Value $Session.threadName))
    $lines.Add('session_status: ' + (ConvertTo-YamlSingleQuoted -Value $Session.status))
    $lines.Add('cwd: ' + (ConvertTo-YamlSingleQuoted -Value $Session.cwd))
    $lines.Add('session_path: ' + (ConvertTo-YamlSingleQuoted -Value $Session.sessionPath))
    $lines.Add('tags:')
    foreach ($tagLine in $tagLines) {
        $lines.Add($tagLine)
    }
    $lines.Add('---')
    $lines.Add('')
    $lines.Add('# ' + (ConvertTo-ObsidianSafeInlineText -Value $Session.threadName))
    $lines.Add('')
    $lines.Add('## Samenvatting')
    foreach ($line in (ConvertTo-ObsidianSafeLines -Value $Session.summaryText)) {
        $lines.Add($line)
    }
    $lines.Add('')
    $lines.Add('## Sessiedetails')
    $lines.Add('- Thread: ' + (ConvertTo-ObsidianSafeInlineText -Value $Session.threadName))
    $lines.Add('- Session ID: `' + $Session.sessionId + '`')
    $lines.Add('- Status: `' + $Session.status + '`')
    $lines.Add('- Created: `' + $Session.createdAt + '`')
    $lines.Add('- Updated: `' + $Session.updatedAt + '`')
    $lines.Add('- Model: `' + $Session.model + '`')
    $lines.Add('- Working directory: `' + $Session.cwd + '`')
    $lines.Add('- Source file: `' + $Session.sessionPath + '`')
    $lines.Add('')
    $lines.Add('## Gebruikte tools')
    foreach ($line in ($Session.toolText -split "`r?`n")) {
        $lines.Add((ConvertTo-ObsidianSafeInlineText -Value $line))
    }
    $lines.Add('')
    $lines.Add('## Bestanden / paden')
    foreach ($line in ($Session.pathText -split "`r?`n")) {
        $lines.Add((ConvertTo-ObsidianSafeInlineText -Value $line))
    }
    $lines.Add('')
    $lines.Add('## Commands / acties')
    foreach ($line in ($Session.commandText -split "`r?`n")) {
        $lines.Add((ConvertTo-ObsidianSafeInlineText -Value $line))
    }
    $lines.Add('')
    $lines.Add('## Transcript')
    foreach ($line in ($Session.transcriptText -split "`r?`n")) {
        $lines.Add((ConvertTo-ObsidianSafeInlineText -Value $line))
    }

    return (Join-MarkdownLines -Lines $lines)
}

$RepoRoot = Resolve-ObsidianPromptSyncRepoRoot -ScriptRoot $PSScriptRoot -ExplicitRepoRoot $RepoRoot
$localEnv = Get-LocalEnvMap -RepoRoot $RepoRoot
$resolvedVaultPath = Get-ObsidianVaultPath -LocalEnv $localEnv -ExplicitVaultPath $VaultPath
$NotesDir = Get-ObsidianNotesDir -LocalEnv $localEnv -Source 'codex' -ExplicitNotesDir $NotesDir
$notesRoot = [System.IO.Path]::GetFullPath((Join-Path $resolvedVaultPath $NotesDir))
if ([string]::IsNullOrWhiteSpace($CodexHome)) {
    $CodexHome = Get-CodexHomePath -LocalEnv $localEnv
}

$CodexHome = [System.IO.Path]::GetFullPath($CodexHome)
$sessionIndexMap = Get-SessionIndexMap -CodexHome $CodexHome
$sessionFiles = @(Get-SessionFiles -CodexHome $CodexHome -IncludeArchived:$IncludeArchived | Select-Object -First $MaxSessions)
$results = New-Object System.Collections.Generic.List[object]

foreach ($sessionFile in $sessionFiles) {
    $session = Get-SessionRecord -SessionPath $sessionFile.FullName -SessionIndexMap $sessionIndexMap
    if ($null -eq $session) {
        continue
    }

    $createdAt = [datetimeoffset]::Parse($session.createdAt)
    $targetDir = Join-Path $resolvedVaultPath (Join-Path $NotesDir ('{0}/{1}' -f $createdAt.ToString('yyyy'), $createdAt.ToString('MM')))
    $fileName = '{0}_codex_{1}_{2}.md' -f $createdAt.ToString('yyyy-MM-dd_HHmm'), (ConvertTo-Slug -Value $session.threadName), $session.sessionId.Substring(0, 8)
    $resolvedNote = Resolve-SessionNotePath -TargetDir $targetDir -PreferredFileName $fileName -NotesRoot $notesRoot -SessionId $session.sessionId
    $notePath = $resolvedNote.notePath
    $content = New-SessionNoteContent -Session $session
    $updated = Write-TextIfChanged -Path $notePath -Content $content -PreviewOnly:$PreviewOnly
    $removedConflictCopies = @(Remove-ConflictCopies -Paths $resolvedNote.duplicatePaths -PreviewOnly:$PreviewOnly)

    $results.Add([PSCustomObject]@{
        sessionId = $session.sessionId
        threadName = $session.threadName
        notePath = $notePath
        updated = $updated
        conflictCopiesRemoved = @($removedConflictCopies).Count
        previewOnly = [bool]$PreviewOnly
        status = $session.status
    })
}

if ($PassThru) {
    $results
} else {
    $updatedCount = @($results | Where-Object { $_.updated }).Count
    $removedConflictCopyCount = (@($results | Measure-Object -Property conflictCopiesRemoved -Sum).Sum)
    if ($PreviewOnly) {
        Write-Host ('Previewed {0} Codex sessions. {1} notes would be created or updated. {2} conflict copies would be removed.' -f $results.Count, $updatedCount, $removedConflictCopyCount)
    } else {
        Write-Host ('Processed {0} Codex sessions. Updated {1} Obsidian notes and removed {2} conflict copies.' -f $results.Count, $updatedCount, $removedConflictCopyCount)
    }
}
