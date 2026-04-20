param(
    [Parameter(Mandatory = $true)]
    [string]$Title,
    [Parameter(Mandatory = $true)]
    [string]$Project,
    [string]$Repo,
    [string]$VaultPath,
    [string]$NotesDir,
    [string[]]$Question,
    [string[]]$Summary,
    [string[]]$Decisions,
    [string[]]$Files,
    [string[]]$Commands,
    [string[]]$NextSteps,
    [string[]]$Tags,
    [datetime]$CreatedAt = (Get-Date),
    [switch]$PassThru
)

$scriptPath = Join-Path $PSScriptRoot 'new-obsidian-ai-note.ps1'

& $scriptPath `
    -Source 'chatgpt' `
    -Title $Title `
    -Project $Project `
    -Repo $Repo `
    -VaultPath $VaultPath `
    -NotesDir $NotesDir `
    -Question $Question `
    -Summary $Summary `
    -Decisions $Decisions `
    -Files $Files `
    -Commands $Commands `
    -NextSteps $NextSteps `
    -Tags $Tags `
    -CreatedAt $CreatedAt `
    -PassThru:$PassThru
