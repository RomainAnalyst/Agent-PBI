<#
    Lance les tests sur toutes les fixtures presentes.
    Pester n'est pas requis : la PowerShell Gallery est souvent bloquee en
    entreprise. Si Pester 5 est disponible, il pourra etre branche ici.
#>
$echec = $false
$repoRoot     = Split-Path $PSScriptRoot -Parent
$scriptExport = Join-Path $repoRoot "src\Export-PowerBIMetadata-Full.ps1"
$ps64 = Join-Path $env:SystemRoot "SysNative\WindowsPowerShell\v1.0\powershell.exe"
if (-not (Test-Path $ps64)) { $ps64 = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe" }

# ------------------------------------------------------------------
# Bibliotheque de prompts : chaque prompt doit produire, par le chemin
# commun aux deux interfaces (src\Prompts.ps1), un texte complet -- regles
# communes + fichiers + corps non vide, sans balise non remplacee. Le
# catalogue de l'interface graphique doit correspondre aux fichiers.
# ------------------------------------------------------------------
function Test-BibliothequePrompts {
    $err = @()
    . (Join-Path $repoRoot "src\Prompts.ps1")
    $prompts = @(Get-PromptsDisponibles $repoRoot)
    if ($prompts.Count -eq 0) { return @("aucun prompt lu sous docs\prompts") }

    $regles = $prompts[0].ReglesCommunes
    if (-not $regles -or $regles -notmatch '(?m)^5\.\s') { $err += "regles communes de docs\PROMPTS.md absentes ou incompletes (regle 5 introuvable)" }

    $doublons = @($prompts | Group-Object Numero | Where-Object { $_.Count -gt 1 })
    foreach ($d in $doublons) { $err += "numero de prompt en double : $($d.Name)" }

    $sortieFictive = Join-Path ([System.IO.Path]::GetTempPath()) "Rapport_Test"
    foreach ($p in $prompts) {
        $nom = $p.Fichier
        $premiere = (Get-Content (Join-Path $repoRoot "docs\prompts\$nom") -Encoding UTF8 | Where-Object { $_.Trim() } | Select-Object -First 1)
        if ($premiere -notmatch "^#\s+$([regex]::Escape($p.Numero))\.\s+\S") { $err += "${nom} : la premiere ligne doit etre '# $($p.Numero). Titre' (lu : '$premiere')" }
        if (-not $p.Fichiers) { $err += "${nom} : ligne **Fichiers** absente" }
        if ($p.NbBlocs -ne 1) { $err += "${nom} : $($p.NbBlocs) bloc(s) de code ferme(s), 1 attendu" }
        try {
            $texte = New-TextePrompt $p $sortieFictive $repoRoot
            if (-not $texte.StartsWith($regles.Trim())) { $err += "${nom} : le texte copie ne commence pas par les regles communes" }
            if ($texte -match '<STANDARD_VERSION>|<TEMPLATE_INFO>') { $err += "${nom} : balise non remplacee" }
            if ($p.Corps.Trim().Length -lt 200) { $err += "${nom} : corps suspect ($($p.Corps.Trim().Length) caracteres)" }
        } catch {
            $err += "${nom} : $($_.Exception.Message)"
        }
    }

    # Catalogue de l'interface graphique (src\ui_catalogue.py).
    $cat = Get-Content (Join-Path $repoRoot "src\ui_catalogue.py") -Raw -Encoding UTF8
    $entrees = [regex]::Matches($cat, '(?s)\{\s*"id":\s*"([^"]+)".*?"fichiers":\s*\[([^\]]*)\].*?"fichier_md":\s*"([^"]+)"')
    $idsCatalogue = @()
    foreach ($e in $entrees) {
        $id = $e.Groups[1].Value; $idsCatalogue += $id
        $p = $prompts | Where-Object { $_.Numero -eq $id } | Select-Object -First 1
        if (-not $p) { $err += "ui_catalogue.py : id '$id' sans fichier dans docs\prompts"; continue }
        if ($p.Fichier -ne $e.Groups[3].Value) { $err += "ui_catalogue.py : id '$id' pointe vers '$($e.Groups[3].Value)', fichier reel '$($p.Fichier)'" }
        $motif = '[\w<>\-]+\.(?:csv|json|svg|md)'
        $attendus = @([regex]::Matches($p.Fichiers, $motif) | ForEach-Object { $_.Value } | Sort-Object -Unique)
        $declares = @([regex]::Matches($e.Groups[2].Value, $motif) | ForEach-Object { $_.Value } | Sort-Object -Unique)
        if (Compare-Object $attendus $declares) {
            $err += "ui_catalogue.py : fichiers du prompt '$id' differents de l'en-tete de $($p.Fichier) (en-tete : $($attendus -join ', ') ; catalogue : $($declares -join ', '))"
        }
    }
    foreach ($p in $prompts) { if ($idsCatalogue -notcontains $p.Numero) { $err += "ui_catalogue.py : prompt '$($p.Numero)' absent du catalogue" } }

    # Point d'entree de l'interface graphique : meme texte, octet pour octet.
    $p3a = $prompts | Where-Object { $_.Numero -eq '3a' } | Select-Object -First 1
    if ($p3a) {
        $dest = Join-Path ([System.IO.Path]::GetTempPath()) "PBI_Test_prompt_$([guid]::NewGuid().ToString('N').Substring(0,8)).txt"
        & $ps64 -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "src\Get-Prompt.ps1") -Numero 3a -OutputFolder $sortieFictive -Destination $dest 2>$null
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $dest)) {
            $err += "Get-Prompt.ps1 -Numero 3a : code $LASTEXITCODE, aucun fichier produit"
        } else {
            $attendu = $null; try { $attendu = New-TextePrompt $p3a $sortieFictive $repoRoot } catch { }
            if ([System.IO.File]::ReadAllText($dest, [System.Text.Encoding]::UTF8) -cne $attendu) { $err += "Get-Prompt.ps1 : texte different de celui du menu console" }
            Remove-Item $dest -Force
        }
        & $ps64 -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "src\Get-Prompt.ps1") -Numero 999 -OutputFolder $sortieFictive -Destination $dest 2>$null
        if ($LASTEXITCODE -ne 1 -or (Test-Path $dest)) { $err += "Get-Prompt.ps1 -Numero 999 : code $LASTEXITCODE au lieu de 1" }
    }
    return $err
}

