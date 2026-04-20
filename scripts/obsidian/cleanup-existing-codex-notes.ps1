param(
    [string]$RepoRoot,
    [string]$VaultPath,
    [string]$NotesDir,
    [switch]$PreviewOnly,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$commonPath = Join-Path $PSScriptRoot 'obsidian-sync-common.ps1'
. $commonPath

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

function ConvertTo-CodeBlockLines {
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

function Join-MarkdownLines {
    param([AllowEmptyString()][string[]]$Lines)

    return [string]::Join([Environment]::NewLine, $Lines) + [Environment]::NewLine
}

function ConvertTo-YamlSingleQuoted {
    param([AllowNull()][string]$Value)

    if ($null -eq $Value) {
        return "''"
    }

    return "'" + ($Value -replace "'", "''") + "'"
}

function Split-FrontMatter {
    param([string]$Content)

    if (-not $Content.StartsWith("---`n") -and -not $Content.StartsWith("---`r`n")) {
        return $null
    }

    $match = [regex]::Match($Content, '(?s)^---\r?\n(.*?)\r?\n---\r?\n(.*)$')
    if (-not $match.Success) {
        return $null
    }

    return [PSCustomObject]@{
        frontMatter = $match.Groups[1].Value
        body = $match.Groups[2].Value
    }
}

function Get-FrontMatterMap {
    param([string]$FrontMatter)

    $result = [ordered]@{}
    foreach ($line in ($FrontMatter -split "`r?`n")) {
        if ($line -match '^\s*([^:#]+):\s*(.*)$') {
            $key = $matches[1].Trim()
            $value = $matches[2].Trim()
            if ($value.StartsWith("'") -and $value.EndsWith("'") -and $value.Length -ge 2) {
                $value = $value.Substring(1, $value.Length - 2) -replace "''", "'"
            }
            $result[$key] = $value
        }
    }

    return $result
}

function Get-SectionContentMap {
    param([string]$Body)

    $result = [ordered]@{}
    $matches = [regex]::Matches($Body, '(?ms)^##\s+(.+?)\r?\n')
    for ($i = 0; $i -lt $matches.Count; $i++) {
        $sectionName = $matches[$i].Groups[1].Value.Trim()
        $startIndex = $matches[$i].Index + $matches[$i].Length
        $endIndex = if ($i + 1 -lt $matches.Count) { $matches[$i + 1].Index } else { $Body.Length }
        $sectionBody = $Body.Substring($startIndex, $endIndex - $startIndex).Trim("`r", "`n")
        $result[$sectionName] = $sectionBody
    }

    return $result
}

function Get-TitleFromBody {
    param([string]$Body)

    $match = [regex]::Match($Body, '(?m)^#\s+(.+?)\s*$')
    if ($match.Success) {
        return $match.Groups[1].Value.Trim()
    }

    return 'Codex Session'
}

function Remove-ListPrefixes {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return ''
    }

    return ((($Text -split "`r?`n") | ForEach-Object { $_ -replace '^\s*-\s?', '' }) -join [Environment]::NewLine).Trim()
}

function Get-CompactSummaryText {
    param(
        [hashtable]$FrontMatterMap,
        [string]$Title
    )

    $project = if ($FrontMatterMap.Contains('project')) { $FrontMatterMap['project'] } else { 'unknown project' }
    $status = if ($FrontMatterMap.Contains('session_status')) { $FrontMatterMap['session_status'] } else { 'active' }

    return (ConvertTo-ObsidianSafePlainText -Value ("Codex session '{0}' for project '{1}' ({2})." -f $Title, $project, $status))
}

function Move-NoteToCanonicalPath {
    param(
        [string]$CurrentPath,
        [string]$CanonicalPath,
        [switch]$PreviewOnly
    )

    if ($CurrentPath -eq $CanonicalPath) {
        return $false
    }

    if ($PreviewOnly) {
        return $true
    }

    $parent = Split-Path -Path $CanonicalPath -Parent
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Force -Path $parent | Out-Null
    }

    if (Test-Path -LiteralPath $CanonicalPath) {
        Remove-Item -LiteralPath $CurrentPath -Force
    } else {
        Move-Item -LiteralPath $CurrentPath -Destination $CanonicalPath -Force
    }

    return $true
}

