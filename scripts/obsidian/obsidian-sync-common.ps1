Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Resolve-ObsidianPromptSyncRepoRoot {
    param(
        [string]$ScriptRoot,
        [string]$ExplicitRepoRoot
    )

    $candidate = $ExplicitRepoRoot
    if ([string]::IsNullOrWhiteSpace($candidate)) {
        $candidate = [Environment]::GetEnvironmentVariable('OBSIDIAN_PROMPT_SYNC_REPO_ROOT')
    }

    if ([string]::IsNullOrWhiteSpace($candidate)) {
        if ([string]::IsNullOrWhiteSpace($ScriptRoot)) {
            throw 'Cannot resolve repo root because neither -RepoRoot, OBSIDIAN_PROMPT_SYNC_REPO_ROOT, nor a script root was available.'
        }

        $candidate = Join-Path $ScriptRoot '..\..'
    }

    $resolved = [System.IO.Path]::GetFullPath($candidate)
    if (-not (Test-Path -LiteralPath $resolved)) {
        throw ("Resolved repo root does not exist: {0}" -f $resolved)
    }

    return $resolved
}

function Get-LocalEnvMap {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RepoRoot
    )

    $result = @{}
    $envPath = Join-Path $RepoRoot '.env'
    if (-not (Test-Path -LiteralPath $envPath)) {
        return $result
    }

    foreach ($line in Get-Content -LiteralPath $envPath -ErrorAction SilentlyContinue) {
        if ($line -match '^\s*#') {
            continue
        }

        if ($line -match '^\s*([^#=\s]+)\s*=(.*)$') {
            $result[$matches[1]] = $matches[2].Trim()
        }
    }

    return $result
}

function Get-ConfigValue {
    param(
        [Parameter(Mandatory = $true)]
        [hashtable]$LocalEnv,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [string]$Fallback = ''
    )

    $processValue = [Environment]::GetEnvironmentVariable($Name)
    if (-not [string]::IsNullOrWhiteSpace($processValue)) {
        return $processValue.Trim()
    }

    if ($LocalEnv.ContainsKey($Name) -and -not [string]::IsNullOrWhiteSpace([string]$LocalEnv[$Name])) {
        return ([string]$LocalEnv[$Name]).Trim()
    }

    return $Fallback
}

function Get-CodexHomePath {
    param([hashtable]$LocalEnv)

    return Get-ConfigValue -LocalEnv $LocalEnv -Name 'CODEX_HOME' -Fallback (Join-Path $env:USERPROFILE '.codex')
}

function Get-ObsidianVaultPath {
    param(
        [hashtable]$LocalEnv,
        [string]$ExplicitVaultPath
    )

    if (-not [string]::IsNullOrWhiteSpace($ExplicitVaultPath)) {
        return [System.IO.Path]::GetFullPath($ExplicitVaultPath)
    }

    $configured = Get-ConfigValue -LocalEnv $LocalEnv -Name 'OBSIDIAN_VAULT_PATH'
    if ([string]::IsNullOrWhiteSpace($configured)) {
        throw 'No Obsidian vault path configured. Set OBSIDIAN_VAULT_PATH in the environment or in .env, or pass -VaultPath.'
    }

    return [System.IO.Path]::GetFullPath($configured)
}

function Get-ObsidianNotesDir {
    param(
        [hashtable]$LocalEnv,
        [ValidateSet('codex', 'chatgpt')]
        [string]$Source,
        [string]$ExplicitNotesDir
    )

    if (-not [string]::IsNullOrWhiteSpace($ExplicitNotesDir)) {
        return $ExplicitNotesDir.Trim()
    }

    $sourceDirSettingName = if ($Source -eq 'codex') { 'OBSIDIAN_CODEX_NOTES_DIR' } else { 'OBSIDIAN_CHATGPT_NOTES_DIR' }
    $defaultNotesDir = if ($Source -eq 'codex') { 'Inbox/AI/Codex' } else { 'Inbox/AI/ChatGPT' }

    return Get-ConfigValue -LocalEnv $LocalEnv -Name $sourceDirSettingName -Fallback $defaultNotesDir
}

function Test-IsWritableParentPath {
    param([string]$Path)

    $current = [System.IO.Path]::GetFullPath($Path)
    while (-not [string]::IsNullOrWhiteSpace($current)) {
        if (Test-Path -LiteralPath $current) {
            try {
                $null = Get-Acl -LiteralPath $current -ErrorAction Stop
                return $true
            } catch {
                return $false
            }
        }

        $parent = Split-Path -Path $current -Parent
        if ($parent -eq $current) {
            break
        }

        $current = $parent
    }

    return $false
}