Write-Host "`n=== bibliotheque de prompts ===" -ForegroundColor Cyan
$erreursPrompts = @(Test-BibliothequePrompts)
if ($erreursPrompts.Count -gt 0) {
    foreach ($e in $erreursPrompts) { Write-Host "    ECHEC : $e" -ForegroundColor Red }
    $echec = $true
} else {
    Write-Host "    OK : chaque prompt produit un texte complet, catalogue de l'interface aligne" -ForegroundColor Green
}

# ------------------------------------------------------------------
# Signal d'echec de l'export : code 1 et aucun fichier resultat quand le
# script s'arrete avant la fin (ici : .bim introuvable).
# ------------------------------------------------------------------
Write-Host "`n=== export interrompu ===" -ForegroundColor Cyan
$sortieKo = Join-Path ([System.IO.Path]::GetTempPath()) "PBI_Test_ko_$([guid]::NewGuid().ToString('N').Substring(0,8))"
$resultatKo = "$sortieKo.resultat.txt"
Set-Content -Path $resultatKo -Value "residu d'un run precedent" -Encoding UTF8
& $scriptExport -BimPath (Join-Path $sortieKo "absent.bim") -OutputFolder $sortieKo -ReportName "ko" -SkipDmv -SansOuverture -SansMenu -FichierResultat $resultatKo *> $null
$codeKo = $LASTEXITCODE
if ($codeKo -ne 1 -or (Test-Path $resultatKo)) {
    Write-Host "    ECHEC : code $codeKo (1 attendu), fichier resultat present : $(Test-Path $resultatKo)" -ForegroundColor Red
    $echec = $true
} else {
    Write-Host "    OK : code 1, fichier resultat d'un run precedent supprime" -ForegroundColor Green
}
Remove-Item $sortieKo, $resultatKo -Recurse -Force -ErrorAction SilentlyContinue

