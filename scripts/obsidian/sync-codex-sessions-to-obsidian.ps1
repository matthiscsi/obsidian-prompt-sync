param(
    [string]$RepoRoot,
    [string]$VaultPath,
    [string]$NotesDir,
    [string]$CodexHome,
    [int]$MaxSessions = 200,
    [switch]$IncludeArchived,
    [switch]$BackgroundMode,
    [switch]$PreviewOnly,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($BackgroundMode) {
    $ProgressPreference = 'SilentlyContinue'

    try {
        [System.Diagnostics.Process]::GetCurrentProcess().PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal
    } catch {
        # Keep going even if priority cannot be adjusted in the current session.
    }
}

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

function ConvertTo-ObsidianSafePlainText {
    param([AllowNull()][string]$Value)

    if ($null -eq $Value) {
        return ''
    }

    $safe = $Value
    $safe = [regex]::Replace($safe, '\[([^\]]+)\]\(([^)]+)\)', '$1 ($2)')
    $safe = [regex]::Replace($safe, '(^|\s)#([A-Za-z0-9_/\-]+)', '$1`#$2')
    $safe = ConvertTo-ObsidianSafeInlineText -Value $safe
    $safe = $safe -replace '<', '&lt;'
    $safe = $safe -replace '>', '&gt;'

    return $safe
}

function ConvertTo-ObsidianSafeLines {
    param([AllowNull()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return @()
    }

    return @(($Value -split "`r?`n") | ForEach-Object { ConvertTo-ObsidianSafePlainText -Value $_ })
}

function Get-MarkdownFence {
    param([string]$Content)

    $matches = [regex]::Matches($Content, '`+')
    $maxLength = 2
    foreach ($match in $matches) {
        if ($match.Length -gt $maxLength) {
            $maxLength = $match.Length
        }
    }

    return ('`' * ($maxLength + 1))
}

function ConvertTo-QuotedCodeBlockLines {
    param(
        [AllowNull()][string]$Value,
        [string]$Language = 'text'
    )

    $content = if ($null -eq $Value) { '' } else { [string]$Value }
    $content = $content -replace "`r", ''
    if ([string]::IsNullOrWhiteSpace($content)) {
        $content = '(empty)'
    }

    $fence = Get-MarkdownFence -Content $content
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($fence + $Language)
    foreach ($line in ($content -split "`n")) {
        $lines.Add($line)
    }
    $lines.Add($fence)

    return $lines
}

function Get-CompactSummaryText {
    param([hashtable]$Session)

    $thread = if ($Session.Contains('noteTitle') -and -not [string]::IsNullOrWhiteSpace($Session.noteTitle)) {
        $Session.noteTitle.Trim()
    } elseif ([string]::IsNullOrWhiteSpace($Session.threadName)) {
        'Unnamed session'
    } else {
        $Session.threadName.Trim()
    }
    $project = if ([string]::IsNullOrWhiteSpace($Session.project)) { 'unknown project' } else { $Session.project.Trim() }
    $status = if ([string]::IsNullOrWhiteSpace($Session.status)) { 'active' } else { $Session.status.Trim() }

    return (ConvertTo-ObsidianSafePlainText -Value ("Codex session '{0}' for project '{1}' ({2})." -f $thread, $project, $status))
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
        [hashtable]$Session,
        [string]$NotesRoot,
        [string]$SessionId
    )

    $existingPaths = @(Get-ExistingSessionNotePaths -NotesRoot $NotesRoot -SessionId $SessionId | Select-Object -Unique)
    $preferredFileName = Get-CodexNoteFileName -Title $Session.noteTitle -CreatedAt ([datetimeoffset]::Parse($Session.createdAt)) -SessionId $SessionId -TargetDir $TargetDir -ExistingSessionPaths $existingPaths
    $preferredPath = Join-Path $TargetDir $preferredFileName

    return [PSCustomObject]@{
        notePath = $preferredPath
        duplicatePaths = @($existingPaths | Where-Object { $_ -ne $preferredPath })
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
    $noteTitle = Get-ReadableCodexTitle -ThreadName $threadName -FallbackText $summaryText

    $toolText = ((ConvertTo-BulletLines -Items @($toolNames | Select-Object -Unique) -Placeholder 'No tool calls captured.') -join [Environment]::NewLine)
    $pathText = ((ConvertTo-BulletLines -Items @($paths | Select-Object -Unique) -Placeholder 'No paths extracted.') -join [Environment]::NewLine)
    $commandText = ((ConvertTo-BulletLines -Items @($commands | Select-Object -Unique) -Placeholder 'No shell commands extracted.') -join [Environment]::NewLine)
    $transcriptText = ((ConvertTo-TranscriptLines -Messages $messageArray) -join [Environment]::NewLine)

    return [ordered]@{
        sessionId = $sessionId
        createdAt = $createdAt
        updatedAt = $updatedAt
        threadName = $threadName
        noteTitle = $noteTitle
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
    $summary = Get-CompactSummaryText -Session $Session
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
    $lines.Add('# ' + (ConvertTo-ObsidianSafePlainText -Value $Session.noteTitle))
    $lines.Add('')
    $lines.Add('> [!summary] Session Summary')
    $lines.Add('> ' + $summary)
    $lines.Add('')
    $lines.Add('## Session Details')
    $lines.Add('| Field | Value |')
    $lines.Add('| --- | --- |')
    $lines.Add('| Thread | ' + (ConvertTo-ObsidianSafePlainText -Value $Session.noteTitle) + ' |')
    $lines.Add('| Session ID | `' + $Session.sessionId + '` |')
    $lines.Add('| Status | `' + $Session.status + '` |')
    $lines.Add('| Created | `' + $Session.createdAt + '` |')
    $lines.Add('| Updated | `' + $Session.updatedAt + '` |')
    $lines.Add('| Model | `' + $Session.model + '` |')
    $lines.Add('| Working Directory | `' + (ConvertTo-ObsidianSafePlainText -Value $Session.cwd) + '` |')
    $lines.Add('| Session File | `' + (ConvertTo-ObsidianSafePlainText -Value $Session.sessionPath) + '` |')
    $lines.Add('')
    $lines.Add('## Tools')
    foreach ($line in ($Session.toolText -split "`r?`n")) {
        $cleanLine = ConvertTo-ObsidianSafePlainText -Value $line
        $cleanLine = $cleanLine -replace '^- ', ''
        $lines.Add('- `' + $cleanLine + '`')
    }
    $lines.Add('')
    $lines.Add('## Paths')
    foreach ($line in (ConvertTo-QuotedCodeBlockLines -Value $Session.pathText -Language 'text')) {
        $lines.Add($line)
    }
    $lines.Add('')
    $lines.Add('## Commands')
    foreach ($line in (ConvertTo-QuotedCodeBlockLines -Value $Session.commandText -Language 'powershell')) {
        $lines.Add($line)
    }
    $lines.Add('')
    $lines.Add('## Transcript')
    $lines.Add('<details>')
    $lines.Add('<summary>Open raw transcript</summary>')
    $lines.Add('')
    foreach ($line in (ConvertTo-QuotedCodeBlockLines -Value $Session.transcriptText -Language 'text')) {
        $lines.Add($line)
    }
    $lines.Add('')
    $lines.Add('</details>')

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
    $resolvedNote = Resolve-SessionNotePath -TargetDir $targetDir -Session $session -NotesRoot $notesRoot -SessionId $session.sessionId
    $notePath = $resolvedNote.notePath
    $content = New-SessionNoteContent -Session $session
    $updated = Write-TextIfChanged -Path $notePath -Content $content -PreviewOnly:$PreviewOnly
    $removedConflictCopies = @(Remove-ConflictCopies -Paths $resolvedNote.duplicatePaths -PreviewOnly:$PreviewOnly)
    $renamed = @($resolvedNote.duplicatePaths | Where-Object { $_ -ne $notePath }).Count -gt 0

    $results.Add([PSCustomObject]@{
        sessionId = $session.sessionId
        threadName = $session.noteTitle
        notePath = $notePath
        updated = $updated
        renamed = $renamed
        conflictCopiesRemoved = @($removedConflictCopies).Count
        previewOnly = [bool]$PreviewOnly
        status = $session.status
    })
}

if ($PassThru) {
    $results
} else {
    $updatedCount = @($results | Where-Object { $_.updated }).Count
    $renamedCount = @($results | Where-Object { $_.renamed }).Count
    $removedConflictCopyCount = (@($results | Measure-Object -Property conflictCopiesRemoved -Sum).Sum)
    if ($PreviewOnly) {
        Write-Host ('Previewed {0} Codex sessions. {1} notes would be created or updated, {2} notes would be renamed, and {3} conflict copies would be removed.' -f $results.Count, $updatedCount, $renamedCount, $removedConflictCopyCount)
    } else {
        Write-Host ('Processed {0} Codex sessions. Updated {1} Obsidian notes, renamed {2} notes, and removed {3} conflict copies.' -f $results.Count, $updatedCount, $renamedCount, $removedConflictCopyCount)
    }
}