function ConvertTo-Slug {
    param([string]$Value)

    $slug = $Value.ToLowerInvariant()
    $slug = [regex]::Replace($slug, '[^a-z0-9]+', '-')
    $slug = $slug.Trim('-')
    if ([string]::IsNullOrWhiteSpace($slug)) {
        return 'note'
    }

    return $slug
}

function ConvertTo-YamlSingleQuoted {
    param([AllowNull()][string]$Value)

    if ($null -eq $Value) {
        return "''"
    }

    return "'" + ($Value -replace "'", "''") + "'"
}

function ConvertTo-BulletLines {
    param(
        [string[]]$Items,
        [string]$Placeholder
    )

    $cleanItems = @($Items | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.Trim() } | Select-Object -Unique)
    if ($cleanItems.Count -eq 0) {
        return @("- $Placeholder")
    }

    return @($cleanItems | ForEach-Object { "- $_" })
}

function Join-MarkdownLines {
    param([AllowEmptyString()][string[]]$Lines)

    return [string]::Join([Environment]::NewLine, $Lines) + [Environment]::NewLine
}

function Test-IsTechnicalCodexTitle {
    param([AllowNull()][string]$Title)

    if ([string]::IsNullOrWhiteSpace($Title)) {
        return $true
    }

    $trimmed = $Title.Trim()
    if ($trimmed -match '^rollout-\d{4}-\d{2}-\d{2}[Tt]\d{2}-\d{2}-\d{2}-') {
        return $true
    }

    if ($trimmed -match '^[0-9a-f]{8}-[0-9a-f-]{20,}$') {
        return $true
    }

    return $false
}

function Get-ReadableCodexTitle {
    param(
        [AllowNull()][string]$ThreadName,
        [AllowNull()][string]$FallbackText
    )

    $thread = if ($null -eq $ThreadName) { '' } else { $ThreadName.Trim() }
    if (-not (Test-IsTechnicalCodexTitle -Title $thread)) {
        return $thread
    }

    $fallback = if ($null -eq $FallbackText) { '' } else { ($FallbackText -replace '\s+', ' ').Trim() }
    if (-not [string]::IsNullOrWhiteSpace($fallback)) {
        if ($fallback -match '^(you are|repository:|project summary:)' ) {
            $fallback = ''
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($fallback)) {
        $fallback = [regex]::Replace($fallback, '^["'']+|["'':. ]+$', '')
        $fallback = [regex]::Replace($fallback, '^(you are|repository:|project summary:)\s*', '', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($fallback.Length -gt 90) {
            $fallback = $fallback.Substring(0, 90).Trim()
        }
        if (-not [string]::IsNullOrWhiteSpace($fallback)) {
            return $fallback
        }
    }

    if ($thread -match '^rollout-\d{4}-\d{2}-\d{2}[Tt]\d{2}-\d{2}-\d{2}-(.+)$') {
        $remainder = $matches[1]
        $remainder = [regex]::Replace($remainder, '-[0-9a-f]{8}-[0-9a-f-]{20,}$', '')
        $remainder = [regex]::Replace($remainder, '-[0-9a-f]{8}$', '')
        if (-not [string]::IsNullOrWhiteSpace($remainder)) {
            return $remainder
        }
    }

    return 'codex-session'
}

function Get-CodexNoteFileName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,
        [Parameter(Mandatory = $true)]
        [datetimeoffset]$CreatedAt,
        [Parameter(Mandatory = $true)]
        [string]$SessionId,
        [Parameter(Mandatory = $true)]
        [string]$TargetDir,
        [string[]]$ExistingSessionPaths = @()
    )

    $normalizedTitle = Get-ReadableCodexTitle -ThreadName $Title -FallbackText ''
    $slug = ConvertTo-Slug -Value $normalizedTitle
    $baseName = '{0}_{1}.md' -f $slug, $CreatedAt.ToString('dd-HHmm')
    $candidate = Join-Path $TargetDir $baseName
    if ((-not (Test-Path -LiteralPath $candidate)) -or (@($ExistingSessionPaths) -contains $candidate)) {
        return $baseName
    }

    $shortSession = if ($SessionId.Length -ge 4) { $SessionId.Substring(0, 4).ToLowerInvariant() } else { $SessionId.ToLowerInvariant() }
    $fallbackName = '{0}_{1}-{2}.md' -f $slug, $CreatedAt.ToString('dd-HHmm'), $shortSession
    $fallbackCandidate = Join-Path $TargetDir $fallbackName
    if ((-not (Test-Path -LiteralPath $fallbackCandidate)) -or (@($ExistingSessionPaths) -contains $fallbackCandidate)) {
        return $fallbackName
    }

    return '{0}_{1}-{2}-{3}.md' -f $slug, $CreatedAt.ToString('dd-HHmm'), $shortSession, 'dup'
}