# ------------------------------------------------------------------
# Fichiers d'un export precedent : purges au debut de chaque export, sauf
# le .bim fourni par -BimPath ; arret propre si un fichier est verrouille.
# ------------------------------------------------------------------
Write-Host "`n=== fichiers perimes ===" -ForegroundColor Cyan
$fixRel = Join-Path $PSScriptRoot "fixtures\relations-supprimables"
if (Test-Path (Join-Path $fixRel "Model.bim")) {
    $sortieP = Join-Path ([System.IO.Path]::GetTempPath()) "PBI_Test_perime_$([guid]::NewGuid().ToString('N').Substring(0,8))"
    $dossierP = Join-Path $sortieP "perime"
    $errP = @()
    & $scriptExport -BimPath (Join-Path $fixRel "Model.bim") -PbipFolder $fixRel -OutputFolder $sortieP -ReportName "perime" -SkipDmv -SansOuverture -SansMenu *> $null
    if (-not (Test-Path (Join-Path $dossierP "24_Champs_NonUtilises.csv"))) { $errP += "1er export : 24_Champs_NonUtilises.csv absent (fixture ?)" }

    # 2e export sans couche rapport, depuis un .bim place dans le dossier de sortie.
    $bimLocal = Join-Path $dossierP "perime.bim"
    Copy-Item (Join-Path $fixRel "Model.bim") $bimLocal
    & $scriptExport -BimPath $bimLocal -OutputFolder $sortieP -ReportName "perime" -SkipReport -SkipDmv -SansOuverture -SansMenu *> $null
    if ($LASTEXITCODE -ne 0) { $errP += "2e export : code $LASTEXITCODE" }
    foreach ($f in '24_Champs_NonUtilises.csv', '20_Pages.csv', '22_Champs_Visuels.csv', 'perime.report.json') {
        if (Test-Path (Join-Path $dossierP $f)) { $errP += "$f d'un export precedent toujours present" }
    }
    if (-not (Test-Path $bimLocal)) { $errP += ".bim fourni par -BimPath supprime" }
    if ((Get-Content (Join-Path $dossierP "Resume.md") -Raw) -match '24_Champs_NonUtilises') { $errP += "Resume.md cite un fichier perime" }

    # 3e export avec un fichier verrouille : code 1, message, rien d'ecrase.
    $verrou = [System.IO.File]::Open((Join-Path $dossierP "01_Tables.csv"), 'Open', 'Read', 'None')
    try {
        & $scriptExport -BimPath $bimLocal -OutputFolder $sortieP -ReportName "perime" -SkipReport -SkipDmv -SansOuverture -SansMenu *> $null
        if ($LASTEXITCODE -ne 1) { $errP += "fichier verrouille : code $LASTEXITCODE au lieu de 1" }
    } finally { $verrou.Close() }

    if ($errP.Count -gt 0) {
        foreach ($e in $errP) { Write-Host "    ECHEC : $e" -ForegroundColor Red }
        $echec = $true
    } else {
        Write-Host "    OK : fichiers perimes purges, .bim fourni conserve, fichier verrouille signale" -ForegroundColor Green
    }
    Remove-Item $sortieP -Recurse -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------
# Masquage des donnees personnelles : aucun e-mail, membre RLS ni secret
# de connexion dans les fichiers produits ; un meme identifiant garde le
# meme pseudonyme d'un fichier a l'autre ; le .bim fourni n'est pas
# modifie ; -SansMasquage laisse les valeurs d'origine.
# ------------------------------------------------------------------
Write-Host "`n=== masquage des donnees personnelles ===" -ForegroundColor Cyan
$fixDP = Join-Path $PSScriptRoot "fixtures\donnees-personnelles"
if (Test-Path (Join-Path $fixDP "Model.bim")) {
    $errM = @()
    $bimDP = Join-Path $fixDP "Model.bim"
    $empreinteAvant = (Get-FileHash $bimDP).Hash
    $sortieM = Join-Path ([System.IO.Path]::GetTempPath()) "PBI_Test_masque_$([guid]::NewGuid().ToString('N').Substring(0,8))"
    & $scriptExport -BimPath $bimDP -OutputFolder $sortieM -ReportName "masque" -SkipReport -SkipDmv -SansOuverture -SansMenu *> $null
    if ($LASTEXITCODE -ne 0) { $errM += "export masque : code $LASTEXITCODE" }
    $dossierM = Join-Path $sortieM "masque"
    $interdits = 'jeanne.martin@exemple.com', 'pdurand', 'MotDePasse!123', 'compte_technique', 'Secret456', 'compte_odbc', 'a1b2c3d4-0000'
    foreach ($fic in Get-ChildItem $dossierM -File) {
        $txt = [System.IO.File]::ReadAllText($fic.FullName, [System.Text.Encoding]::UTF8)
        foreach ($i in $interdits) { if ($txt.IndexOf($i, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $errM += "$($fic.Name) contient encore '$i'" } }
    }
    $rls = @(Import-Csv (Join-Path $dossierM "09_Roles_RLS.csv") -Delimiter ';' -Encoding UTF8)
    if ($rls.Count -ne 1) { $errM += "09_Roles_RLS.csv : $($rls.Count) lignes au lieu de 1" }
    elseif ($rls[0].Membres -ne 'utilisateur_1@masque.invalid | utilisateur_2@masque.invalid') { $errM += "09_Roles_RLS.csv : membres '$($rls[0].Membres)'" }
    elseif ($rls[0].FiltreDAX -notmatch 'USERPRINCIPALNAME\(\) = "utilisateur_1@masque\.invalid"') { $errM += "filtre DAX : pseudonyme different de celui du membre ('$($rls[0].FiltreDAX)')" }
    $src = @(Import-Csv (Join-Path $dossierM "12_SourcesDonnees.csv") -Delimiter ';' -Encoding UTF8)
    if ($src.Count -ne 1 -or $src[0].ConnectionString -notmatch 'Data Source=srv-test\.exemple\.local;.*User ID=\*\*\*;Password=\*\*\*') { $errM += "12_SourcesDonnees.csv : chaine '$($src[0].ConnectionString)'" }
    if ((Get-Content (Join-Path $dossierM "Resume.md") -Raw) -notmatch '2 identifiant') { $errM += "Resume.md : nombre d'identifiants masques absent" }
    if ((Get-FileHash $bimDP).Hash -ne $empreinteAvant) { $errM += ".bim fourni par -BimPath modifie" }
    Remove-Item $sortieM -Recurse -Force -ErrorAction SilentlyContinue

    & $scriptExport -BimPath $bimDP -OutputFolder $sortieM -ReportName "clair" -SkipReport -SkipDmv -SansOuverture -SansMenu -SansMasquage *> $null
    $rlsClair = @(Import-Csv (Join-Path $sortieM "clair\09_Roles_RLS.csv") -Delimiter ';' -Encoding UTF8)
    if ($rlsClair.Count -ne 1 -or $rlsClair[0].Membres -notmatch 'jeanne\.martin@exemple\.com') { $errM += "-SansMasquage : membres d'origine absents" }
    Remove-Item $sortieM -Recurse -Force -ErrorAction SilentlyContinue

    if ($errM.Count -gt 0) {
        foreach ($e in $errM) { Write-Host "    ECHEC : $e" -ForegroundColor Red }
        $echec = $true
    } else {
        Write-Host "    OK : e-mails, membres RLS et secrets masques ; pseudonymes coherents ; .bim fourni intact" -ForegroundColor Green
    }
}

# ------------------------------------------------------------------
# Fichiers prepares pour l'IA (etape 5) a partir de lignes DMV
# synthetiques : aucun Power BI n'est requis. Les fonctions sont extraites
# du script d'export par son arbre syntaxique, sans l'executer.
# ------------------------------------------------------------------
Write-Host "`n=== calculs pour l'IA (DMV synthetiques) ===" -ForegroundColor Cyan
$ast = [System.Management.Automation.Language.Parser]::ParseFile($scriptExport, [ref]$null, [ref]$null)
$aCharger = 'P', 'E', 'Get-NomStockage', 'Get-MemoireParColonne', 'Get-AretesDependances', 'Get-DependancesObjets'
foreach ($fd in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
    if ($aCharger -contains $fd.Name) { . ([scriptblock]::Create($fd.Extent.Text)) }
}
$errIA = @()
$segs = @(
    [pscustomobject]@{ DIMENSION_NAME = 'Ventes'; TABLE_ID = 'Ventes (12)'; COLUMN_ID = 'Montant (40)'; USED_SIZE = 1000 },
    [pscustomobject]@{ DIMENSION_NAME = 'Ventes'; TABLE_ID = 'Ventes (12)'; COLUMN_ID = 'Montant (40)'; USED_SIZE = 500 },
    [pscustomobject]@{ DIMENSION_NAME = 'Ventes'; TABLE_ID = 'H$Ventes (12)$Montant (40)'; COLUMN_ID = 'POS_TO_ID (1)'; USED_SIZE = 200 },
    [pscustomobject]@{ DIMENSION_NAME = 'Ventes'; TABLE_ID = 'R$Ventes (12)$abc'; COLUMN_ID = 'x'; USED_SIZE = 9999 },
    [pscustomobject]@{ DIMENSION_NAME = 'Ventes'; TABLE_ID = 'Ventes (12)'; COLUMN_ID = 'RowNumber-2662979B (1)'; USED_SIZE = 9999 }
)
$colSt = @(
    [pscustomobject]@{ DIMENSION_NAME = 'Ventes'; TABLE_ID = 'Ventes (12)'; ATTRIBUTE_NAME = 'Montant'; COLUMN_TYPE = 'BASIC_DATA'; DICTIONARY_SIZE = 300 },
    [pscustomobject]@{ DIMENSION_NAME = 'Ventes'; TABLE_ID = 'Ventes (12)'; ATTRIBUTE_NAME = 'Montant'; COLUMN_TYPE = 'RELATIONSHIP'; DICTIONARY_SIZE = 9999 }
)
$mem = Get-MemoireParColonne $segs $colSt
$total = if ($mem.ContainsKey('ventes|montant')) { $m = $mem['ventes|montant']; $m.Donnees + $m.Dictionnaire + $m.Hierarchie } else { -1 }
if ($total -ne 2000) { $errIA += "poids de Ventes[Montant] : $total octets au lieu de 2000" }
if ($mem.Count -ne 1) { $errIA += "poids memoire : $($mem.Count) colonnes au lieu de 1 (lignes internes non exclues ?)" }

$tablesSynth = @([pscustomobject]@{ name = 'Ventes'
    columns  = @([pscustomobject]@{ name = 'Montant' }, [pscustomobject]@{ name = 'Region' })
    measures = @([pscustomobject]@{ name = 'CA' }, [pscustomobject]@{ name = 'CA2' }) })
$dep = @(
    [pscustomobject]@{ OBJECT_TYPE = 'MEASURE'; TABLE = 'Ventes'; OBJECT = 'CA'; REFERENCED_OBJECT_TYPE = 'COLUMN'; REFERENCED_TABLE = 'Ventes'; REFERENCED_OBJECT = 'Montant' },
    [pscustomobject]@{ OBJECT_TYPE = 'MEASURE'; TABLE = 'Ventes'; OBJECT = 'CA2'; REFERENCED_OBJECT_TYPE = 'MEASURE'; REFERENCED_TABLE = 'Ventes'; REFERENCED_OBJECT = 'CA' },
    [pscustomobject]@{ OBJECT_TYPE = 'ROWS_ALLOWED'; TABLE = 'Ventes'; OBJECT = 'Ventes'; REFERENCED_OBJECT_TYPE = 'COLUMN'; REFERENCED_TABLE = 'Ventes'; REFERENCED_OBJECT = 'Region' },
    [pscustomobject]@{ OBJECT_TYPE = 'ATTRIBUTE_HIERARCHY'; TABLE = 'Ventes'; OBJECT = 'Montant'; REFERENCED_OBJECT_TYPE = 'COLUMN'; REFERENCED_TABLE = 'Ventes'; REFERENCED_OBJECT = 'Montant' }
)
$ar = Get-AretesDependances $dep @{} $tablesSynth
$deps = @(Get-DependancesObjets $tablesSynth $ar.Aretes $ar.Source)
$attenduDep = @{ 'Montant' = 'Ventes[CA]'; 'CA' = 'Ventes[CA2]'; 'Region' = 'RLS sur Ventes'; 'CA2' = '' }
foreach ($k in $attenduDep.Keys) {
    $l = $deps | Where-Object { $_.Objet -eq $k } | Select-Object -First 1
    if (-not $l -or $l.Appelants -ne $attenduDep[$k]) { $errIA += "Dependances_Objets : Ventes[$k] appele par '$($l.Appelants)' au lieu de '$($attenduDep[$k])'" }
}
if ($ar.Source -ne 'DMV') { $errIA += "source des dependances : '$($ar.Source)' au lieu de DMV" }
if ($errIA.Count -gt 0) {
    foreach ($e in $errIA) { Write-Host "    ECHEC : $e" -ForegroundColor Red }
    $echec = $true
} else {
    Write-Host "    OK : poids memoire par colonne et dependances calcules comme attendu" -ForegroundColor Green
}

$fixtures = Get-ChildItem (Join-Path $PSScriptRoot "fixtures") -Directory -ErrorAction SilentlyContinue

if (-not $fixtures) {
    Write-Host "Aucune fixture. Utilise outils\Capture-Fixture.ps1 pour en creer une." -ForegroundColor DarkYellow
    if ($echec) { exit 1 }
    return
}

# Verifie Sources_Par_Table.csv (compare a attendu-sources.csv si present dans la
# fixture) et Schema_Relations.svg (XML valide, une ligne par relation, aucune
# virgule decimale). Renvoie la liste des erreurs, vide si tout est conforme.
function Test-SourcesEtSchema { param([string]$FixtureDir, [string]$Dossier)
    $err = @()
    $bim = Get-Content (Join-Path $FixtureDir "Model.bim") -Raw | ConvertFrom-Json
    $rels = @($bim.model.relationships)
    $csv = Join-Path $Dossier "Sources_Par_Table.csv"
    if (-not (Test-Path $csv)) { $err += "Sources_Par_Table.csv absent"; return $err }
    $att = Join-Path $FixtureDir "attendu-sources.csv"
    if (Test-Path $att) {
        $obt = @(Import-Csv $csv -Delimiter ';' -Encoding UTF8)
        $exp = @(Import-Csv $att -Delimiter ';' -Encoding UTF8)
        if ($obt.Count -ne $exp.Count) { $err += "Sources_Par_Table.csv : $($obt.Count) lignes, $($exp.Count) attendues" }
        foreach ($x in $exp) {
            $o = $obt | Where-Object { $_.Table -eq $x.Table } | Select-Object -First 1
            if (-not $o) { $err += "table absente : $($x.Table)"; continue }
            foreach ($c in 'Groupe', 'Nature', 'Objet', 'Mode', 'Chargement') {
                if ($o.$c -ne $x.$c) { $err += "$($x.Table).$c : '$($o.$c)' au lieu de '$($x.$c)'" }
            }
        }
    }
    $svg = Join-Path $Dossier "Schema_Relations.svg"
    if ($rels.Count -eq 0) {
        if (Test-Path $svg) { $err += "Schema_Relations.svg produit sans relation" }
        return $err
    }
    if (-not (Test-Path $svg)) { $err += "Schema_Relations.svg absent"; return $err }
    $texte = [System.IO.File]::ReadAllText($svg, [System.Text.Encoding]::UTF8)
    try { $null = [xml]$texte } catch { $err += "Schema_Relations.svg n'est pas du XML valide : $($_.Exception.Message)" }
    $nbLignes = ([regex]::Matches($texte, '<line ')).Count
    $attenduL = @($rels | Where-Object { $_.fromTable -ne $_.toTable }).Count
    if ($nbLignes -ne $attenduL) { $err += "Schema_Relations.svg : $nbLignes lignes, $attenduL relations" }
    if ($texte -match '(x|y)[12]="\d+,\d') { $err += "Schema_Relations.svg : virgule decimale dans une coordonnee" }
    return $err
}

foreach ($f in $fixtures) {
    Write-Host "`n=== $($f.Name) ===" -ForegroundColor Cyan
    $manif = Join-Path $f.FullName "manifeste.json"
    if (Test-Path $manif) {
        $m = Get-Content $manif -Raw | ConvertFrom-Json
        Write-Host "    produit : $($m.produit)   version : $($m.versionPBIDesktop)" -ForegroundColor DarkGray
    }

    $bimPath = Join-Path $f.FullName "Model.bim"
    if (-not (Test-Path $bimPath)) {
        # TODO : ajouter ici la comparaison a attendu.json (nb tables, colonnes,
        #        mesures, relations, pages, visuels) pour les fixtures qui n'ont
        #        pas de Model.bim exploitable (capture .pbix seule, etc.).
        Write-Host "    (pas de Model.bim -- aucune assertion definie)" -ForegroundColor DarkYellow
        continue
    }

    $sortie = Join-Path ([System.IO.Path]::GetTempPath()) "PBI_Test_$($f.Name)_$([guid]::NewGuid().ToString('N').Substring(0,8))"
    $repDir = Get-ChildItem $f.FullName -Directory -Filter "*.Report" -ErrorAction SilentlyContinue | Select-Object -First 1

    $params = @{
        BimPath       = $bimPath
        OutputFolder  = $sortie
        ReportName    = $f.Name
        SkipDmv       = $true
        SansOuverture = $true
        SansMenu      = $true
        FichierResultat = "$sortie.resultat.txt"
    }
    if ($repDir) { $params['PbipFolder'] = $f.FullName }

    & $scriptExport @params | Out-Null
    $codeExport = $LASTEXITCODE

    $dossierRapport = Join-Path $sortie $f.Name

    # Signal de succes lu par l'interface graphique : code 0 et dossier exact.
    $signale = if (Test-Path $params.FichierResultat) { [System.IO.File]::ReadAllText($params.FichierResultat).Trim() } else { $null }
    Remove-Item $params.FichierResultat -Force -ErrorAction SilentlyContinue
    if ($codeExport -ne 0 -or $signale -ne $dossierRapport) {
        Write-Host "    ECHEC : code $codeExport, dossier signale '$signale' au lieu de '$dossierRapport'" -ForegroundColor Red
        $echec = $true
    } else {
        Write-Host "    OK : code 0 et dossier de sortie signale" -ForegroundColor Green
    }
    # Fichiers prepares pour l'IA : toujours produits, une ligne par objet.
    $errIAf = @()
    $diagP = Join-Path $dossierRapport "Diagnostic_IA.md"
    if (-not (Test-Path $diagP)) { $errIAf += "Diagnostic_IA.md absent" }
    elseif ((Get-Content $diagP -Raw -Encoding UTF8) -notmatch '## Chiffres cles') { $errIAf += "Diagnostic_IA.md incomplet" }
    $netP = Join-Path $dossierRapport "Nettoyage_Objets.csv"
    if (-not (Test-Path $netP)) { $errIAf += "Nettoyage_Objets.csv absent" }
    else {
        $bimF = Get-Content $bimPath -Raw | ConvertFrom-Json
        $nbObjets = 0
        foreach ($t in @($bimF.model.tables)) { $nbObjets += @(@($t.columns) | Where-Object { $_ -and $_.type -ne 'rowNumber' }).Count + @(@($t.measures) | Where-Object { $_ }).Count }
        $nbLignes = @(Import-Csv $netP -Delimiter ';' -Encoding UTF8).Count
        if ($nbLignes -ne $nbObjets) { $errIAf += "Nettoyage_Objets.csv : $nbLignes lignes pour $nbObjets colonnes et mesures" }
    }
    # model.json : JSON valide, complet, sans l'indentation demesuree de
    # ConvertTo-Json (l'assistant IA cessait de lire un fichier de 500 000 car.).
    $mjP = Join-Path $dossierRapport "$($f.Name).model.json"
    try {
        $mjTxt = [System.IO.File]::ReadAllText($mjP)
        $mj = $mjTxt | ConvertFrom-Json
        $nbT = @((Get-Content $bimPath -Raw | ConvertFrom-Json).model.tables).Count
        if (@($mj.tables).Count -ne $nbT) { $errIAf += "model.json : $(@($mj.tables).Count) tables au lieu de $nbT" }
        $blancs = ([regex]::Matches($mjTxt, ' {2,}') | Measure-Object Length -Sum).Sum
        # Ancien format : ~50 % de blancs ; nouveau : ~15-20 % sur un petit modele.
        if ($blancs -gt $mjTxt.Length * 0.30) { $errIAf += "model.json : $([math]::Round(100 * $blancs / $mjTxt.Length))% d'espaces (indentation demesuree)" }
    } catch { $errIAf += "model.json illisible : $($_.Exception.Message)" }

    if ($errIAf.Count -gt 0) {
        foreach ($e in $errIAf) { Write-Host "    ECHEC : $e" -ForegroundColor Red }
        $echec = $true
    } else {
        Write-Host "    OK : Diagnostic_IA.md et Nettoyage_Objets.csv produits (un objet par ligne)" -ForegroundColor Green
    }

    $erreursSS = @(Test-SourcesEtSchema $f.FullName $dossierRapport)
    if ($erreursSS.Count -gt 0) {
        foreach ($e in $erreursSS) { Write-Host "    ECHEC : $e" -ForegroundColor Red }
        $echec = $true
    } else {
        Write-Host "    OK : Sources_Par_Table.csv et Schema_Relations.svg conformes" -ForegroundColor Green
    }

    $csvPath = Join-Path $dossierRapport "24_Champs_NonUtilises.csv"
    if (-not (Test-Path $csvPath)) {
        Write-Host "    (pas de couche rapport dans cette fixture -- 24_Champs_NonUtilises.csv non genere)" -ForegroundColor DarkYellow
        Remove-Item $sortie -Recurse -Force -ErrorAction SilentlyContinue
        continue
    }

    # Invariant : une colonne portant une relation (source ou cible) ne doit
    # jamais ressortir "Supprimable" -- la supprimer casserait le modele.
    # Bug corrige : les relations n'etaient pas des racines du graphe de
    # dependances de 24_Champs_NonUtilises.csv.
    $bimJson = Get-Content $bimPath -Raw | ConvertFrom-Json
    $colonnesRelation = New-Object System.Collections.Generic.HashSet[string]
    foreach ($r in @($bimJson.model.relationships)) {
        [void]$colonnesRelation.Add("$($r.fromTable)[$($r.fromColumn)]")
        [void]$colonnesRelation.Add("$($r.toTable)[$($r.toColumn)]")
    }

    $lignes = Import-Csv $csvPath -Delimiter ';'
    $casse = foreach ($l in $lignes) {
        $cle = "$($l.Table)[$($l.Objet)]"
        if ($colonnesRelation.Contains($cle) -and $l.Verdict -eq 'Supprimable') { $cle }
    }

    if ($casse) {
        Write-Host "    ECHEC : colonnes de relation classees Supprimable : $($casse -join ', ')" -ForegroundColor Red
        $echec = $true
    } else {
        Write-Host "    OK : aucune des $($colonnesRelation.Count) colonnes de relation n'est Supprimable" -ForegroundColor Green
    }

    Remove-Item $sortie -Recurse -Force -ErrorAction SilentlyContinue
}

if ($echec) {
    Write-Host "`nECHEC des tests." -ForegroundColor Red
    exit 1
}
Write-Host "`nTous les tests sont passes." -ForegroundColor Green
