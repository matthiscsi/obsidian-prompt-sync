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
