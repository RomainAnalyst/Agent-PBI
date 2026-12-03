<#
.SYNOPSIS
    Ecrit dans un fichier le texte d'un prompt, tel que le menu console le copie.

.DESCRIPTION
    Point d'entree de l'interface graphique (src\ui_backend.py) : elle n'a pas
    sa propre logique de construction des prompts, elle appelle ce script, qui
    s'appuie sur src\Prompts.ps1 comme le menu console. Le texte est ecrit en
    UTF-8 sans BOM dans un fichier plutot que sur la sortie standard, dont
    l'encodage depend de la page de code du poste.

    Code de retour : 0 si le fichier est ecrit, 1 sinon (message sur stderr).

.EXEMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Get-Prompt.ps1 -Numero 3a -OutputFolder "C:\...\MonRapport" -Destination "$env:TEMP\prompt.txt"
#>
param(
    [Parameter(Mandatory = $true)][string]$Numero,
    [Parameter(Mandatory = $true)][string]$OutputFolder,
    [Parameter(Mandatory = $true)][string]$Destination
)

$ErrorActionPreference = 'Stop'
try {
    . (Join-Path $PSScriptRoot 'Prompts.ps1')
    $repoRoot = Split-Path $PSScriptRoot -Parent
    $trouves = @(Get-PromptsDisponibles $repoRoot | Where-Object { "$($_.Numero)" -eq $Numero.Trim() })
    if ($trouves.Count -ne 1) {
        throw "Prompt '$Numero' : $($trouves.Count) fichier(s) correspondant(s) dans docs\prompts (1 attendu)."
    }
    $texte = New-TextePrompt $trouves[0] $OutputFolder $repoRoot
    [System.IO.File]::WriteAllText($Destination, $texte, (New-Object System.Text.UTF8Encoding($false)))
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
