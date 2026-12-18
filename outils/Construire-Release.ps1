<#
.SYNOPSIS
    Fabrique le zip de diffusion d'APEX et son empreinte SHA-256.

.DESCRIPTION
    Le zip ne contient que ce qu'un utilisateur doit recevoir (liste blanche
    ci-dessous), pris parmi les fichiers versionnes par git : jamais de venv,
    de cache Python, de fichier de travail (TODO, DECISIONS), de test ni
    d'export. Le numero de version est lu dans le fichier VERSION.

    Produit dans dist\ :
      APEX-v<version>.zip          dossier racine APEX-v<version>\ dans le zip
      APEX-v<version>.zip.sha256   empreinte, au format de sha256sum

.PARAMETER SansTests
    Ne lance pas tests\Invoke-Tests.ps1 avant la construction.

.PARAMETER Brouillon
    Accepte un depot avec des modifications non commitees (zip de test).
    Sans ce switch, le zip doit correspondre exactement a un commit.

.EXEMPLE
    powershell -ExecutionPolicy Bypass -File .\outils\Construire-Release.ps1
#>
param(
    [switch]$SansTests,
    [switch]$Brouillon
)
$ErrorActionPreference = 'Stop'
$racine = Split-Path $PSScriptRoot -Parent
Set-Location $racine

# --- Ce qui est diffuse (chemins relatifs, '/' comme separateur git) ----
$listeBlanche = @(
    '^Lancer-APEX\.bat$',
    '^LISEZ-MOI\.md$',
    '^CONDITIONS-D-UTILISATION\.md$',
    '^SECURITE-ET-CONFIDENTIALITE\.md$',
    '^COMPOSANTS-TIERS\.md$',
    '^CHANGELOG\.md$',
    '^LICENSE$',
    '^VERSION$',
    '^requirements\.txt$',
    '^src/[^/]+\.(ps1|py)$',
    '^docs/PROMPTS\.md$',
    '^docs/prompts/[^/]+\.md$',
    '^config/[^/]+\.json$',
    '^TabularEditor/',
    '^wheels/[^/]+\.whl$'
)
# Garde-fou : ces fichiers ne doivent jamais partir, meme si la liste
# blanche venait a etre elargie par erreur.
$interdits = '(^|/)(TODO|DECISIONS)\.md$|^tests/|^outils/|\.lnk$|__pycache__|(^|/)venv/|\.bim$|\.pbix$'

# --- Version -------------------------------------------------------
$version = ([System.IO.File]::ReadAllText((Join-Path $racine 'VERSION'))).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "VERSION invalide : '$version' (attendu : X.Y.Z)" }
$nom = "APEX-v$version"
Write-Host "=== Construction de $nom ===" -ForegroundColor Cyan

# --- Etat du depot -------------------------------------------------
$git = Get-Command git -ErrorAction SilentlyContinue
if (-not $git) { throw "git introuvable : il sert a ne prendre que les fichiers versionnes." }
$modifs = @(& git status --porcelain --untracked-files=no)
if ($modifs.Count -gt 0) {
    if (-not $Brouillon) {
        $modifs | ForEach-Object { Write-Host "   $_" -ForegroundColor DarkYellow }
        throw "Modifications non commitees : commitez-les, ou relancez avec -Brouillon pour un zip de test."
    }
    Write-Host "ATTENTION : zip de brouillon, construit avec des modifications non commitees." -ForegroundColor DarkYellow
}
$commit = (& git rev-parse --short HEAD).Trim()

# --- Tests ---------------------------------------------------------
if (-not $SansTests) {
    Write-Host "-> Tests de non-regression..." -ForegroundColor Cyan
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $racine 'tests\Invoke-Tests.ps1') *> $null
    if ($LASTEXITCODE -ne 0) { throw "Les tests echouent : lancez tests\Invoke-Tests.ps1 pour le detail." }
    Write-Host "   OK" -ForegroundColor Green
}

# --- Selection des fichiers -----------------------------------------
$fichiers = @(& git ls-files | Where-Object {
    $f = $_
    ($listeBlanche | Where-Object { $f -match $_ }) -and ($f -notmatch $interdits)
} | Sort-Object)
foreach ($obligatoire in 'Lancer-APEX.bat', 'LISEZ-MOI.md', 'LICENSE', 'src/Export-PowerBIMetadata-Full.ps1', 'TabularEditor/TabularEditor.exe') {
    if ($fichiers -notcontains $obligatoire) { throw "Fichier obligatoire absent du zip : $obligatoire" }
}

# --- Ecriture du zip (separateur '/', lisible par tous les outils) ---
$dist = Join-Path $racine 'dist'
if (-not (Test-Path $dist)) { New-Item -ItemType Directory -Path $dist | Out-Null }
$zip = Join-Path $dist "$nom.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$flux = [System.IO.File]::Open($zip, 'CreateNew')
$archive = New-Object System.IO.Compression.ZipArchive($flux, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($f in $fichiers) {
        $source = Join-Path $racine ($f -replace '/', '\')
        $octets = [System.IO.File]::ReadAllBytes($source)
        # Un .bat doit etre en CRLF pour cmd.exe, quel que soit le reglage git du poste.
        if ($f -match '\.bat$') {
            $texte = [System.Text.Encoding]::ASCII.GetString($octets) -replace "`r?`n", "`r`n"
            $octets = [System.Text.Encoding]::ASCII.GetBytes($texte)
        }
        $entree = $archive.CreateEntry("$nom/$f", [System.IO.Compression.CompressionLevel]::Optimal)
        $entree.LastWriteTime = (Get-Item $source).LastWriteTime
        $sortie = $entree.Open()
        try { $sortie.Write($octets, 0, $octets.Length) } finally { $sortie.Dispose() }
    }
} finally {
    $archive.Dispose(); $flux.Dispose()
}

# --- Empreinte -----------------------------------------------------
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLowerInvariant()
[System.IO.File]::WriteAllText("$zip.sha256", "$hash  $nom.zip`n", (New-Object System.Text.UTF8Encoding($false)))

$taille = [math]::Round((Get-Item $zip).Length / 1MB, 1)
Write-Host ""
Write-Host "Zip     : $zip ($($fichiers.Count) fichiers, $taille Mo)" -ForegroundColor Green
Write-Host "SHA-256 : $hash" -ForegroundColor Green
Write-Host "Commit  : $commit$(if ($Brouillon -and $modifs.Count -gt 0) { ' (+ modifications non commitees)' })" -ForegroundColor Green
