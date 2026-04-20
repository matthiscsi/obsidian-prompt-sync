param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('codex', 'chatgpt')]
    [string]$Source,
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

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-TagList {
    param(
        [string]$Source,
        [string[]]$Tags
    )

    $result = New-Object System.Collections.Generic.List[string]
    $result.Add('ai')
    $result.Add($Source)

    foreach ($tag in @($Tags | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        $result.Add((ConvertTo-Slug -Value $tag))
    }

    return $result | Select-Object -Unique
}

$commonPath = Join-Path $PSScriptRoot 'obsidian\obsidian-sync-common.ps1'
. $commonPath

$repoRoot = Resolve-ObsidianPromptSyncRepoRoot -ScriptRoot $PSScriptRoot -ExplicitRepoRoot ''
$localEnv = Get-LocalEnvMap -RepoRoot $repoRoot

$resolvedVaultPath = Get-ObsidianVaultPath -LocalEnv $localEnv -ExplicitVaultPath $VaultPath
$NotesDir = Get-ObsidianNotesDir -LocalEnv $localEnv -Source $Source -ExplicitNotesDir $NotesDir
$noteDirectory = [System.IO.Path]::GetFullPath((Join-Path $resolvedVaultPath $NotesDir))
New-Item -ItemType Directory -Force -Path $noteDirectory | Out-Null

$createdText = $CreatedAt.ToString('yyyy-MM-ddTHH:mm:ssK')
$timestampPrefix = $CreatedAt.ToString('yyyy-MM-dd_HHmm')
$projectSlug = ConvertTo-Slug -Value $Project
$fileName = '{0}_{1}_{2}.md' -f $timestampPrefix, $Source, $projectSlug
$notePath = Join-Path $noteDirectory $fileName

$tagList = @(ConvertTo-TagList -Source $Source -Tags $Tags)
$tagYamlLines = @($tagList | ForEach-Object { '  - ' + (ConvertTo-YamlSingleQuoted -Value $_) })

$questionLines = ConvertTo-BulletLines -Items $Question -Placeholder 'Beschrijf hier kort de oorspronkelijke vraag of context.'
$summaryLines = ConvertTo-BulletLines -Items $Summary -Placeholder 'Vat hier de uitkomst of het antwoord samen.'
$decisionLines = ConvertTo-BulletLines -Items $Decisions -Placeholder 'Noteer hier belangrijke keuzes, aannames of trade-offs.'
$fileLines = ConvertTo-BulletLines -Items $Files -Placeholder 'Vul hier relevante bestanden, paden of links in.'
$commandLines = ConvertTo-BulletLines -Items $Commands -Placeholder 'Vul hier belangrijke commands, tools of handmatige stappen in.'
$nextStepLines = ConvertTo-BulletLines -Items $NextSteps -Placeholder 'Vul hier de eerstvolgende concrete stap in.'

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add('---')
$lines.Add('source: ' + (ConvertTo-YamlSingleQuoted -Value $Source))
$lines.Add('created: ' + (ConvertTo-YamlSingleQuoted -Value $createdText))
$lines.Add('project: ' + (ConvertTo-YamlSingleQuoted -Value $Project))
$lines.Add('repo: ' + (ConvertTo-YamlSingleQuoted -Value $Repo))
$lines.Add('tags:')
foreach ($tagYamlLine in $tagYamlLines) {
    $lines.Add($tagYamlLine)
}
$lines.Add('---')
$lines.Add('')
$lines.Add('# ' + $Title.Trim())
$lines.Add('')
$lines.Add('## Vraag / doel')
foreach ($line in $questionLines) {
    $lines.Add($line)
}
$lines.Add('')
$lines.Add('## Uitkomst')
foreach ($line in $summaryLines) {
    $lines.Add($line)
}
$lines.Add('')
$lines.Add('## Belangrijke beslissingen')
foreach ($line in $decisionLines) {
    $lines.Add($line)
}
$lines.Add('')
$lines.Add('## Bestanden / paden')
foreach ($line in $fileLines) {
    $lines.Add($line)
}
$lines.Add('')
$lines.Add('## Commands / acties')
foreach ($line in $commandLines) {
    $lines.Add($line)
}
$lines.Add('')
$lines.Add('## Volgende stappen')
foreach ($line in $nextStepLines) {
    $lines.Add($line)
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($notePath, (Join-MarkdownLines -Lines $lines), $utf8NoBom)

$result = [PSCustomObject]@{
    source = $Source
    created = $createdText
    project = $Project
    repo = $Repo
    title = $Title
    vaultPath = $resolvedVaultPath
    notesDir = $NotesDir
    notePath = $notePath
    tags = $tagList
}

if ($PassThru) {
    $result
} else {
    Write-Host ('Created Obsidian note: {0}' -f $notePath)
}