function New-CleanedNoteContent {
    param(
        [string]$OriginalFrontMatter,
        [hashtable]$FrontMatterMap,
        [string]$Title,
        [hashtable]$Sections
    )

    $summary = Get-CompactSummaryText -FrontMatterMap $FrontMatterMap -Title $Title
    $toolText = Remove-ListPrefixes -Text ($(if ($Sections.Contains('Gebruikte tools')) { $Sections['Gebruikte tools'] } elseif ($Sections.Contains('Tools')) { $Sections['Tools'] } else { '' }))
    $pathText = Remove-ListPrefixes -Text ($(if ($Sections.Contains('Bestanden / paden')) { $Sections['Bestanden / paden'] } elseif ($Sections.Contains('Paths')) { $Sections['Paths'] } else { '' }))
    $commandText = Remove-ListPrefixes -Text ($(if ($Sections.Contains('Commands / acties')) { $Sections['Commands / acties'] } elseif ($Sections.Contains('Commands')) { $Sections['Commands'] } else { '' }))
    $transcriptText = $(if ($Sections.Contains('Transcript')) { $Sections['Transcript'] } else { '' })

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('---')
    foreach ($line in ($OriginalFrontMatter -split "`r?`n")) {
        $lines.Add($line)
    }
    $lines.Add('---')
    $lines.Add('')
    $lines.Add('# ' + (ConvertTo-ObsidianSafePlainText -Value $Title))
    $lines.Add('')
    $lines.Add('> [!summary] Session Summary')
    $lines.Add('> ' + $summary)
    $lines.Add('')
    $lines.Add('## Session Details')
    $lines.Add('| Field | Value |')
    $lines.Add('| --- | --- |')
    $lines.Add('| Thread | ' + (ConvertTo-ObsidianSafePlainText -Value $Title) + ' |')
    $lines.Add('| Session ID | `' + ($FrontMatterMap['session_id']) + '` |')
    $lines.Add('| Status | `' + ($FrontMatterMap['session_status']) + '` |')
    $lines.Add('| Created | `' + ($FrontMatterMap['created']) + '` |')
    $lines.Add('| Updated | `' + ($FrontMatterMap['updated']) + '` |')
    $lines.Add('| Model | `' + ($FrontMatterMap['model']) + '` |')
    $lines.Add('| Working Directory | `' + (ConvertTo-ObsidianSafePlainText -Value $FrontMatterMap['cwd']) + '` |')
    $lines.Add('| Session File | `' + (ConvertTo-ObsidianSafePlainText -Value $FrontMatterMap['session_path']) + '` |')
    $lines.Add('')
    $lines.Add('## Tools')
    foreach ($line in @($toolText -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        $lines.Add('- `' + (ConvertTo-ObsidianSafePlainText -Value $line.Trim()) + '`')
    }
    if (@($toolText -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -eq 0) {
        $lines.Add('- `No tool calls captured.`')
    }
    $lines.Add('')
    $lines.Add('## Paths')
    foreach ($line in (ConvertTo-CodeBlockLines -Value $pathText -Language 'text')) {
        $lines.Add($line)
    }
    $lines.Add('')
    $lines.Add('## Commands')
    foreach ($line in (ConvertTo-CodeBlockLines -Value $commandText -Language 'powershell')) {
        $lines.Add($line)
    }
    $lines.Add('')
    $lines.Add('## Transcript')
    $lines.Add('<details>')
    $lines.Add('<summary>Open raw transcript</summary>')
    $lines.Add('')
    foreach ($line in (ConvertTo-CodeBlockLines -Value $transcriptText -Language 'text')) {
        $lines.Add($line)
    }
    $lines.Add('')
    $lines.Add('</details>')

    return (Join-MarkdownLines -Lines $lines)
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

    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
    return $true
}

$RepoRoot = Resolve-ObsidianPromptSyncRepoRoot -ScriptRoot $PSScriptRoot -ExplicitRepoRoot $RepoRoot
$localEnv = Get-LocalEnvMap -RepoRoot $RepoRoot
$resolvedVaultPath = Get-ObsidianVaultPath -LocalEnv $localEnv -ExplicitVaultPath $VaultPath
$NotesDir = Get-ObsidianNotesDir -LocalEnv $localEnv -Source 'codex' -ExplicitNotesDir $NotesDir
$notesRoot = [System.IO.Path]::GetFullPath((Join-Path $resolvedVaultPath $NotesDir))

$noteFiles = @(Get-ChildItem -LiteralPath $notesRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue)
$results = New-Object System.Collections.Generic.List[object]

foreach ($noteFile in $noteFiles) {
    $content = Get-Content -LiteralPath $noteFile.FullName -Raw -ErrorAction SilentlyContinue
    if ([string]::IsNullOrWhiteSpace($content)) {
        continue
    }

    $parts = Split-FrontMatter -Content $content
    if ($null -eq $parts) {
        continue
    }

    $frontMatterMap = Get-FrontMatterMap -FrontMatter $parts.frontMatter
    if (-not $frontMatterMap.Contains('source') -or $frontMatterMap['source'] -ne 'codex') {
        continue
    }

    $sections = Get-SectionContentMap -Body $parts.body
    $rawTitle = Get-TitleFromBody -Body $parts.body
    $summaryCandidate = if ($sections.Contains('Samenvatting')) { $sections['Samenvatting'] } elseif ($sections.Contains('Session Summary')) { $sections['Session Summary'] } else { '' }
    $title = Get-ReadableCodexTitle -ThreadName $rawTitle -FallbackText $summaryCandidate
    $createdAt = if ($frontMatterMap.Contains('created')) { [datetimeoffset]::Parse($frontMatterMap['created']) } else { [datetimeoffset](Get-Item -LiteralPath $noteFile.FullName).LastWriteTime }
    $canonicalFileName = Get-CodexNoteFileName -Title $title -CreatedAt $createdAt -SessionId $frontMatterMap['session_id'] -TargetDir $noteFile.DirectoryName -ExistingSessionPaths @($noteFile.FullName)
    $canonicalPath = Join-Path $noteFile.DirectoryName $canonicalFileName
    $newContent = New-CleanedNoteContent -OriginalFrontMatter $parts.frontMatter -FrontMatterMap $frontMatterMap -Title $title -Sections $sections
    $updated = Write-TextIfChanged -Path $noteFile.FullName -Content $newContent -PreviewOnly:$PreviewOnly
    $renamed = Move-NoteToCanonicalPath -CurrentPath $noteFile.FullName -CanonicalPath $canonicalPath -PreviewOnly:$PreviewOnly

    $results.Add([PSCustomObject]@{
        notePath = $canonicalPath
        updated = $updated
        renamed = $renamed
    })
}

if ($PassThru) {
    $results
} else {
    $updatedCount = @($results | Where-Object { $_.updated }).Count
    $renamedCount = @($results | Where-Object { $_.renamed }).Count
    if ($PreviewOnly) {
        Write-Host ('Previewed {0} existing Codex notes. {1} notes would be rewritten and {2} notes would be renamed.' -f $results.Count, $updatedCount, $renamedCount)
    } else {
        Write-Host ('Processed {0} existing Codex notes. Rewrote {1} notes and renamed {2} notes.' -f $results.Count, $updatedCount, $renamedCount)
    }
}
