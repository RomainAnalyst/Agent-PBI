<#
    Construction des prompts copies dans le presse-papier -- source unique.

    Utilise par :
      - le menu console de Export-PowerBIMetadata-Full.ps1 (dot-source) ;
      - l'interface graphique Python, via src\Get-Prompt.ps1 ;
      - tests\Invoke-Tests.ps1 (controle de la bibliotheque de prompts).

    Format attendu d'un fichier docs\prompts\NN-xxx.md (voir docs\PROMPTS.md) :
      # NN. Titre
      **Fichiers** : `a.csv`, `b.csv` ...      (peut continuer sur les lignes suivantes)
      ... autres lignes d'en-tete ...
      un seul bloc de code (``` ou ```` si le corps contient lui-meme des blocs ```),
      dont le contenu est le corps du prompt.
#>

# Retire les accents d'une chaine -- reserve a l'affichage console (cp850),
# jamais aux fichiers produits qui peuvent garder les accents.
function Remove-Diacritiques {
    param([string]$Texte)
    if (-not $Texte) { return $Texte }
    $forme = $Texte.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = New-Object System.Text.StringBuilder
    foreach ($c in $forme.ToCharArray()) {
        $cat = [System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($c)
        if ($cat -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($c) }
    }
    return $sb.ToString().Normalize([System.Text.NormalizationForm]::FormC)
}

# Liste les CSV cites dans la ligne "Fichiers" d'un prompt qui n'existent pas
# dans le dossier d'export.
function Get-CsvManquants {
    param([string]$Fichiers, [string]$Dossier)
    $manq = @()
    foreach ($m in [regex]::Matches($Fichiers, '[\w\-]+\.(?:csv|md)')) {
        if (-not (Test-Path (Join-Path $Dossier $m.Value))) { $manq += $m.Value }
    }
    return $manq
}

# Renvoie le contenu de chaque bloc de code de premier niveau d'un texte
# Markdown. Une cloture doit avoir exactement la meme longueur que l'ouverture :
# un bloc ``` place a l'interieur d'un bloc ```` fait partie du contenu. Un
# bloc ouvert mais jamais ferme n'est pas renvoye.
function Get-BlocsCode {
    param([string]$Texte)
    $blocs = @()
    if (-not $Texte) { return $blocs }
    $lignes = $Texte -split "\r?\n"
    $debut = -1; $fence = $null
    for ($i = 0; $i -lt $lignes.Count; $i++) {
        if ($debut -lt 0) {
            if ($lignes[$i] -match '^(`{3,})[\w\-]*\s*$') { $fence = $Matches[1]; $debut = $i + 1 }
        } elseif ($lignes[$i].TrimEnd() -eq $fence) {
            # Plage explicite : $lignes[$debut..($i-1)] s'inverserait si le bloc est vide.
            $blocs += $(if ($i -gt $debut) { ($lignes[$debut..($i - 1)] -join "`n") } else { "" })
            $debut = -1; $fence = $null
        }
    }
    return $blocs
}

# Lit docs\PROMPTS.md et docs\prompts\*.md pour batir la liste des prompts
# disponibles. Renvoie un tableau vide si le dossier docs n'est pas present
# (deploiement partiel) plutot que d'echouer.
function Get-PromptsDisponibles {
    param([string]$RepoRoot)
    $indexPath  = Join-Path $RepoRoot "docs\PROMPTS.md"
    $promptsDir = Join-Path $RepoRoot "docs\prompts"
    if (-not (Test-Path $indexPath) -or -not (Test-Path $promptsDir)) { return @() }

    # Regles communes : premier bloc de code de docs\PROMPTS.md.
    $blocsIndex     = @(Get-BlocsCode (Get-Content $indexPath -Raw -Encoding UTF8))
    $reglesCommunes = $(if ($blocsIndex.Count -gt 0) { $blocsIndex[0] } else { "" })

    $resultat = @()
    foreach ($f in (Get-ChildItem $promptsDir -Filter "*.md" | Sort-Object Name)) {
        $texte  = Get-Content $f.FullName -Raw -Encoding UTF8
        $lignes = $texte -split "\r?\n"

        $titre = ($lignes | Where-Object { $_.Trim() } | Select-Object -First 1) -replace '^#\s*', '' -replace '^\d+[a-zA-Z]?\.\s*', ''

        $fichiers = ""
        for ($i = 0; $i -lt $lignes.Count; $i++) {
            if ($lignes[$i] -match '^\*\*Fichiers\*\*\s*:?\s*(.*)$') {
                $morceaux = @($Matches[1])
                $j = $i + 1
                while ($j -lt $lignes.Count -and $lignes[$j].Trim()) { $morceaux += $lignes[$j]; $j++ }
                $fichiers = (($morceaux -join ' ') -replace '`', '').Trim()
                break
            }
        }

        $blocs = @(Get-BlocsCode $texte)
        $resultat += [PSCustomObject]@{
            # Pas de cast [int] : un identifiant comme "3a" (prompts 03a/03b,
            # scission d'un meme prompt) n'est pas un entier valide.
            Numero          = ($f.BaseName -replace '^0*(\d+[a-zA-Z]?).*', '$1')
            Fichier         = $f.Name
            Titre           = $titre
            TitreConsole    = Remove-Diacritiques $titre
            Fichiers        = $fichiers
            FichiersConsole = Remove-Diacritiques $fichiers
            Corps           = $(if ($blocs.Count -gt 0) { $blocs[0] } else { "" })
            NbBlocs         = $blocs.Count
            ReglesCommunes  = $reglesCommunes
        }
    }
    return $resultat
}

# Texte exact a coller dans l'assistant IA : regles communes + fichiers requis
# + corps du prompt, balises <STANDARD_VERSION>/<TEMPLATE_INFO> remplacees
# depuis config\standard-reference.json. Leve une exception plutot que de
# renvoyer un prompt vide, tronque ou avec des balises non remplacees : un
# prompt silencieusement faux est pire qu'un prompt absent (meme principe que
# la decision 004).
function New-TextePrompt {
    param($Prompt, [string]$OutputFolder, [string]$RepoRoot)
    if (-not $Prompt.ReglesCommunes -or -not $Prompt.ReglesCommunes.Trim()) {
        throw "Regles communes introuvables : premier bloc de code de docs\PROMPTS.md absent ou non ferme."
    }
    if (-not $Prompt.Corps -or -not $Prompt.Corps.Trim()) {
        throw "Corps du prompt $($Prompt.Numero) introuvable dans docs\prompts\$($Prompt.Fichier) : bloc de code absent ou non ferme."
    }

    $texte = New-Object System.Text.StringBuilder
    [void]$texte.AppendLine($Prompt.ReglesCommunes.Trim())
    [void]$texte.AppendLine("")
    # Noms de fichiers seuls : jamais le chemin local de l'utilisateur dans le
    # texte envoye a l'assistant IA (decision 025). $OutputFolder reste un
    # parametre pour les appelants (menu console, Get-Prompt.ps1).
    [void]$texte.AppendLine("Fichiers joints : $($Prompt.Fichiers)")
    [void]$texte.AppendLine("")
    [void]$texte.AppendLine($Prompt.Corps.Trim())
    $contenu = $texte.ToString()

    if ($contenu -match '<STANDARD_VERSION>|<TEMPLATE_INFO>') {
        $refPath = Join-Path $RepoRoot "config\standard-reference.json"
        if (-not (Test-Path $refPath)) {
            throw "Le prompt $($Prompt.Numero) attend config\standard-reference.json, introuvable : balises <STANDARD_VERSION>/<TEMPLATE_INFO> non remplacees."
        }
        $ref = Get-Content $refPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($champ in 'standardNom', 'standardVersion', 'standardDate', 'templateNom', 'templateVersion', 'regleDocumentation') {
            if (-not "$($ref.$champ)".Trim()) { throw "config\standard-reference.json : champ '$champ' absent ou vide." }
        }
        $texteStandard = "$($ref.standardNom) v$($ref.standardVersion) ($($ref.standardDate))"
        $texteTemplate = "$($ref.templateNom) v$($ref.templateVersion) (Regle $($ref.regleDocumentation))"
        $contenu = $contenu.Replace('<STANDARD_VERSION>', $texteStandard).Replace('<TEMPLATE_INFO>', $texteTemplate)
    }
    return $contenu
}
