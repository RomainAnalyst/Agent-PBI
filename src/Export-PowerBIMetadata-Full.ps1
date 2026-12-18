<#
.SYNOPSIS
    Export exhaustif des metadonnees d'un modele Power BI Desktop.

.DESCRIPTION
    Etape 1 : Tabular Editor 2 genere Model.bim (dump TMSL complet) -- seule etape
              qui depend de TE2, via l'option -B qui n'utilise aucune API C#.
    Etape 2 : le .bim est parse en PowerShell -> CSV thematiques.
    Etape 3 : DMV (dependances + statistiques VertiPaq), optionnel.

.PARAMETER BimPath
    Si fourni, l'etape 1 est sautee : les CSV sont regeneres depuis un .bim
    existant. Power BI Desktop n'a alors pas besoin d'etre ouvert.

.PARAMETER SansOuverture
    N'ouvre pas l'explorateur Windows sur le dossier de sortie a la fin.

.PARAMETER SansMenu
    N'affiche pas le menu interactif de choix de prompt a la fin (utilise pour
    les executions automatisees, ex. tests\Invoke-Tests.ps1).

.PARAMETER SansMasquage
    Desactive le masquage des donnees personnelles (e-mails, membres des roles
    RLS) et des secrets de connexion. A reserver a un usage strictement local :
    les exports ne doivent alors pas etre transmis a un assistant IA.

.PARAMETER FichierResultat
    Si fourni, le chemin complet du dossier de sortie y est ecrit (UTF-8 sans
    BOM) une fois l'export termine avec succes. Le fichier est supprime au
    demarrage : s'il n'existe pas a la fin, l'export a echoue. Utilise par
    l'interface graphique (src\ui_backend.py), qui ne doit jamais deviner le
    dossier produit.

.NOTES
    Code de retour : 0 si l'export est complet (Resume.md ecrit), 1 sinon.

.EXEMPLES
    powershell -ExecutionPolicy Bypass -File .\Export-PowerBIMetadata-Full.ps1
    powershell -ExecutionPolicy Bypass -File .\Export-PowerBIMetadata-Full.ps1 -BimPath "C:\...\Model.bim"
#>

param(
    [string]$OutputFolder      = (Join-Path $env:USERPROFILE "Documents\PowerBI_Metadata"),
    [string]$TabularEditorPath = "",
    [string]$BimPath           = "",
    [string]$ReportName        = "",
    [string]$PbixPath          = "",
    [string]$PbipFolder        = "",
    [switch]$SkipReport,
    [switch]$SkipDmv,
    [switch]$SansOuverture,
    [switch]$SansMenu,
    [switch]$SansMasquage,
    [string]$FichierResultat   = ""
)

# Un fichier resultat laisse par un run precedent ne doit jamais faire croire
# a un succes : il n'est recree qu'a la toute fin d'un export reussi.
if ($FichierResultat -and (Test-Path $FichierResultat)) { Remove-Item $FichierResultat -Force }

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$port = $null; $database = $null; $conn = $null; $calcDep = $null; $storageTables = $null
$segments = $null; $colonnesStockage = $null; $card = $null; $cleanVol = $null   # DMV reutilisees par l'etape 5
$asCtx = $null       # contexte de requete Analysis Services (ADOMD ou ADODB)
$ProduitPBI = ""     # "Power BI Desktop" ou "Power BI Desktop for Report Server"
$script:AsResolveDir        = $null    # dossier de recherche courant du gestionnaire AssemblyResolve
$script:AsResolverRegistered = $false  # n'enregistrer le gestionnaire qu'une fois, meme si Open-AsContext est appelee plusieurs fois

# ------------------------------------------------------------------
# Acces aux DMV. Deux backends, essayes dans cet ordre :
#   1. ADOMD.NET, dont la DLL est livree avec Power BI Desktop -- ne
#      necessite aucun provider OLE DB enregistre sur le poste ;
#   2. ADODB + provider MSOLAP, si ADOMD est introuvable.
# ------------------------------------------------------------------
# Deroule la chaine InnerException et, quand elle existe, la propriete
# LoaderExceptions (cas de ReflectionTypeLoadException, leve par Add-Type
# quand l'assembly chargee reference un type dont une dependance manque ou ne
# correspond pas -- le message .NET de premier niveau se contente de renvoyer
# vers cette propriete sans la detailler, d'ou ce deroulage explicite).
function Get-ErrDetail { param($Ex)
    $msgs = New-Object System.Collections.Generic.List[string]
    $cur = $Ex
    while ($cur) {
        $msgs.Add($cur.Message)
        $le = $cur.PSObject.Properties['LoaderExceptions']
        if ($le -and $le.Value) {
            foreach ($sub in $le.Value) { $msgs.Add("LoaderException : $($sub.Message)") }
        }
        $cur = $cur.InnerException
    }
    return ($msgs -join ' <- ')
}

# ADOMD.NET reference des assemblies satellites (ex. Microsoft.Identity.Client,
# alias MSAL) que le probing .NET standard ne trouve pas quand elles sont a
# cote de la DLL ADOMD plutot que dans le GAC ou le dossier de l'executable
# hote. VERIFIE : cas constate sur poste d'entreprise (Add-Type sur l'ADOMD echoue
# avec une ReflectionTypeLoadException faute de resoudre MSAL 4.65.0.0, alors
# que Microsoft.Identity.Client.dll est bien present dans le meme dossier).
# Ce gestionnaire la fournit en la cherchant dans $script:AsResolveDir (mis a
# jour avant chaque tentative de chargement d'une DLL ADOMD).
#
# N'utilise que des appels .NET statiques (pas de cmdlet) : le gestionnaire
# est invoque par le CLR de facon synchrone pendant Add-Type/AdomdConnection,
# et rien ne garantit qu'une cmdlet (Get-ChildItem, Test-Path, New-Object) s'y
# comporte normalement dans ce contexte -- non teste, aucun poste avec ADOMD
# disponible sur ce depot pour le confirmer, d'ou ce choix prudent.
function Register-AsResolveHandler {
    if ($script:AsResolverRegistered) { return }
    $handler = [System.ResolveEventHandler] {
        param($resolveSender, $resolveArgs)
        try {
            $nom = ([System.Reflection.AssemblyName]::new($resolveArgs.Name)).Name
        } catch { return $null }
        $dir = $script:AsResolveDir
        if (-not $dir -or -not [System.IO.Directory]::Exists($dir)) { return $null }
        $candidats = [System.IO.Directory]::GetFiles($dir, "$nom.dll", [System.IO.SearchOption]::AllDirectories)
        if ($candidats.Count -eq 0) { return $null }
        try {
            # LoadFrom tolere un numero de version different de celui demande --
            # ADOMD s'en contente generalement (cas MSAL constate sur poste d'entreprise).
            $asm = [System.Reflection.Assembly]::LoadFrom($candidats[0])
            # PIEGE PS : "if ($script:AsDiag)" sur une List[string] VIDE vaut
            # $false (verite d'une collection = son Count, pas sa nullite) --
            # VERIFIE (le tout premier message journalise depuis le gestionnaire
            # disparaissait silencieusement). D'ou le test explicite sur $null.
            if ($null -ne $script:AsDiag) { [void]$script:AsDiag.Add("AssemblyResolve : $nom -> $($candidats[0]) (version $($asm.GetName().Version))") }
            return $asm
        } catch {
            if ($null -ne $script:AsDiag) { [void]$script:AsDiag.Add("AssemblyResolve : $nom trouve ($($candidats[0])) mais LoadFrom en echec -- $($_.Exception.Message)") }
            return $null
        }
    }
    [System.AppDomain]::CurrentDomain.add_AssemblyResolve($handler)
    $script:AsResolverRegistered = $true
}

function Open-AsContext { param([string]$Port)

    # $script:AsDiag journalise chaque chemin/provider essaye et pourquoi il a
    # echoue, pour diagnostiquer un poste (ex. poste d'entreprise) ou aucun backend ne
    # repond alors que le correctif ADOMD fonctionne sur un autre poste (Store).
    # NON TESTE sur poste Report Server : dossier d'installation issu de la
    # documentation Microsoft, aucun poste disponible pour le confirmer.
    $script:AsDiag = New-Object System.Collections.Generic.List[string]
    $dirs    = New-Object System.Collections.Generic.List[string]
    $dirsVus = New-Object System.Collections.Generic.HashSet[string]   # eviter les doublons (ex. process en cours + chemin fixe identiques)
    function Add-Dir { param([string]$D)
        if (-not $D) { return }
        if ($dirsVus.Add($D.ToLowerInvariant())) { $dirs.Add($D) }
    }

    # Source la plus fiable, valable pour les 3 variantes (classique, Report
    # Server, Microsoft Store) : le dossier d'ou tourne reellement le process.
    # Utile en particulier pour la variante Store, dont le dossier
    # WindowsApps\Microsoft.MicrosoftPowerBIDesktop_<version> n'est PAS
    # enumerable par un utilisateur standard (Acces refuse constate),
    # donc injoignable par un motif avec caractere generique. VERIFIE.
    $running = Get-Process msmdsrv, PBIDesktop -ErrorAction SilentlyContinue |
               Where-Object { $_.Path } | Select-Object -First 1
    if ($running) {
        Add-Dir (Split-Path $running.Path -Parent)
        $script:AsDiag.Add("Process en cours detecte : $($running.Path)")
    } else {
        $script:AsDiag.Add("Aucun process msmdsrv/PBIDesktop avec chemin accessible (tourne peut-etre sous un autre compte, ou n'est pas lance).")
    }

    foreach ($d in @(
        "$env:ProgramFiles\Microsoft Power BI Desktop\bin",
        "${env:ProgramFiles(x86)}\Microsoft Power BI Desktop\bin",
        "$env:ProgramFiles\Microsoft Power BI Desktop RS\bin",
        "${env:ProgramFiles(x86)}\Microsoft Power BI Desktop RS\bin",
        "$env:ProgramFiles\Microsoft.NET\ADOMD.NET",
        "${env:ProgramFiles(x86)}\Microsoft.NET\ADOMD.NET"
    )) {
        if (-not $d) { continue }
        if (Test-Path $d) { Add-Dir $d } else { $script:AsDiag.Add("Dossier candidat absent : $d") }
    }

    # Secours best-effort : fonctionne seulement si la GPO du poste autorise
    # l'enumeration de WindowsApps (pas le cas constate ici). NON TESTE comme
    # source effective -- $running ci-dessus suffit deja quand Power BI tourne.
    try {
        $trouves = @(Get-ChildItem "$env:ProgramFiles\WindowsApps" -Directory -Filter "Microsoft.MicrosoftPowerBIDesktop_*" -ErrorAction Stop)
        if ($trouves.Count -eq 0) { $script:AsDiag.Add("WindowsApps enumerable mais aucun dossier Microsoft.MicrosoftPowerBIDesktop_* trouve.") }
        foreach ($it in $trouves) {
            $b = Join-Path $it.FullName "bin"
            if (Test-Path $b) { Add-Dir $b } else { $script:AsDiag.Add("WindowsApps : $b absent") }
        }
    } catch {
        $script:AsDiag.Add("WindowsApps non enumerable (GPO ou acces refuse) : $(Get-ErrDetail $_.Exception)")
    }

    Register-AsResolveHandler

    foreach ($d in $dirs) {
        # Le nom du fichier a change selon les versions : "Microsoft.PowerBI.AdomdClient.dll"
        # dans les builds recentes (dont la variante Microsoft Store), au lieu de
        # "Microsoft.AnalysisServices.AdomdClient.dll". Le namespace des types .NET a
        # l'interieur, lui, reste "Microsoft.AnalysisServices.AdomdClient.*" dans les
        # deux cas -- VERIFIE par inspection de l'assembly. On cherche donc les deux noms.
        $dll = Get-ChildItem $d -Include "Microsoft.AnalysisServices.AdomdClient.dll", "Microsoft.PowerBI.AdomdClient.dll" -Recurse -ErrorAction SilentlyContinue |
               Sort-Object { $_.VersionInfo.FileVersion } -Descending | Select-Object -First 1
        if (-not $dll) {
            $script:AsDiag.Add("$d : ni Microsoft.AnalysisServices.AdomdClient.dll ni Microsoft.PowerBI.AdomdClient.dll")
            continue
        }
        $dllDir = Split-Path $dll.FullName -Parent

        # MSAL (Microsoft.Identity.Client) : dependance d'ADOMD non resolue par
        # le probing standard sur certains postes d'entreprise alors qu'elle est
        # bien presente a cote de l'ADOMD. Journalise sa version pour comparer
        # a celle demandee au chargement (visible dans le message d'echec).
        $msal = Get-ChildItem $dllDir -Filter "Microsoft.Identity.Client.dll" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($msal) {
            $verAssembly = try { [System.Reflection.AssemblyName]::GetAssemblyName($msal.FullName).Version } catch { "?" }
            $script:AsDiag.Add("Microsoft.Identity.Client.dll trouve : $($msal.FullName) (assembly $verAssembly, fichier $($msal.VersionInfo.FileVersion))")
        } else {
            $script:AsDiag.Add("Microsoft.Identity.Client.dll absent de $dllDir")
        }

        # Dossier fourni au gestionnaire AssemblyResolve pour cette tentative :
        # celui de la DLL ADOMD en cours de chargement, et ses sous-dossiers.
        $script:AsResolveDir = $dllDir
        try {
            Add-Type -Path $dll.FullName -ErrorAction Stop
            $cn = New-Object Microsoft.AnalysisServices.AdomdClient.AdomdConnection("Data Source=localhost:$Port;")
            $cn.Open()
            $script:AsDiag.Add("OK : $($dll.FullName) (version $($dll.VersionInfo.FileVersion))")
            return @{ Mode = 'adomd'; Conn = $cn; Info = "ADOMD.NET ($($dll.FullName))" }
        } catch {
            $script:AsDiag.Add("$($dll.FullName) (version $($dll.VersionInfo.FileVersion)) : chargement ou connexion en echec -- $(Get-ErrDetail $_.Exception)")
        }
    }

    foreach ($prov in @("MSOLAP", "MSOLAP.8", "MSOLAP.7")) {
        try {
            $c = New-Object -ComObject ADODB.Connection
            $c.Open("Provider=$prov;Data Source=localhost:$Port;")
            $script:AsDiag.Add("OK : ADODB/$prov")
            return @{ Mode = 'adodb'; Conn = $c; Info = "ADODB/$prov" }
        } catch {
            $script:AsDiag.Add("Provider $prov : echec -- $(Get-ErrDetail $_.Exception)")
        }
    }
    return $null
}

function Invoke-AsQuery { param($Ctx, [string]$Query)
    $rows = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Ctx) { return $rows }
    if ($Ctx.Mode -eq 'adomd') {
        $cmd = $Ctx.Conn.CreateCommand()
        $cmd.CommandText = $Query
        $rdr = $cmd.ExecuteReader()
        try {
            while ($rdr.Read()) {
                $h = [ordered]@{}
                for ($i = 0; $i -lt $rdr.FieldCount; $i++) {
                    $v = $rdr.GetValue($i)
                    $h[$rdr.GetName($i)] = $(if ($v -is [System.DBNull]) { $null } else { $v })
                }
                $rows.Add([pscustomobject]$h)
            }
        } finally { $rdr.Close() }
    } else {
        $rs = $Ctx.Conn.Execute($Query)
        $n = $rs.Fields.Count
        $names = @(); for ($i = 0; $i -lt $n; $i++) { $names += $rs.Fields.Item($i).Name }
        while (-not $rs.EOF) {
            $h = [ordered]@{}
            for ($i = 0; $i -lt $n; $i++) { $h[$names[$i]] = $rs.Fields.Item($i).Value }
            $rows.Add([pscustomobject]$h); $rs.MoveNext()
        }
        $rs.Close()
    }
    return $rows
}

function Close-AsContext { param($Ctx)
    if ($null -eq $Ctx) { return }
    try { $Ctx.Conn.Close() } catch { }
}

# ==================================================================
# Masquage des donnees personnelles et des secrets (actif par defaut)
# ==================================================================
# Les exports sont faits pour etre transmis a un assistant IA : ils ne
# doivent contenir ni adresse e-mail, ni compte de membre RLS, ni mot de
# passe de chaine de connexion. Le masquage est applique au texte du .bim
# avant analyse (donc a tous les CSV et JSON qui en derivent), puis a
# chaque fichier texte produit (couche rapport, DMV). Un meme identifiant
# recoit toujours le meme pseudonyme dans tous les fichiers d'un export :
# le lien entre un membre RLS et un filtre DAX qui le cite est conserve.
# Desactivable par -SansMasquage, pour un usage strictement local.
$script:Pseudos = @{}
$script:SuffixePseudo = '@masque.invalid'   # domaine reserve (RFC 2606)
$script:RegexEmail  = New-Object System.Text.RegularExpressions.Regex('(?i)\b[a-z0-9._%+\-]+@[a-z0-9\-]+(?:\.[a-z0-9\-]+)*\.[a-z]{2,}\b')
$script:RegexMembre = New-Object System.Text.RegularExpressions.Regex('("memberName"\s*:\s*")((?:[^"\\]|\\.)*)(")')
$script:RegexIdMembre = New-Object System.Text.RegularExpressions.Regex('("memberId"\s*:\s*")((?:[^"\\]|\\.)*)(")')
$script:RegexSecret = New-Object System.Text.RegularExpressions.Regex('(?i)(?<=^|[;"''\s])(password|pwd|user id|userid|uid|accountkey|sharedaccesssignature)(\s*=\s*)[^;"''\\\r\n]*')   # sans "\" : dans le JSON, il echappe le guillemet de fin

function Get-Pseudonyme { param([string]$Valeur)
    if ($Valeur.EndsWith($script:SuffixePseudo)) { return $Valeur }
    $cle = $Valeur.ToLowerInvariant()
    if (-not $script:Pseudos.ContainsKey($cle)) {
        $script:Pseudos[$cle] = "utilisateur_$($script:Pseudos.Count + 1)$($script:SuffixePseudo)"
    }
    return $script:Pseudos[$cle]
}

function Protect-Texte { param([string]$Texte)
    if (-not $Texte) { return $Texte }
    # 1. Membres des roles RLS, quel que soit leur format (e-mail, DOMAINE\compte).
    $Texte = $script:RegexMembre.Replace($Texte, [System.Text.RegularExpressions.MatchEvaluator] {
        param($m) $m.Groups[1].Value + (Get-Pseudonyme $m.Groups[2].Value) + $m.Groups[3].Value })
    $Texte = $script:RegexIdMembre.Replace($Texte, '$1***$3')
    # 2. Adresses e-mail partout ailleurs (filtres DAX, descriptions, Power Query, rapport).
    $Texte = $script:RegexEmail.Replace($Texte, [System.Text.RegularExpressions.MatchEvaluator] {
        param($m) Get-Pseudonyme $m.Value })
    # 3. Identifiants et mots de passe des chaines de connexion.
    $Texte = $script:RegexSecret.Replace($Texte, '$1$2***')
    return $Texte
}

# Reecrit un fichier produit avec son contenu masque, en conservant son
# encodage (BOM UTF-8 present ou non : Excel en a besoin pour les CSV).
function Protect-Fichier { param([string]$Chemin)
    $octets = [System.IO.File]::ReadAllBytes($Chemin)
    $bom = ($octets.Length -ge 3 -and $octets[0] -eq 0xEF -and $octets[1] -eq 0xBB -and $octets[2] -eq 0xBF)
    $texte = [System.Text.Encoding]::UTF8.GetString($octets, $(if ($bom) { 3 } else { 0 }), $octets.Length - $(if ($bom) { 3 } else { 0 }))
    $masque = Protect-Texte $texte
    if ($masque -cne $texte) {
        [System.IO.File]::WriteAllText($Chemin, $masque, (New-Object System.Text.UTF8Encoding($bom)))
    }
}

# ==================================================================
# Nom du rapport : titre de la fenetre Power BI Desktop
# ==================================================================
function Get-SafeName {
    param([string]$n)
    if (-not $n) { return "Modele" }
    foreach ($ch in [System.IO.Path]::GetInvalidFileNameChars()) { $n = $n.Replace($ch, '_') }
    $n = ($n -replace '\s+', ' ').Trim(' ', '.', '_')
    if (-not $n) { return "Modele" }
    return $n
}

# Cherche un .pbix portant le nom du rapport dans les dossiers usuels. Sert
# quand Power BI a ete ouvert depuis l'application (Fichier > Ouvrir) : le
# chemin n'est alors ni dans la ligne de commande, ni dans les fichiers
# recents. Le nom est exige (jamais de devinette). Renvoie "" si rien.
function Find-PbixParNom {
    param([string]$Nom)
    $racines = New-Object System.Collections.Generic.List[string]
    foreach ($r in @([Environment]::GetFolderPath('MyDocuments'), [Environment]::GetFolderPath('Desktop'),
                     (Join-Path $env:USERPROFILE 'Downloads'), $env:OneDrive, $env:OneDriveCommercial, $env:OneDriveConsumer)) {
        if ($r -and (Test-Path $r) -and -not $racines.Contains($r)) { $racines.Add($r) }
    }
    # Tous les dossiers de premier niveau du profil (OneDrive - <societe>,
    # dossiers perso comme "Power BI Dashboard"...), sauf AppData : bruyant,
    # lent, et jamais un emplacement de rapport.
    foreach ($d in @(Get-ChildItem $env:USERPROFILE -Directory -ErrorAction SilentlyContinue |
                     Where-Object { $_.Name -ne 'AppData' -and $_.Name -ne 'PowerBI_Metadata' })) {
        if (-not $racines.Contains($d.FullName)) { $racines.Add($d.FullName) }
    }
    $trouves = @()
    # Fichiers a la racine du profil (sans descendre).
    $trouves += @(Get-ChildItem $env:USERPROFILE -Filter '*.pbix' -File -ErrorAction SilentlyContinue |
                  Where-Object { (Get-SafeName ([System.IO.Path]::GetFileNameWithoutExtension($_.Name))) -eq $Nom })
    foreach ($r in $racines) {
        $trouves += @(Get-ChildItem $r -Filter '*.pbix' -Recurse -Depth 4 -File -ErrorAction SilentlyContinue |
                      Where-Object { (Get-SafeName ([System.IO.Path]::GetFileNameWithoutExtension($_.Name))) -eq $Nom })
    }
    if ($trouves.Count -eq 0) { return "" }
    $trouves = @($trouves | Sort-Object LastWriteTime -Descending)
    if ($trouves.Count -gt 1) {
        Write-Host "   $($trouves.Count) fichiers portent ce nom, le plus recent est retenu :" -ForegroundColor DarkYellow
        foreach ($t in $trouves) { Write-Host "     $($t.FullName)  ($($t.LastWriteTime))" -ForegroundColor DarkYellow }
    }
    return $trouves[0].FullName
}

# Construction des prompts (Get-PromptsDisponibles, New-TextePrompt...) :
# source unique partagee avec l'interface graphique (src\Get-Prompt.ps1).
. (Join-Path $PSScriptRoot 'Prompts.ps1')

# Menu console : affiche la liste des prompts et copie dans le presse-papier
# celui choisi (texte construit par New-TextePrompt, src\Prompts.ps1).
function Show-MenuPrompts {
    param($Prompts, [string]$OutputFolder, [string]$RepoRoot)
    if (-not $Prompts -or $Prompts.Count -eq 0) {
        Write-Host "`n(Bibliotheque de prompts introuvable sous docs\prompts -- etape ignoree.)" -ForegroundColor DarkYellow
        return
    }
    Write-Host "`n=== Choix d'un prompt a coller dans l'assistant IA ===" -ForegroundColor Cyan
    foreach ($p in $Prompts) {
        Write-Host ("  {0,2}. {1}" -f $p.Numero, $p.TitreConsole) -ForegroundColor White
        Write-Host ("      Fichiers : {0}" -f $p.FichiersConsole) -ForegroundColor DarkGray
        $manq = @(Get-CsvManquants $p.Fichiers $OutputFolder)
        if ($manq.Count -gt 0) {
            Write-Host ("      ATTENTION, absents de cet export : {0}" -f ($manq -join ', ')) -ForegroundColor DarkYellow
        }
    }
    Write-Host "   0. Quitter sans copier" -ForegroundColor DarkGray

    while ($true) {
        $choix = Read-Host "`nNumero du prompt (0 pour quitter)"
        if (-not $choix -or $choix.Trim() -eq '0') { break }
        $p = @($Prompts | Where-Object { "$($_.Numero)" -eq $choix.Trim() })
        if ($p.Count -ne 1) { Write-Host "Choix invalide." -ForegroundColor Red; continue }

        try {
            $contenu = New-TextePrompt $p[0] $OutputFolder $RepoRoot
        } catch {
            Write-Host "ERREUR : $($_.Exception.Message) Rien n'a ete copie." -ForegroundColor Red
            continue
        }

        try {
            Set-Clipboard -Value $contenu
            Write-Host "Prompt '$($p[0].TitreConsole)' copie dans le presse-papier." -ForegroundColor Green
        } catch {
            $secours = Join-Path $OutputFolder "Prompt_Choisi.txt"
            [System.IO.File]::WriteAllText($secours, $contenu, (New-Object System.Text.UTF8Encoding($false)))
            Write-Host "Presse-papier indisponible. Prompt ecrit dans $secours" -ForegroundColor DarkYellow
        }

        $encore = Read-Host "Choisir un autre prompt ? (o/N)"
        if ($encore -notmatch '^[oOyY]') { break }
    }
}

if (-not $ReportName) {
    if ($BimPath) {
        $ReportName = [System.IO.Path]::GetFileNameWithoutExtension($BimPath)
    } else {
        $wins = @(Get-Process PBIDesktop -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle })
        if ($wins.Count -gt 1) {
            Write-Host "ATTENTION : plusieurs fenetres Power BI Desktop ouvertes, la premiere est utilisee." -ForegroundColor DarkYellow
        }
        if ($wins.Count -ge 1) {
            # "*MonRapport - Power BI Desktop"  ->  "MonRapport"
            # Report Server ajoute la version : "MonRapport - Power BI Desktop (janvier 2025)"
            $ReportName = $wins[0].MainWindowTitle -replace '^\s*\*', '' -replace '\s*[-\u2013]\s*Power BI Desktop[^-\u2013]*$', ''
        }
    }
}
$ReportName   = Get-SafeName $ReportName
$OutputFolder = Join-Path $OutputFolder $ReportName
if (-not (Test-Path $OutputFolder)) { New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null }
Write-Host "-> Rapport : $ReportName" -ForegroundColor Green

# --- Purge des fichiers d'un export precedent ----------------------
# Le dossier de sortie est reutilise d'un export a l'autre. Un fichier que
# cet export ne regenere pas (DMV indisponibles, couche rapport absente,
# section supprimee du modele) resterait sinon en place : Resume.md le
# listerait et l'IA analyserait des donnees perimees, melangees aux
# nouvelles. Seuls les fichiers que ce script produit sont supprimes (liste
# explicite, aucun motif generique). Le .bim n'est supprime que s'il doit
# etre regenere par Tabular Editor : un -BimPath fourni est toujours garde,
# et un echec de Tabular Editor ne peut plus laisser analyser l'ancien .bim.
$FichiersProduits = @(
    '00_Modele.csv', '01_Tables.csv', '02_Colonnes.csv', '03_Mesures.csv',
    '04_Partitions_PowerQuery.csv', '05_Relations.csv', '06_Hierarchies.csv',
    '07_GroupesDeCalcul.csv', '08_ExpressionsPartagees.csv', '09_Roles_RLS.csv',
    '10_Perspectives.csv', '11_Traductions.csv', '12_SourcesDonnees.csv',
    '13_Annotations.csv', '14_QueryGroups.csv',
    '20_Pages.csv', '21_Visuels.csv', '22_Champs_Visuels.csv', '23_Filtres.csv',
    '24_Champs_NonUtilises.csv',
    'DMV_Dependances.csv', 'DMV_Tables_NbLignes.csv', 'DMV_Colonnes_Memoire.csv',
    'DMV_Colonnes_Cardinalite.csv',
    'Sources_Par_Table.csv', 'Schema_Relations.svg', 'Volumetrie_Propre.csv',
    'Nettoyage_Objets.csv', 'Dependances_Objets.csv', 'Diagnostic_IA.md',
    "$ReportName.model.json", "$ReportName.report.json",
    'Resume.md', 'Prompt_Choisi.txt'
)
$BimFourni = [bool]$BimPath
if (-not $BimPath) { $FichiersProduits += "$ReportName.bim" }
$verrouilles = @()
foreach ($nomFichier in $FichiersProduits) {
    $cible = Join-Path $OutputFolder $nomFichier
    if (-not (Test-Path -LiteralPath $cible)) { continue }
    # Un -BimPath qui pointerait dans le dossier de sortie n'est jamais touche.
    if ($BimPath -and ([System.IO.Path]::GetFullPath($cible) -eq [System.IO.Path]::GetFullPath($BimPath))) { continue }
    try { Remove-Item -LiteralPath $cible -Force -ErrorAction Stop }
    catch { $verrouilles += $nomFichier }
}
if ($verrouilles.Count -gt 0) {
    Write-Host "ERREUR : fichiers d'un export precedent impossibles a remplacer (ouverts dans Excel ou un autre programme ?) :" -ForegroundColor Red
    foreach ($v in $verrouilles) { Write-Host "   $v" -ForegroundColor Red }
    Write-Host "Fermez-les puis relancez l'export." -ForegroundColor Red
    exit 1
}

# ==================================================================
# ETAPE 1 : generation du Model.bim via Tabular Editor 2
# ==================================================================
if (-not $BimPath) {

    # --- 1a. Localisation de TabularEditor.exe ---
    if (-not $TabularEditorPath) {
        if ($env:TABULAR_EDITOR_PATH -and (Test-Path $env:TABULAR_EDITOR_PATH)) {
            $TabularEditorPath = $env:TABULAR_EDITOR_PATH
        }
        if (-not $TabularEditorPath) {
            $RepoRoot = Split-Path $PSScriptRoot -Parent
            $candidates = @(
                (Join-Path $RepoRoot "TabularEditor\TabularEditor.exe"),
                (Join-Path $PSScriptRoot "TabularEditor\TabularEditor.exe"),
                (Join-Path $PSScriptRoot "TabularEditor.exe"),
                "C:\Program Files (x86)\Tabular Editor\TabularEditor.exe",
                "C:\Program Files\Tabular Editor\TabularEditor.exe",
                (Join-Path $env:LOCALAPPDATA "Programs\Tabular Editor\TabularEditor.exe"),
                (Join-Path $env:USERPROFILE "TabularEditor\TabularEditor.exe"),
                (Join-Path $env:USERPROFILE "Downloads\TabularEditor\TabularEditor.exe")
            )
            $TabularEditorPath = $candidates | Where-Object { Test-Path $_ } | Select-Object -First 1
        }
        if (-not $TabularEditorPath) {
            $cmd = Get-Command "TabularEditor.exe" -ErrorAction SilentlyContinue
            if ($cmd) { $TabularEditorPath = $cmd.Source }
        }
    }
    if (-not $TabularEditorPath -or -not (Test-Path $TabularEditorPath)) {
        Write-Host "ERREUR : TabularEditor.exe introuvable. Utilise -TabularEditorPath." -ForegroundColor Red
        exit 1
    }
    Write-Host "-> Tabular Editor : $TabularEditorPath" -ForegroundColor Green

    # Version portable extraite d'un zip : lever le Mark-of-the-Web
    try {
        Get-ChildItem (Split-Path $TabularEditorPath -Parent) -Recurse -File -ErrorAction SilentlyContinue |
            Unblock-File -ErrorAction SilentlyContinue
    } catch { }

    # --- 1b. Port de l'instance Analysis Services locale ---
    # Le dossier de travail differe selon le produit. Les deux sont balayes ;
    # celui dont le fichier de port est le plus recent determine le produit
    # detecte. NON TESTE : le chemin Report Server vient de la documentation
    # Microsoft (dossier local "Power BI Desktop SSRS"), aucun poste Report
    # Server n'etait disponible pour le confirmer sur ce depot.
    $wsRoots = [ordered]@{
        'Power BI Desktop'                    = Join-Path $env:LOCALAPPDATA "Microsoft\Power BI Desktop\AnalysisServicesWorkspaces"
        'Power BI Desktop for Report Server'  = Join-Path $env:LOCALAPPDATA "Microsoft\Power BI Desktop SSRS\AnalysisServicesWorkspaces"
    }
    $portFile = $null
    foreach ($kv in $wsRoots.GetEnumerator()) {
        if (-not (Test-Path $kv.Value)) { continue }
        $pf = Get-ChildItem -Path $kv.Value -Filter "msmdsrv.port.txt" -Recurse -ErrorAction SilentlyContinue |
              Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($pf -and (-not $portFile -or $pf.LastWriteTime -gt $portFile.LastWriteTime)) {
            $portFile   = $pf
            $ProduitPBI = $kv.Key
        }
    }
    if ($portFile) { $port = ((Get-Content $portFile.FullName -Raw) -replace '\D','') }
    if (-not $port) {
        $pbi = Get-Process msmdsrv -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pbi) {
            $line = netstat -ano | Where-Object { $_ -match "LISTENING\s+$($pbi.Id)\s*$" } | Select-Object -First 1
            if ($line -and $line -match '127\.0\.0\.1:(\d+)') { $port = $Matches[1] }
        }
        if ($port) {
            # Variante Microsoft Store : le dossier de travail est versionne
            # (WindowsApps\Microsoft.MicrosoftPowerBIDesktop_<version>\bin) et
            # n'apparait donc pas dans $wsRoots ci-dessus. VERIFIE sur poste Store.
            $ProduitPBI = if ($pbi.Path -match '\\WindowsApps\\Microsoft\.MicrosoftPowerBIDesktop_') {
                'Power BI Desktop (Microsoft Store)'
            } else {
                "Indetermine (detecte via processus msmdsrv)"
            }
        }
    }
    if (-not $port) {
        Write-Host "ERREUR : Power BI Desktop n'est pas ouvert (ou port introuvable)." -ForegroundColor Red
        exit 1
    }
    Write-Host "-> Port detecte : $port" -ForegroundColor Green
    Write-Host "-> Produit detecte : $ProduitPBI" -ForegroundColor Green

    # --- 1c. Nom de la base ---
    $asCtx = Open-AsContext $port
    if ($asCtx) {
        Write-Host "-> Acces aux DMV : $($asCtx.Info)" -ForegroundColor DarkGray
        try {
            $r = Invoke-AsQuery $asCtx 'SELECT [CATALOG_NAME] FROM $SYSTEM.DBSCHEMA_CATALOGS'
            if (@($r).Count -gt 0) { $database = $r[0].CATALOG_NAME }
        } catch { }
    }
    if (-not $database -and $portFile) {
        $dbDir = Get-ChildItem (Split-Path $portFile.FullName -Parent) -Directory -Filter "*.db" -ErrorAction SilentlyContinue |
                 Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($dbDir) { $database = $dbDir.Name -replace '\.\d+\.db$','' }
    }
    if (-not $database) {
        Write-Host "ERREUR : impossible de determiner le nom de la base." -ForegroundColor Red
        exit 1
    }
    Write-Host "-> Base detectee : $database" -ForegroundColor Green

    # --- 1d. Dump TMSL ---
    $BimPath = Join-Path $OutputFolder "$ReportName.bim"
    Write-Host "-> Generation de $ReportName.bim..." -ForegroundColor Cyan
    & $TabularEditorPath "localhost:$port" "$database" -B "$BimPath" 2>&1 | ForEach-Object { Write-Host "   $_" -ForegroundColor DarkGray }
    if (-not (Test-Path $BimPath)) {
        Write-Host "ERREUR : fichier .bim non genere." -ForegroundColor Red
        exit 1
    }
}

if (-not (Test-Path $BimPath)) {
    Write-Host "ERREUR : fichier .bim introuvable ($BimPath)" -ForegroundColor Red
    exit 1
}

# ==================================================================
# ETAPE 2 : parsing du .bim -> CSV
# ==================================================================
Write-Host "-> Analyse du fichier .bim..." -ForegroundColor Cyan

$json = [System.IO.File]::ReadAllText($BimPath, [System.Text.Encoding]::UTF8) -replace '^\uFEFF',''
if (-not $SansMasquage) {
    $json = Protect-Texte $json
    # Le .bim genere par Tabular Editor est reecrit masque ; un -BimPath
    # fourni par l'utilisateur n'est jamais modifie.
    if (-not $BimFourni) { [System.IO.File]::WriteAllText($BimPath, $json, (New-Object System.Text.UTF8Encoding($false))) }
}

# JavaScriptSerializer rend des Dictionary<string,object> : on les reconvertit en
# PSCustomObject pour homogeneiser avec la sortie de ConvertFrom-Json.
function ConvertTo-PsTree { param($o)
    if ($o -is [System.Collections.IDictionary]) {
        $h = [ordered]@{}
        foreach ($k in $o.Keys) { $h[[string]$k] = ConvertTo-PsTree $o[$k] }
        return [pscustomobject]$h
    }
    if ($o -isnot [string] -and $o -is [System.Collections.IEnumerable]) {
        return @(foreach ($i in $o) { ConvertTo-PsTree $i })
    }
    return $o
}

$bim = $null
try {
    # ConvertFrom-Json (PS 5.1) plafonne a ~2 Mo : echoue sur les gros modeles.
    $bim = $json | ConvertFrom-Json -ErrorAction Stop
} catch {
    Write-Host "   (modele volumineux : bascule sur le parseur etendu)" -ForegroundColor DarkGray
    Add-Type -AssemblyName System.Web.Extensions
    $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $ser.MaxJsonLength   = [int]::MaxValue
    $ser.RecursionLimit  = 1000
    $bim = ConvertTo-PsTree $ser.DeserializeObject($json)
}
if ($null -eq $bim) {
    Write-Host "ERREUR : le fichier .bim n'a pas pu etre analyse." -ForegroundColor Red
    exit 1
}
$mdl = $bim.model

# --- Helpers -----------------------------------------------------
# TMSL omet les proprietes a leur valeur par defaut : P() les restaure.
# Gere indifferemment PSCustomObject, Hashtable et Dictionary.
function P { param($o, [string]$n, $def = "")
    if ($null -eq $o) { return $def }
    $v = $null
    if ($o -is [System.Collections.IDictionary]) {
        if (-not $o.Contains($n)) { return $def }
        $v = $o[$n]
    } elseif ($o.PSObject.Properties.Name -contains $n) {
        $v = $o.$n
    } else {
        return $def
    }
    if ($null -eq $v) { return $def }
    return $v
}
# Une expression DAX/M est soit une string, soit un tableau de lignes.
function E { param($v)
    if ($null -eq $v) { return "" }
    if ($v -is [System.Array]) { return ($v -join "`r`n") }
    return [string]$v
}
# Pour les colonnes CSV uniquement (pas le JSON du modele) : un saut de ligne
# reel a l'interieur d'un champ delimite par ";" desynchronise le decoupage
# en lignes d'un lecteur de CSV naif. Remplace tout saut de ligne par un espace.
function E-Csv { param($v)
    $txt = E $v
    if (-not $txt) { return "" }
    return ($txt -replace '\r?\n\s*', ' ').Trim()
}
function Save { param([string]$Name, $Rows)
    # PIEGE PS 5.1 : "@($Rows)" sur une List[object] VIDE declenche une
    # ArgumentException dans le binder dynamique (PSToObjectArrayBinder).
    # VERIFIE (reproduit avec un rapport sans filtre -> $rowFiltr vide).
    # Contournement : compter via .Count directement (sans @()) et laisser
    # Export-Csv consommer $Rows par le pipeline plutot que par cast @().
    $n = if ($null -eq $Rows) { 0 } elseif ($Rows -is [System.Collections.ICollection]) { $Rows.Count } else { 1 }
    if ($n -eq 0) { return $false }
    $p = Join-Path $OutputFolder $Name
    $Rows | Export-Csv -Path $p -NoTypeInformation -Delimiter ';' -Encoding UTF8
    Write-Host ("   OK  {0,-36} {1,5} lignes" -f $Name, $n) -ForegroundColor DarkGray
    return $true
}

# --- Sources_Par_Table.csv : nature de la source de chaque table ---
# Nature directe d'une partition, d'apres son type et son expression M/DAX.
# Ordre des regles impose (decision 017). Renvoie "" si aucune regle ne
# s'applique : l'appelant tente alors de suivre une requete referencee.
# Accents des valeurs produites via [char] : le script reste en ASCII.
function Get-NatureDirecte { param([string]$Type, [string]$Expr)
    $e = [char]0xE9
    if ($Type -eq 'calculated') { return "Table calcul${e}e DAX" }
    if ($Expr -match 'Web\.Contents' -and $Expr -match 'Excel\.Workbook') { return 'Fichier Excel' }
    if ($Expr -match 'Web\.Contents' -and $Expr -match 'Csv\.Document') { return 'Fichier CSV' }
    if ($Expr -match 'Table\.FromRows' -and $Expr -match 'Binary\.FromText') { return "Table saisie dans le mod$([char]0xE8)le" }
    if ($Expr -match 'Odbc\.DataSource') { return 'Base ODBC' }
    if ($Expr -match 'SharePoint\.Files') { return 'Dossier SharePoint' }
    if ($Expr -match 'Sql\.Database') { return 'Base SQL Server' }
    if ($Expr -match 'Folder\.Files') { return 'Dossier de fichiers' }
    if ($Expr -match 'OData\.Feed') { return 'Flux OData' }
    return ''
}

# Nom de la requete referencee par "Source = X" ou "Source = #"nom""
# (une simple reference, pas un appel de fonction). "" si aucune.
function Get-RequeteReference { param([string]$Expr)
    $m = [regex]::Match($Expr, '(?m)\bSource\s*=\s*(?:#"((?:[^"]|"")+)"|([A-Za-z_][A-Za-z0-9_]*))\s*(?:,|\r?\n|$|\bin\b)')
    if (-not $m.Success) { return '' }
    if ($m.Groups[1].Success) { return $m.Groups[1].Value.Replace('""', '"') }
    return $m.Groups[2].Value
}

# Nature d'une table : regles directes, sinon nature de la requete referencee
# (profondeur maximale 5 pour eviter les boucles), sinon "Autre".
function Get-NatureTable { param($Index, [string]$Nom, [int]$Prof = 0)
    $part = @(P $Index[$Nom] 'partitions' @()) | Select-Object -First 1
    $src  = P $part 'source' $null
    $expr = E (P $src 'expression')
    $n = Get-NatureDirecte ([string](P $src 'type')) $expr
    if ($n) { return $n }
    if ($Prof -lt 5) {
        $ref = Get-RequeteReference $expr
        if ($ref -and $ref -ne $Nom -and $Index.ContainsKey($ref)) {
            return (Get-NatureTable $Index $ref ($Prof + 1))
        }
    }
    return 'Autre'
}

# Objet d'une base ODBC sous la forme schema.vue, lu dans les etapes de
# navigation. Jamais d'adresse, de chemin ni de nom d'hote.
function Get-ObjetOdbc { param([string]$Expr)
    $s = [regex]::Match($Expr, '\[\s*Name\s*=\s*"([^"]*)"\s*,\s*Kind\s*=\s*"Schema"\s*\]')
    $v = [regex]::Match($Expr, '\[\s*Name\s*=\s*"([^"]*)"\s*,\s*Kind\s*=\s*"(?:View|Table)"\s*\]')
    if ($s.Success -and $v.Success) { return ($s.Groups[1].Value + '.' + $v.Groups[1].Value) }
    return 'Non disponible'
}

function Get-SourcesParTable { param($Tables)
    $index = @{}
    foreach ($t in $Tables) { $index[[string]$t.name] = $t }
    foreach ($t in $Tables) {
        $part   = @(P $t 'partitions' @()) | Select-Object -First 1
        $nature = Get-NatureTable $index ([string]$t.name)
        $objet  = 'Non disponible'
        if ($nature -eq 'Base ODBC') { $objet = Get-ObjetOdbc (E (P (P $part 'source' $null) 'expression')) }
        [pscustomobject]@{
            Table      = $t.name
            Groupe     = P $part 'queryGroup'
            Nature     = $nature
            Objet      = $objet
            Mode       = P $part 'mode' 'import'
            Chargement = if (P $t 'excludeFromModelRefresh' $false) { 'Non' } else { 'Oui' }
        }
    }
}

# --- Schema_Relations.svg : schema des relations inserable dans Word ---
# Placement : tables "un" (cibles) a gauche/droite en alternance, tables
# "plusieurs" (sources qui ne sont pas des cibles) au centre.
function Get-SchemaBoites { param($Rels)
    $y0 = 60
    $nb = @{}
    foreach ($r in $Rels) { $to = [string](P $r 'toTable'); $nb[$to] = 1 + [int]$nb[$to] }
    $uns  = @($nb.Keys | Sort-Object @{Expression = { -$nb[$_] }}, @{Expression = { $_ }})
    $plus = @(foreach ($r in $Rels) { $f = [string](P $r 'fromTable'); if (-not $nb.ContainsKey($f)) { $f } }) | Sort-Object -Unique
    $plus = @($plus)
    $box = @{}
    for ($i = 0; $i -lt $plus.Count; $i++) {
        $box[$plus[$i]] = @{ X = 330; Y = $y0 + 34 * $i; W = 340; H = 26; Un = $false }
    }
    $want = @{}; $ordre = @{}
    for ($i = 0; $i -lt $uns.Count; $i++) {
        $n = $uns[$i]; $ordre[$n] = $i
        $ys = @(foreach ($r in $Rels) {
            $f = [string](P $r 'fromTable')
            if ([string](P $r 'toTable') -eq $n -and $box.ContainsKey($f)) { $box[$f].Y + 13 }
        })
        $want[$n] = if ($ys.Count -gt 0) { ($ys | Measure-Object -Average).Average } else { $y0 + 13 }
    }
    foreach ($cote in 0, 1) {
        $noms = @($uns | Where-Object { ($ordre[$_] % 2) -eq $cote } |
            Sort-Object @{Expression = { $want[$_] }}, @{Expression = { $ordre[$_] }})
        $prev = $null
        foreach ($n in $noms) {
            $top = [int][math]::Round($want[$n] - 13)
            if ($top -lt $y0) { $top = $y0 }
            if ($null -ne $prev -and $top -lt $prev + 60) { $top = $prev + 60 }
            $x = if ($cote -eq 0) { 20 } else { 760 }
            $box[$n] = @{ X = $x; Y = $top; W = 220; H = 26; Un = $true }
            $prev = $top
        }
    }
    $bas = $y0
    foreach ($k in $box.Keys) { if ($box[$k].Y + $box[$k].H -gt $bas) { $bas = $box[$k].Y + $box[$k].H } }
    return [pscustomobject]@{ Box = $box; Order = @($plus + $uns); Bottom = $bas }
}

# Une ligne par relation, du bord de la table "un" au bord de la table
# "plusieurs". Une 2e relation entre les memes tables est decalee de 6 px.
function Get-SchemaTraits { param($Rels, $Box)
    $sb = New-Object System.Text.StringBuilder
    $vus = @{}
    foreach ($r in $Rels) {
        $f = [string](P $r 'fromTable'); $t = [string](P $r 'toTable')
        if ($f -eq $t -or -not $Box.ContainsKey($f) -or -not $Box.ContainsKey($t)) { continue }
        $cle = if ([string]::CompareOrdinal($f, $t) -lt 0) { "$f|$t" } else { "$t|$f" }
        $k = [int]$vus[$cle]; $vus[$cle] = $k + 1
        $a = $Box[$t]; $b = $Box[$f]
        $ca = $a.X + $a.W / 2; $cb = $b.X + $b.W / 2
        if ($cb -gt $ca)     { $x1 = $a.X + $a.W; $x2 = $b.X }
        elseif ($cb -lt $ca) { $x1 = $a.X;        $x2 = $b.X + $b.W }
        else                 { $x1 = $a.X;        $x2 = $b.X }
        $y1 = $a.Y + 13 + 6 * $k; $y2 = $b.Y + 13 + 6 * $k
        $style = 'stroke="#0F1AA4" stroke-width="1.2"'
        if (-not [bool](P $r 'isActive' $true)) { $style = 'stroke="#9B1C1C" stroke-width="1.2" stroke-dasharray="6 4"' }
        [void]$sb.AppendLine(('<line x1="{0}" y1="{1}" x2="{2}" y2="{3}" {4}/>' -f [int]$x1, [int]$y1, [int]$x2, [int]$y2, $style))
    }
    return $sb.ToString()
}

function Get-SchemaBoitesSvg { param($Lay)
    $sb = New-Object System.Text.StringBuilder
    foreach ($n in $Lay.Order) {
        $b = $Lay.Box[$n]
        $max = if ($b.Un) { 30 } else { 52 }
        $txt = if ($n.Length -gt $max) { $n.Substring(0, $max - 3) + '...' } else { $n }
        $nomX = [System.Security.SecurityElement]::Escape($n)
        $txtX = [System.Security.SecurityElement]::Escape($txt)
        if ($b.Un) { $rect = 'fill="#4D59EF"'; $tx = 'fill="#FFFFFF" font-weight="bold"' }
        else       { $rect = 'fill="#EEF0FF" stroke="#0F1AA4"'; $tx = 'fill="#0F1AA4"' }
        [void]$sb.AppendLine(('<g><title>{0}</title><rect x="{1}" y="{2}" width="{3}" height="{4}" rx="3" {5}/>' -f $nomX, [int]$b.X, [int]$b.Y, [int]$b.W, [int]$b.H, $rect))
        [void]$sb.AppendLine(('<text x="{0}" y="{1}" text-anchor="middle" font-size="12" {2}>{3}</text></g>' -f [int]($b.X + $b.W / 2), [int]($b.Y + 17), $tx, $txtX))
    }
    return $sb.ToString()
}

# Pied de page : legende, puis tables sans relation (retour a la ligne ~150 car.)
function Get-SchemaPied { param($Tables, $Box, [int]$Y)
    $sb = New-Object System.Text.StringBuilder
    $leg = 'Tables &#171; un &#187; &#224; gauche et &#224; droite, tables &#171; plusieurs &#187; au centre. Trait plein : relation active. Trait rouge en pointill&#233;s : relation inactive.'
    [void]$sb.AppendLine(('<text x="20" y="{0}" font-size="11" fill="#444444">{1}</text>' -f $Y, $leg))
    $noms = @($Tables | ForEach-Object { [string]$_.name } | Where-Object { -not $Box.ContainsKey($_) } | Sort-Object)
    $lignes = New-Object System.Collections.Generic.List[string]
    $cur = 'Tables sans relation : '
    if ($noms.Count -eq 0) { $cur += 'aucune' }
    foreach ($n in $noms) {
        $ajout = if ($cur -eq 'Tables sans relation : ') { $n } else { ', ' + $n }
        if ($cur.Length + $ajout.Length -gt 150 -and $cur -ne 'Tables sans relation : ') {
            $lignes.Add($cur + ','); $cur = $n
        } else { $cur += $ajout }
    }
    $lignes.Add($cur)
    $yy = $Y
    foreach ($l in $lignes) {
        $yy += 16
        [void]$sb.AppendLine(('<text x="20" y="{0}" font-size="11" fill="#444444">{1}</text>' -f $yy, [System.Security.SecurityElement]::Escape($l)))
    }
    return [pscustomobject]@{ Svg = $sb.ToString(); Bas = $yy + 16 }
}

function New-SchemaSvg { param($Rels, $Tables)
    $lay  = Get-SchemaBoites $Rels
    $pied = Get-SchemaPied $Tables $lay.Box ($lay.Bottom + 30)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('<?xml version="1.0" encoding="UTF-8"?>')
    [void]$sb.AppendLine(('<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="{0}" viewBox="0 0 1000 {0}" font-family="Segoe UI, Arial, sans-serif">' -f $pied.Bas))
    [void]$sb.AppendLine(('<rect width="1000" height="{0}" fill="#FFFFFF"/>' -f $pied.Bas))
    [void]$sb.AppendLine('<text x="20" y="30" font-size="16" font-weight="bold" fill="#0F1AA4">Sch&#233;ma des relations</text>')
    [void]$sb.Append((Get-SchemaTraits $Rels $lay.Box))
    [void]$sb.Append((Get-SchemaBoitesSvg $lay))
    [void]$sb.Append($pied.Svg)
    [void]$sb.AppendLine('</svg>')
    return $sb.ToString()
}

# Culture invariante pendant la generation (sous fr-FR, -f ecrit 12,5 et
# casserait le SVG), restauree ensuite. Rien n'est produit sans relation.
function Export-SchemaRelations { param($Rels, $Tables, [string]$Dossier)
    $Rels = @($Rels)
    if ($Rels.Count -eq 0) { return $false }
    $th  = [System.Threading.Thread]::CurrentThread
    $old = $th.CurrentCulture
    try {
        $th.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
        $svg = New-SchemaSvg $Rels $Tables
    } finally { $th.CurrentCulture = $old }
    $p = Join-Path $Dossier 'Schema_Relations.svg'
    [System.IO.File]::WriteAllText($p, $svg, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("   OK  {0,-36} {1,5} relations" -f 'Schema_Relations.svg', $Rels.Count) -ForegroundColor DarkGray
    return $true
}

$tables = @(P $mdl 'tables' @())
$vides  = New-Object System.Collections.Generic.List[string]

if ($tables.Count -eq 0) {
    Write-Host "ERREUR : aucune table lue dans le .bim - analyse interrompue." -ForegroundColor Red
    Write-Host "         Le fichier est peut-etre tronque ou dans un format inattendu." -ForegroundColor Red
    exit 1
}
Write-Host "   $($tables.Count) tables lues" -ForegroundColor DarkGray

# --- 00 Modele ---------------------------------------------------
$props = [ordered]@{
    'Produit'                         = if ($ProduitPBI) { $ProduitPBI } else { 'Indetermine (.bim fourni directement)' }
    'Database'                        = P $bim 'name'
    'CompatibilityLevel'              = P $bim 'compatibilityLevel'
    'Culture'                         = P $mdl 'culture'
    'SourceQueryCulture'              = P $mdl 'sourceQueryCulture'
    'DefaultPowerBIDataSourceVersion' = P $mdl 'defaultPowerBIDataSourceVersion'
    'DefaultMode'                     = P $mdl 'defaultMode' 'import'
    'DiscourageImplicitMeasures'      = P $mdl 'discourageImplicitMeasures' $false
    'NbTables'                        = $tables.Count
    'NbColonnes'                      = (@($tables | ForEach-Object { @(P $_ 'columns'  @()) }) | Measure-Object).Count
    'NbMesures'                       = (@($tables | ForEach-Object { @(P $_ 'measures' @()) }) | Measure-Object).Count
    'NbRelations'                     = @(P $mdl 'relationships' @()).Count
    'NbRoles'                         = @(P $mdl 'roles' @()).Count
    'SourceBim'                       = (Split-Path $BimPath -Leaf)  # nom seul : pas de chemin personnel dans les exports
    'DateExtraction'                  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
}
Save "00_Modele.csv" ($props.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Propriete = $_.Key; Valeur = $_.Value } }) | Out-Null

# --- 01 Tables ---------------------------------------------------
$rows = foreach ($t in $tables) {
    $parts = @(P $t 'partitions' @())
    $typeT = 'Table'
    if ($null -ne (P $t 'calculationGroup' $null)) { $typeT = 'Groupe de calcul' }
    elseif ($parts | Where-Object { (P $_.source 'type') -eq 'calculated' }) { $typeT = 'Table calculee' }
    [pscustomobject]@{
        Table          = $t.name
        TypeTable      = $typeT
        Description    = E (P $t 'description')
        IsHidden       = P $t 'isHidden' $false
        DataCategory   = P $t 'dataCategory'
        NbColonnes     = @(P $t 'columns' @()).Count
        NbMesures      = @(P $t 'measures' @()).Count
        NbHierarchies  = @(P $t 'hierarchies' @()).Count
        NbPartitions   = $parts.Count
        Mode           = ($parts | ForEach-Object { P $_ 'mode' } | Select-Object -Unique) -join ','
        ExcludeRefresh = P $t 'excludeFromModelRefresh' $false
        LineageTag     = P $t 'lineageTag'
    }
}
Save "01_Tables.csv" $rows | Out-Null

# --- 02 Colonnes -------------------------------------------------
$rows = foreach ($t in $tables) {
    foreach ($c in @(P $t 'columns' @())) {
        [pscustomobject]@{
            Table         = $t.name
            Colonne       = $c.name
            TypeColonne   = P $c 'type' 'data'
            Description   = E (P $c 'description')
            DataType      = P $c 'dataType'
            FormatString  = P $c 'formatString'
            DisplayFolder = P $c 'displayFolder'
            SortByColumn  = P $c 'sortByColumn'
            DataCategory  = P $c 'dataCategory'
            SummarizeBy   = P $c 'summarizeBy' 'default'
            IsKey         = P $c 'isKey' $false
            IsHidden      = P $c 'isHidden' $false
            IsNullable    = P $c 'isNullable' $true
            SourceColumn  = P $c 'sourceColumn'
            Expression    = E-Csv (P $c 'expression')
            LineageTag    = P $c 'lineageTag'
        }
    }
}
Save "02_Colonnes.csv" $rows | Out-Null

# --- 03 Mesures --------------------------------------------------
$rows = foreach ($t in $tables) {
    foreach ($m in @(P $t 'measures' @())) {
        $fsd = P $m 'formatStringDefinition' $null
        [pscustomobject]@{
            Table                  = $t.name
            Mesure                 = $m.name
            Description            = E (P $m 'description')
            IsHidden               = P $m 'isHidden' $false
            FormatString           = P $m 'formatString'
            DisplayFolder          = P $m 'displayFolder'
            DataCategory           = P $m 'dataCategory'
            Expression_DAX         = E-Csv (P $m 'expression')
            FormatStringExpression = if ($fsd) { E (P $fsd 'expression') } else { "" }
            LineageTag             = P $m 'lineageTag'
        }
    }
}
Save "03_Mesures.csv" $rows | Out-Null

# --- 04 Partitions / Power Query ---------------------------------
$rows = foreach ($t in $tables) {
    foreach ($p in @(P $t 'partitions' @())) {
        $src = P $p 'source' $null
        [pscustomobject]@{
            Table      = $t.name
            Partition  = $p.name
            Mode       = P $p 'mode' 'import'
            TypeSource = if ($src) { P $src 'type' } else { "" }
            QueryGroup = P $p 'queryGroup'
            Requete    = if ($src) { E (P $src 'expression') } else { "" }
        }
    }
}
Save "04_Partitions_PowerQuery.csv" $rows | Out-Null

# --- 05 Relations ------------------------------------------------
$rows = foreach ($r in @(P $mdl 'relationships' @())) {
    [pscustomobject]@{
        Nom               = P $r 'name'
        TableSource       = P $r 'fromTable'
        ColonneSource     = P $r 'fromColumn'
        CardinaliteSource = P $r 'fromCardinality' 'many'
        TableCible        = P $r 'toTable'
        ColonneCible      = P $r 'toColumn'
        CardinaliteCible  = P $r 'toCardinality' 'one'
        SensFiltre        = P $r 'crossFilteringBehavior' 'oneDirection'
        IsActive          = P $r 'isActive' $true
        SecurityFiltering = P $r 'securityFilteringBehavior' 'oneDirection'
        JoinOnDate        = P $r 'joinOnDateBehavior' 'dateAndTime'
        RelyOnRI          = P $r 'relyOnReferentialIntegrity' $false
    }
}
Save "05_Relations.csv" $rows | Out-Null

# --- Sources_Par_Table.csv et Schema_Relations.svg ---------------
# Non bloquant : un echec ici ne doit pas interrompre le reste de l'export.
try { Save "Sources_Par_Table.csv" @(Get-SourcesParTable $tables) | Out-Null }
catch { Write-Host "   (Sources_Par_Table.csv non produit : $($_.Exception.Message))" -ForegroundColor DarkYellow }
try { Export-SchemaRelations @(P $mdl 'relationships' @()) $tables $OutputFolder | Out-Null }
catch { Write-Host "   (Schema_Relations.svg non produit : $($_.Exception.Message))" -ForegroundColor DarkYellow }

# --- 06 Hierarchies ----------------------------------------------
$rows = foreach ($t in $tables) {
    foreach ($h in @(P $t 'hierarchies' @())) {
        foreach ($l in @(P $h 'levels' @())) {
            [pscustomobject]@{
                Table         = $t.name
                Hierarchie    = $h.name
                IsHidden      = P $h 'isHidden' $false
                Description   = E (P $h 'description')
                Ordinal       = P $l 'ordinal'
                Niveau        = $l.name
                ColonneSource = P $l 'column'
            }
        }
    }
}
if (-not (Save "06_Hierarchies.csv" $rows)) { $vides.Add("hierarchies") }

# --- 07 Groupes de calcul ----------------------------------------
$rows = foreach ($t in $tables) {
    $cg = P $t 'calculationGroup' $null
    if ($null -eq $cg) { continue }
    foreach ($ci in @(P $cg 'calculationItems' @())) {
        $fsd = P $ci 'formatStringDefinition' $null
        [pscustomobject]@{
            Table                  = $t.name
            Precedence             = P $cg 'precedence'
            Ordinal                = P $ci 'ordinal'
            CalculationItem        = $ci.name
            Expression_DAX         = E-Csv (P $ci 'expression')
            FormatStringExpression = if ($fsd) { E (P $fsd 'expression') } else { "" }
            Description            = E (P $ci 'description')
        }
    }
}
if (-not (Save "07_GroupesDeCalcul.csv" $rows)) { $vides.Add("groupes de calcul") }

# --- 08 Expressions partagees (parametres / requetes M) ----------
$rows = foreach ($e in @(P $mdl 'expressions' @())) {
    [pscustomobject]@{
        Nom         = $e.name
        Kind        = P $e 'kind'
        QueryGroup  = P $e 'queryGroup'
        Description = E (P $e 'description')
        Expression  = E (P $e 'expression')
    }
}
if (-not (Save "08_ExpressionsPartagees.csv" $rows)) { $vides.Add("expressions partagees") }

# --- 09 Roles / RLS ----------------------------------------------
$rows = foreach ($r in @(P $mdl 'roles' @())) {
    $membres = (@(P $r 'members' @()) | ForEach-Object { P $_ 'memberName' }) -join ' | '
    $tps = @(P $r 'tablePermissions' @())
    if ($tps.Count -eq 0) {
        [pscustomobject]@{ Role=$r.name; Permission=(P $r 'modelPermission'); Description=(E (P $r 'description')); Table=""; FiltreDAX=""; Membres=$membres }
    } else {
        foreach ($tp in $tps) {
            [pscustomobject]@{
                Role        = $r.name
                Permission  = P $r 'modelPermission'
                Description = E (P $r 'description')
                Table       = P $tp 'name'
                FiltreDAX   = E (P $tp 'filterExpression')
                Membres     = $membres
            }
        }
    }
}
if (-not (Save "09_Roles_RLS.csv" $rows)) { $vides.Add("roles") }

# --- 10 Perspectives ---------------------------------------------
$rows = foreach ($p in @(P $mdl 'perspectives' @())) {
    foreach ($pt in @(P $p 'tables' @())) {
        [pscustomobject]@{ Perspective=$p.name; Table=$pt.name; TypeObjet='Table'; Objet=$pt.name }
        foreach ($x in @(P $pt 'columns'    @())) { [pscustomobject]@{ Perspective=$p.name; Table=$pt.name; TypeObjet='Colonne';    Objet=$x.name } }
        foreach ($x in @(P $pt 'measures'   @())) { [pscustomobject]@{ Perspective=$p.name; Table=$pt.name; TypeObjet='Mesure';     Objet=$x.name } }
        foreach ($x in @(P $pt 'hierarchies'@())) { [pscustomobject]@{ Perspective=$p.name; Table=$pt.name; TypeObjet='Hierarchie'; Objet=$x.name } }
    }
}
if (-not (Save "10_Perspectives.csv" $rows)) { $vides.Add("perspectives") }

# --- 11 Traductions ----------------------------------------------
$rows = foreach ($cu in @(P $mdl 'cultures' @())) {
    $tr = P $cu 'translations' $null
    if ($null -eq $tr) { continue }
    foreach ($tt in @(P $tr.model 'tables' @())) {
        [pscustomobject]@{ Culture=$cu.name; TypeObjet='Table'; Objet=$tt.name; Caption=(P $tt 'translatedCaption'); Description=(P $tt 'translatedDescription') }
        foreach ($tc in @(P $tt 'columns'  @())) { [pscustomobject]@{ Culture=$cu.name; TypeObjet='Colonne'; Objet="$($tt.name)[$($tc.name)]"; Caption=(P $tc 'translatedCaption'); Description=(P $tc 'translatedDescription') } }
        foreach ($tm in @(P $tt 'measures' @())) { [pscustomobject]@{ Culture=$cu.name; TypeObjet='Mesure';  Objet="$($tt.name)[$($tm.name)]"; Caption=(P $tm 'translatedCaption'); Description=(P $tm 'translatedDescription') } }
    }
}
if (-not (Save "11_Traductions.csv" $rows)) { $vides.Add("traductions") }

# --- 12 Sources de donnees ---------------------------------------
$rows = foreach ($ds in @(P $mdl 'dataSources' @())) {
    [pscustomobject]@{
        Nom              = $ds.name
        Type             = P $ds 'type'
        Description      = E (P $ds 'description')
        ConnectionString = P $ds 'connectionString'
    }
}
if (-not (Save "12_SourcesDonnees.csv" $rows)) { $vides.Add("sources de donnees") }

# --- 13 Annotations ----------------------------------------------
$rows = @()
$rows += @(P $mdl 'annotations' @()) | ForEach-Object { [pscustomobject]@{ TypeObjet='Model'; Objet=(P $bim 'name'); Annotation=$_.name; Valeur=(E $_.value) } }
foreach ($t in $tables) {
    $rows += @(P $t 'annotations' @()) | ForEach-Object { [pscustomobject]@{ TypeObjet='Table'; Objet=$t.name; Annotation=$_.name; Valeur=(E $_.value) } }
    foreach ($c in @(P $t 'columns'  @())) { $rows += @(P $c 'annotations' @()) | ForEach-Object { [pscustomobject]@{ TypeObjet='Colonne'; Objet="$($t.name)[$($c.name)]"; Annotation=$_.name; Valeur=(E $_.value) } } }
    foreach ($m in @(P $t 'measures' @())) { $rows += @(P $m 'annotations' @()) | ForEach-Object { [pscustomobject]@{ TypeObjet='Mesure';  Objet="$($t.name)[$($m.name)]"; Annotation=$_.name; Valeur=(E $_.value) } } }
}
Save "13_Annotations.csv" $rows | Out-Null

# --- 14 Query groups (dossiers Power Query) ----------------------
$rows = foreach ($qg in @(P $mdl 'queryGroups' @())) {
    [pscustomobject]@{ Dossier = P $qg 'folder'; Description = E (P $qg 'description') }
}
if (-not (Save "14_QueryGroups.csv" $rows)) { $vides.Add("query groups") }

# --- 15 JSON normalise pour agents IA ----------------------------
# Le .bim brut est mal exploite par les LLM : GUID de lignage sur chaque objet,
# annotations internes, metadonnees linguistiques volumineuses, expressions DAX
# stockees en tableau de lignes, et proprietes omises quand elles valent leur
# defaut. Ce JSON corrige les quatre points.

function Clean { param($h)
    $o = [ordered]@{}
    foreach ($k in $h.Keys) {
        $v = $h[$k]
        if ($null -eq $v) { continue }
        if ($v -is [string] -and $v -eq "") { continue }
        if ($v -is [System.Collections.ICollection] -and @($v).Count -eq 0) { continue }
        $o[$k] = $v
    }
    return $o
}

$jsonTables = foreach ($t in $tables) {
    $parts = @(P $t 'partitions' @())
    $typeT = 'table'
    if ($null -ne (P $t 'calculationGroup' $null)) { $typeT = 'calculationGroup' }
    elseif ($parts | Where-Object { (P $_.source 'type') -eq 'calculated' }) { $typeT = 'calculatedTable' }

    $jCols = foreach ($c in @(P $t 'columns' @())) {
        Clean ([ordered]@{
            name          = $c.name
            dataType      = P $c 'dataType'
            kind          = P $c 'type' 'data'
            description   = E (P $c 'description')
            sourceColumn  = P $c 'sourceColumn'
            expression    = E (P $c 'expression')
            formatString  = P $c 'formatString'
            displayFolder = P $c 'displayFolder'
            sortByColumn  = P $c 'sortByColumn'
            summarizeBy   = P $c 'summarizeBy' 'default'
            isKey         = if (P $c 'isKey' $false) { $true } else { $null }
            isHidden      = if (P $c 'isHidden' $false) { $true } else { $null }
        })
    }

    $jMeas = foreach ($m in @(P $t 'measures' @())) {
        $fsd = P $m 'formatStringDefinition' $null
        Clean ([ordered]@{
            name                   = $m.name
            description            = E (P $m 'description')
            expression             = E (P $m 'expression')
            formatString           = P $m 'formatString'
            formatStringExpression = if ($fsd) { E (P $fsd 'expression') } else { "" }
            displayFolder          = P $m 'displayFolder'
            isHidden               = if (P $m 'isHidden' $false) { $true } else { $null }
        })
    }

    $jParts = foreach ($p in $parts) {
        $src = P $p 'source' $null
        Clean ([ordered]@{
            name        = $p.name
            mode        = P $p 'mode' 'import'
            sourceType  = if ($src) { P $src 'type' } else { "" }
            queryGroup  = P $p 'queryGroup'
            expression  = if ($src) { E (P $src 'expression') } else { "" }
        })
    }

    $jHier = foreach ($h in @(P $t 'hierarchies' @())) {
        Clean ([ordered]@{
            name   = $h.name
            levels = @(@(P $h 'levels' @()) | Sort-Object { P $_ 'ordinal' 0 } | ForEach-Object {
                        [ordered]@{ ordinal = (P $_ 'ordinal' 0); name = $_.name; column = (P $_ 'column') } })
        })
    }

    $jCalc = $null
    $cg = P $t 'calculationGroup' $null
    if ($cg) {
        $jCalc = [ordered]@{
            precedence = P $cg 'precedence' 0
            items      = @(@(P $cg 'calculationItems' @()) | ForEach-Object {
                            $f = P $_ 'formatStringDefinition' $null
                            Clean ([ordered]@{
                                name                   = $_.name
                                ordinal                = P $_ 'ordinal'
                                expression             = E (P $_ 'expression')
                                formatStringExpression = if ($f) { E (P $f 'expression') } else { "" }
                            }) })
        }
    }

    Clean ([ordered]@{
        name             = $t.name
        kind             = $typeT
        description      = E (P $t 'description')
        isHidden         = if (P $t 'isHidden' $false) { $true } else { $null }
        dataCategory     = P $t 'dataCategory'
        columns          = @($jCols)
        measures         = @($jMeas)
        hierarchies      = @($jHier)
        partitions       = @($jParts)
        calculationGroup = $jCalc
    })
}

$jsonRels = foreach ($r in @(P $mdl 'relationships' @())) {
    $fc = P $r 'fromCardinality' 'many'
    $tc = P $r 'toCardinality' 'one'
    [ordered]@{
        name                      = P $r 'name'
        fromTable                 = P $r 'fromTable'
        fromColumn                = P $r 'fromColumn'
        fromCardinality           = $fc
        toTable                   = P $r 'toTable'
        toColumn                  = P $r 'toColumn'
        toCardinality             = $tc
        cardinality               = "$fc-to-$tc"
        crossFilteringBehavior    = P $r 'crossFilteringBehavior' 'oneDirection'
        isActive                  = P $r 'isActive' $true
        securityFilteringBehavior = P $r 'securityFilteringBehavior' 'oneDirection'
        summary                   = "$(P $r 'fromTable')[$(P $r 'fromColumn')] -> $(P $r 'toTable')[$(P $r 'toColumn')]"
    }
}

$jsonRoles = foreach ($r in @(P $mdl 'roles' @())) {
    Clean ([ordered]@{
        name             = $r.name
        modelPermission  = P $r 'modelPermission'
        members          = @(@(P $r 'members' @()) | ForEach-Object { P $_ 'memberName' })
        tablePermissions = @(@(P $r 'tablePermissions' @()) | ForEach-Object {
                              Clean ([ordered]@{ table = (P $_ 'name'); filterExpression = (E (P $_ 'filterExpression')) }) })
    })
}

$jsonExpr = foreach ($e in @(P $mdl 'expressions' @())) {
    Clean ([ordered]@{
        name       = $e.name
        kind       = P $e 'kind'
        queryGroup = P $e 'queryGroup'
        expression = E (P $e 'expression')
    })
}

$doc = [ordered]@{
    '$schema'  = 'powerbi-semantic-model/1.0'
    reportName = $ReportName
    generatedAt = (Get-Date -Format 'o')
    model = [ordered]@{
        database           = P $bim 'name'
        compatibilityLevel = P $bim 'compatibilityLevel'
        culture            = P $mdl 'culture'
        defaultMode        = P $mdl 'defaultMode' 'import'
    }
    summary = [ordered]@{
        tables        = $tables.Count
        columns       = (@($tables | ForEach-Object { @(P $_ 'columns'  @()) }) | Measure-Object).Count
        measures      = (@($tables | ForEach-Object { @(P $_ 'measures' @()) }) | Measure-Object).Count
        relationships = @(P $mdl 'relationships' @()).Count
        roles         = @(P $mdl 'roles' @()).Count
    }
    tables            = @($jsonTables)
    relationships     = @($jsonRels)
    roles             = @($jsonRoles)
    sharedExpressions = @($jsonExpr)
    queryGroups       = @(@(P $mdl 'queryGroups' @()) | ForEach-Object { P $_ 'folder' })
}

# Indentation legere (1 espace par niveau) d'un JSON compact. L'indentation
# native de ConvertTo-Json (PS 5.1) aligne chaque valeur sur des dizaines
# d'espaces : la moitie du fichier en blancs, constate sur un modele reel
# (500 000 caracteres dont 253 000 d'espaces). L'assistant IA cessait alors de
# lire le fichier aux trois quarts et signalait des tables, relations et roles
# "absents". Le contenu est identique ; les chaines sont recopiees telles quelles.
function Format-JsonLeger { param([string]$Json)
    $sb = New-Object System.Text.StringBuilder ([int]($Json.Length * 1.3))
    $niv = 0; $dansChaine = $false; $echap = $false
    $c = $Json.ToCharArray(); $n = $c.Length
    for ($i = 0; $i -lt $n; $i++) {
        $ch = $c[$i]
        if ($dansChaine) {
            [void]$sb.Append($ch)
            if ($echap) { $echap = $false }
            elseif ($ch -eq [char]'\') { $echap = $true }
            elseif ($ch -eq [char]'"') { $dansChaine = $false }
        } elseif ($ch -eq [char]'"') {
            $dansChaine = $true; [void]$sb.Append($ch)
        } elseif ($ch -eq [char]'{' -or $ch -eq [char]'[') {
            [void]$sb.Append($ch)
            if ($i + 1 -lt $n -and ($c[$i + 1] -eq [char]'}' -or $c[$i + 1] -eq [char]']')) { [void]$sb.Append($c[$i + 1]); $i++ }
            else { $niv++; [void]$sb.Append("`n").Append(' ', $niv) }
        } elseif ($ch -eq [char]'}' -or $ch -eq [char]']') {
            $niv--; [void]$sb.Append("`n").Append(' ', [math]::Max($niv, 0)).Append($ch)
        } elseif ($ch -eq [char]',') {
            [void]$sb.Append(",`n").Append(' ', $niv)
        } elseif ($ch -eq [char]':') {
            [void]$sb.Append(': ')
        } else {
            [void]$sb.Append($ch)
        }
    }
    return $sb.ToString()
}

$jsonOut = Join-Path $OutputFolder "$ReportName.model.json"
$txt = $doc | ConvertTo-Json -Depth 12 -Compress
# ConvertTo-Json (PS 5.1) echappe les non-ASCII en \uXXXX : on les restitue.
# Le lookbehind evite de toucher un "\\u" litteral present dans du code DAX/M.
$txt = [regex]::Replace($txt, '(?<!\\)\\u(?<c>[0-9a-fA-F]{4})', { param($m) [char][int]::Parse($m.Groups['c'].Value, 'HexNumber') })
$txt = Format-JsonLeger $txt
[System.IO.File]::WriteAllText($jsonOut, $txt, (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("   OK  {0,-36} {1,5:N0} Ko" -f "$ReportName.model.json", ((Get-Item $jsonOut).Length / 1KB)) -ForegroundColor DarkGray

# Cardinalite par colonne. DISCOVER_STORAGE_TABLE_COLUMNS n'expose aucun
# nombre de valeurs distinctes (pas de DICTIONARY_COUNT, verifie sur Power BI
# Desktop) : la cardinalite est Statistics_DistinctStates de
# TMSCHEMA_COLUMN_STORAGES. Les DMV n'acceptant pas de JOIN, le rattachement
# stockage -> colonne -> table se fait ici. Les colonnes RowNumber (Type 3),
# internes a VertiPaq, sont exclues.
function Get-CardinaliteColonnes { param($Stockages, $Colonnes, $Tables)
    $nomTable = @{}
    foreach ($t in $Tables) { $nomTable[[string](P $t 'ID' '')] = P $t 'Name' '' }
    $colParId = @{}
    foreach ($c in $Colonnes) { $colParId[[string](P $c 'ID' '')] = $c }
    $res = foreach ($s in $Stockages) {
        $c = $colParId[[string](P $s 'ColumnID' '')]
        if (-not $c -or [int](P $c 'Type' 1) -eq 3) { continue }
        $nom = P $c 'ExplicitName' ''
        if (-not $nom) { $nom = P $c 'InferredName' '' }
        [pscustomobject]@{
            Table        = $nomTable[[string](P $c 'TableID' '')]
            Colonne      = $nom
            Cardinalite  = [int64](P $s 'Statistics_DistinctStates' 0)
            NombreLignes = [int64](P $s 'Statistics_RowCount' 0)
            ContientVide = P $s 'Statistics_HasNulls' ''
        }
    }
    return @($res | Sort-Object -Property @{ Expression = 'Cardinalite'; Descending = $true }, Table, Colonne)
}

# ==================================================================
# ETAPE 3 : DMV (dependances + statistiques VertiPaq)
# ==================================================================
if (-not $SkipDmv -and $port) {
    if (-not $asCtx) { $asCtx = Open-AsContext $port }
    if ($asCtx) {
        Write-Host "-> Extraction DMV ($($asCtx.Info))..." -ForegroundColor Cyan
        $dmvs = [ordered]@{
            'DMV_Dependances.csv'           = 'SELECT * FROM $SYSTEM.DISCOVER_CALC_DEPENDENCY'
            'DMV_Tables_NbLignes.csv'       = 'SELECT * FROM $SYSTEM.DISCOVER_STORAGE_TABLES'
            'DMV_Colonnes_Memoire.csv'      = 'SELECT * FROM $SYSTEM.DISCOVER_STORAGE_TABLE_COLUMN_SEGMENTS'
        }
        foreach ($k in $dmvs.Keys) {
            try {
                $out = Invoke-AsQuery $asCtx $dmvs[$k]
                if ($k -eq 'DMV_Dependances.csv') { $calcDep = $out }
                if ($k -eq 'DMV_Tables_NbLignes.csv') { $storageTables = $out }
                if ($k -eq 'DMV_Colonnes_Memoire.csv') { $segments = $out }
                Save $k $out | Out-Null
            } catch {
                Write-Host ("   KO  {0,-36} {1}" -f $k, $_.Exception.Message) -ForegroundColor DarkYellow
            }
        }

        # Taille des dictionnaires par colonne, pour Nettoyage_Objets.csv (etape
        # 5). Facultatif : sans elle, seul le poids des segments est compte.
        try { $colonnesStockage = Invoke-AsQuery $asCtx 'SELECT * FROM $SYSTEM.DISCOVER_STORAGE_TABLE_COLUMNS' }
        catch { Write-Host "   (taille des dictionnaires non lue : $($_.Exception.Message))" -ForegroundColor DarkGray }

        try {
            $card = Get-CardinaliteColonnes `
                (Invoke-AsQuery $asCtx 'SELECT [ColumnID], [Statistics_DistinctStates], [Statistics_RowCount], [Statistics_HasNulls] FROM $SYSTEM.TMSCHEMA_COLUMN_STORAGES') `
                (Invoke-AsQuery $asCtx 'SELECT [ID], [TableID], [ExplicitName], [InferredName], [Type] FROM $SYSTEM.TMSCHEMA_COLUMNS') `
                (Invoke-AsQuery $asCtx 'SELECT [ID], [Name] FROM $SYSTEM.TMSCHEMA_TABLES')
            Save 'DMV_Colonnes_Cardinalite.csv' $card | Out-Null
        } catch {
            Write-Host ("   KO  {0,-36} {1}" -f 'DMV_Colonnes_Cardinalite.csv', $_.Exception.Message) -ForegroundColor DarkYellow
        }

        # --- Volumetrie_Propre.csv : DISCOVER_STORAGE_TABLES melange les
        # lignes utilisateur avec les lignes internes VertiPaq (segments H$,
        # relations R$, mappages U$) sous la meme colonne ROWS_COUNT. Filtrer
        # et trier ici evite de confier ce tri au prompt IA (source d'erreur
        # d'inventaire documentee dans le prompt 3a).
        if ($storageTables) {
            try {
                # Nom de table lisible : DIMENSION_NAME (nom du modele) plutot
                # que TABLE_ID, qui porte un suffixe technique "Ventes (123)" et
                # ne se rapproche donc pas des noms de 01_Tables.csv. Une ligne
                # par table (la plus grande valeur si le moteur en renvoie plusieurs).
                # A VALIDER sur poste reel : colonnes DMV non verifiees ici.
                $cleanVol = @($storageTables | Where-Object {
                    $tid = [string](P $_ 'TABLE_ID' '')
                    $tid -and $tid -notmatch '^[HRU]\$'
                } | ForEach-Object {
                    $nomT = [string](P $_ 'DIMENSION_NAME' '')
                    if (-not $nomT) { $nomT = ([string](P $_ 'TABLE_ID' '')) -replace '\s\(\d+\)$', '' }
                    [pscustomobject]@{ Table = $nomT; NombreLignes = [int64](P $_ 'ROWS_COUNT' 0) }
                } | Group-Object Table | ForEach-Object {
                    [pscustomobject]@{ Table = $_.Name; NombreLignes = [int64](($_.Group | Measure-Object NombreLignes -Maximum).Maximum) }
                } | Sort-Object -Property NombreLignes -Descending)
                Save "Volumetrie_Propre.csv" $cleanVol | Out-Null
            } catch {
                Write-Host "   (Volumetrie_Propre.csv non produit : $($_.Exception.Message))" -ForegroundColor DarkYellow
            }
        }
        Close-AsContext $asCtx
    } else {
        Write-Host "-> DMV ignorees : ni ADOMD.NET ni le provider MSOLAP n'ont repondu." -ForegroundColor DarkYellow
        Write-Host "   Le graphe de dependances sera deduit du texte des expressions." -ForegroundColor DarkYellow
        # Diagnostic pour identifier la variante en cause sur un poste ou ce
        # correctif ne suffit pas (ex. poste d'entreprise) alors qu'il fonctionne ailleurs
        # (ex. variante Store) : chemins/DLL/providers essayes et raison de
        # chaque echec.
        if ($script:AsDiag -and $script:AsDiag.Count -gt 0) {
            Write-Host "   Diagnostic ADOMD/MSOLAP :" -ForegroundColor DarkYellow
            $script:AsDiag | ForEach-Object { Write-Host "      $_" -ForegroundColor DarkGray }
        }
    }
}

# ==================================================================
# ETAPE 4 : couche rapport (pages, visuels, mappage des champs)
# ==================================================================
# Le modele semantique ne contient pas la couche rapport. Elle est lue soit dans
# le .pbix (entree ZIP "Report/Layout", encodee en UTF-16 LE), soit dans un
# dossier .pbip (report.json classique, ou arborescence PBIR recente).

function Read-JsonSafe { param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $Text = $Text -replace '^\uFEFF',''
    try { return ($Text | ConvertFrom-Json -ErrorAction Stop) }
    catch {
        Add-Type -AssemblyName System.Web.Extensions
        $s = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $s.MaxJsonLength = [int]::MaxValue
        $s.RecursionLimit = 1000
        try { return (ConvertTo-PsTree $s.DeserializeObject($Text)) } catch { return $null }
    }
}

# Champ reference par une expression Column/Measure/HierarchyLevel (forme
# commune aux filtres et aux liaisons dynamiques de titre) : renvoie
# "Table.Champ", ou "" si illisible.
function Get-ExprField { param($e)
    foreach ($kind in @('Column','Measure','HierarchyLevel')) {
        $o = P $e $kind $null
        if ($null -eq $o) { continue }
        $ent = P (P (P $o 'Expression' $null) 'SourceRef' $null) 'Entity'
        $prp = P $o 'Property'
        if ($ent -or $prp) { return "$ent.$prp".Trim('.') }
    }
    return ""
}
# Champ porte par un filtre : renvoie "Table.Colonne" ou "" si illisible.
function Get-FilterField { param($f) return (Get-ExprField (P $f 'expression' $null)) }

# Litteral Power BI : "'Mon titre'" -> "Mon titre"
function Get-Literal { param($o)
    $v = P (P (P $o 'expr' $null) 'Literal' $null) 'Value'
    if ($v -is [string]) { return $v.Trim("'") }
    return ""
}

# "Sum(Table.Colonne)" / "Table.Mesure" -> "Table.Mesure"
function Normalize-QueryRef { param([string]$q)
    if (-not $q) { return "" }
    if ($q -match '^[A-Za-z]+\((?<i>.+)\)$') { return $Matches['i'] }
    return $q
}

# Pre-declarees pour que le Resume final puisse s'y referer meme si la couche
# rapport est absente, ignoree (-SkipReport) ou introuvable.
$rowPages  = @()
$rowVis    = @()
$rowBind   = @()
$rowFiltr  = @()
$rowUnused = @()
$usedRefs  = New-Object System.Collections.Generic.HashSet[string]
$srcDep    = ""
$graph     = @{}
$layout    = $null

if (-not $SkipReport) {

    $layout = $null
    $srcRapport = ""

    # --- 4a. Source : dossier .pbip explicite ---
    if ($PbipFolder -and (Test-Path $PbipFolder)) {
        $repDir = Get-ChildItem $PbipFolder -Directory -Filter "*.Report" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $repDir -and (Split-Path $PbipFolder -Leaf) -like "*.Report") { $repDir = Get-Item $PbipFolder }
        if ($repDir) {
            $legacy = Join-Path $repDir.FullName "report.json"
            $pbirIdx = Join-Path $repDir.FullName "definition\pages\pages.json"
            if (Test-Path $legacy) {
                $layout = Read-JsonSafe ([System.IO.File]::ReadAllText($legacy, [System.Text.Encoding]::UTF8))
                $srcRapport = $legacy
            } elseif (Test-Path $pbirIdx) {
                # Format PBIR : une page par dossier, un visuel par dossier
                $pagesDir = Split-Path $pbirIdx -Parent
                $secs = foreach ($pd in (Get-ChildItem $pagesDir -Directory)) {
                    $pj = Join-Path $pd.FullName "page.json"
                    if (-not (Test-Path $pj)) { continue }
                    $pg = Read-JsonSafe ([System.IO.File]::ReadAllText($pj, [System.Text.Encoding]::UTF8))
                    $vcs = foreach ($vd in (Get-ChildItem (Join-Path $pd.FullName "visuals") -Directory -ErrorAction SilentlyContinue)) {
                        $vj = Join-Path $vd.FullName "visual.json"
                        if (-not (Test-Path $vj)) { continue }
                        Read-JsonSafe ([System.IO.File]::ReadAllText($vj, [System.Text.Encoding]::UTF8))
                    }
                    [pscustomobject]@{ name = (P $pg 'name'); displayName = (P $pg 'displayName'); ordinal = (P $pg 'ordinal')
                                       width = (P $pg 'width'); height = (P $pg 'height'); _pbir = $true; visualContainers = @($vcs) }
                }
                $layout = [pscustomobject]@{ sections = @($secs); _pbir = $true }
                $srcRapport = $pagesDir
            }
        }
        if (-not $layout) { Write-Host "-> Dossier .pbip : structure rapport non reconnue." -ForegroundColor DarkYellow }
    }

    # --- 4b. Source : Cache local TempSaves (Contournement OneDrive) ou fichier .pbix ---
    if (-not $layout) {
        # 1. Cache local TempSaves de Power BI Desktop (evite les verrous
        #    OneDrive/SharePoint sur le .pbix ouvert). Seulement quand le modele
        #    vient de l'instance ouverte (jamais en mode -BimPath, ou le cache
        #    n'a aucun lien avec le .bim fourni) et seulement si toutes les
        #    tables qu'il reference existent dans le modele : le dossier le plus
        #    recent peut appartenir a un autre rapport (plusieurs fenetres, cache
        #    d'une session precedente). Meme principe que la decision 004 : une
        #    couche rapport devinee fausserait 24_Champs_NonUtilises.csv.
        if (-not $PbixPath -and -not $PSBoundParameters.ContainsKey('BimPath')) {
            $tempDirs = @()
            foreach ($racineTs in @('Microsoft\Power BI Desktop\TempSaves', 'Microsoft\Power BI Desktop SSRS\TempSaves')) {
                $ts = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) $racineTs
                if (Test-Path $ts) { $tempDirs += @(Get-ChildItem -Path $ts -Directory -ErrorAction SilentlyContinue) }
            }
            $LatestTempDir = $tempDirs | Where-Object { Test-Path (Join-Path $_.FullName "Report\Layout") } |
                             Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($LatestTempDir) {
                $LayoutFilePath = Join-Path $LatestTempDir.FullName "Report\Layout"
                try {
                    $sr = New-Object System.IO.StreamReader($LayoutFilePath, [System.Text.Encoding]::Unicode, $true)
                    $texteCache = $sr.ReadToEnd()
                    $sr.Close()
                    $nomsModele = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
                    foreach ($t in $tables) { [void]$nomsModele.Add([string]$t.name) }
                    # "Entity":"Table" (ou \"Entity\":\"Table\" dans les config imbriquees).
                    $entites = @([regex]::Matches($texteCache, '\\?"Entity\\?"\s*:\s*\\?"((?:[^"\\]|\\.)+?)\\?"') |
                                 ForEach-Object { $v = $_.Groups[1].Value; try { [regex]::Unescape($v) } catch { $v } } |
                                 Sort-Object -Unique)
                    $inconnues = @($entites | Where-Object { -not $nomsModele.Contains($_) })
                    # "queryRef":"Table.Champ" (ou "Sum(Table.Champ)") : la table doit
                    # etre un prefixe connu (un nom de table peut contenir un point).
                    $refs = @([regex]::Matches($texteCache, '\\?"queryRef\\?"\s*:\s*\\?"((?:[^"\\]|\\.)+?)\\?"') |
                              ForEach-Object { $v = $_.Groups[1].Value; try { Normalize-QueryRef ([regex]::Unescape($v)) } catch { $v } } |
                              Sort-Object -Unique)
                    foreach ($r in $refs) {
                        $connu = $false
                        foreach ($n in $nomsModele) { if ($r.StartsWith("$n.", [System.StringComparison]::OrdinalIgnoreCase)) { $connu = $true; break } }
                        if (-not $connu) { $inconnues += $r }
                    }
                    if (($entites.Count + $refs.Count) -gt 0 -and $inconnues.Count -eq 0) {
                        $layout = Read-JsonSafe $texteCache
                        if ($layout) {
                            $srcRapport = "Cache_Local_PowerBI"
                            Write-Host "-> Lecture de la couche rapport depuis le cache local de Power BI Desktop" -ForegroundColor Cyan
                        }
                    } else {
                        Write-Host "-> Cache local ignore : il ne correspond pas au modele exporte (repli sur le .pbix)." -ForegroundColor DarkYellow
                    }
                } catch {
                    Write-Host "   Lecture cache impossible : $($_.Exception.Message)" -ForegroundColor DarkYellow
                }
            }
        }

        # 2. Repli classique : si le cache a echoue ou si on a fourni un -PbixPath hors-ligne
        if (-not $layout) {
            if (-not $PbixPath) {
                try {
                    $cl = (Get-CimInstance Win32_Process -Filter "Name='PBIDesktop.exe'" -ErrorAction SilentlyContinue |
                           Where-Object { $_.CommandLine -match '\.pbix' } | Select-Object -First 1).CommandLine
                    if ($cl -match '"(?<p>[^"]+\.pbix)"') { $PbixPath = $Matches['p'] }
                    elseif ($cl -match '(?<p>[A-Za-z]:\\[^"]+\.pbix)') { $PbixPath = $Matches['p'] }
                } catch { }
            }
            if (-not $PbixPath) {
                $rec = Join-Path $env:APPDATA "Microsoft\Windows\Recent"
                $lnk = Get-ChildItem $rec -Filter "*.pbix.lnk" -ErrorAction SilentlyContinue |
                       Where-Object { [System.IO.Path]::GetFileNameWithoutExtension($_.BaseName) -eq $ReportName } |
                       Sort-Object LastWriteTime -Descending | Select-Object -First 1
                if ($lnk) {
                    try {
                        $t = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk.FullName).TargetPath
                        if ($t -and (Test-Path $t)) { $PbixPath = $t }
                    } catch { }
                }
            }
            if (-not $PbixPath) {
                $PbixPath = Find-PbixParNom $ReportName
                if ($PbixPath) { Write-Host "-> .pbix trouve par nom : $PbixPath" -ForegroundColor DarkGray }
            }

            if ($PbixPath -and -not $PSBoundParameters.ContainsKey('PbixPath')) {
                $nomPbix = [System.IO.Path]::GetFileNameWithoutExtension($PbixPath)
                if ((Get-SafeName $nomPbix) -ne $ReportName) {
                    Write-Host "-> Couche rapport ignoree : le .pbix detecte ne correspond pas au modele." -ForegroundColor DarkYellow
                    $PbixPath = ""
                }
            }

            if ($PbixPath -and (Test-Path $PbixPath)) {
                Write-Host "-> Lecture de la couche rapport : $(Split-Path $PbixPath -Leaf)" -ForegroundColor Cyan
                try {
                    Add-Type -AssemblyName System.IO.Compression -ErrorAction SilentlyContinue
                    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
                    $fs  = [System.IO.File]::Open($PbixPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                    $zip = New-Object System.IO.Compression.ZipArchive($fs, 'Read')
                    $entry = $zip.Entries | Where-Object { $_.FullName -eq 'Report/Layout' } | Select-Object -First 1
                    if ($entry) {
                        $sr = New-Object System.IO.StreamReader($entry.Open(), [System.Text.Encoding]::Unicode, $true)
                        $layout = Read-JsonSafe $sr.ReadToEnd()
                        $sr.Close()
                        $srcRapport = $PbixPath
                    } else {
                        Write-Host "   Entree Report/Layout absente du .pbix." -ForegroundColor DarkYellow
                    }
                    $zip.Dispose(); $fs.Close()
                } catch {
                    Write-Host "   Lecture impossible : $($_.Exception.Message)" -ForegroundColor DarkYellow
                }
            } else {
                Write-Host "-> Couche rapport ignoree : .pbix introuvable ou illisible via OneDrive." -ForegroundColor DarkYellow
            }
        }
    }

    # --- 4c. Mise a plat ---
    if ($layout) {
        $isPbir   = [bool](P $layout '_pbir' $false)
        $rowPages = New-Object System.Collections.Generic.List[object]
        $rowVis   = New-Object System.Collections.Generic.List[object]
        $rowBind  = New-Object System.Collections.Generic.List[object]
        $rowFiltr = New-Object System.Collections.Generic.List[object]
        $usedRefs = New-Object System.Collections.Generic.HashSet[string]

        # Filtres au niveau rapport
        foreach ($f in @(Read-JsonSafe (P $layout 'filters'))) {
            $champFiltre = Get-FilterField $f
            # Un champ filtrant (notamment une mesure) est un usage reel, meme
            # sans etre pose dans un visuel : sinon 24_Champs_NonUtilises.csv le
            # classe a tort comme supprimable (angle mort documente dans
            # docs/PROMPTS.md).
            if ($champFiltre) { [void]$usedRefs.Add($champFiltre) }
            $rowFiltr.Add([pscustomobject]@{ Niveau='Rapport'; Page=''; Visuel=''
                Champ = $champFiltre
                Type  = P $f 'type'; Etat = P $f 'howCreated' })
        }

        $iPage = 0
        foreach ($s in @(P $layout 'sections' @())) {
            $iPage++
            $pageNom = P $s 'displayName'
            if (-not $pageNom) { $pageNom = P $s 'name' }
            $vcs = @(P $s 'visualContainers' @())

            $rowPages.Add([pscustomobject]@{
                Ordre       = (P $s 'ordinal' $iPage)
                Page        = $pageNom
                NomInterne  = P $s 'name'
                Largeur     = P $s 'width'
                Hauteur     = P $s 'height'
                NbVisuels   = $vcs.Count
                Masquee     = ((P (Read-JsonSafe (P $s 'config')) 'visibility' 0) -ne 0)
            })

            foreach ($f in @(Read-JsonSafe (P $s 'filters'))) {
                $champFiltre = Get-FilterField $f
                if ($champFiltre) { [void]$usedRefs.Add($champFiltre) }
                $rowFiltr.Add([pscustomobject]@{ Niveau='Page'; Page=$pageNom; Visuel=''
                    Champ = $champFiltre
                    Type  = P $f 'type'; Etat = P $f 'howCreated' })
            }

            foreach ($vc in $vcs) {
                if ($isPbir) {
                    $pos   = P $vc 'position' $null
                    $vis   = P $vc 'visual' $null
                    $vid   = P $vc 'name'
                    $vtype = P $vis 'visualType'
                    $x = P $pos 'x'; $y = P $pos 'y'; $z = P $pos 'z'; $w = P $pos 'width'; $h = P $pos 'height'
                    $titre = ""
                    $tObj  = @(P (P $vis 'objects' $null) 'title' @())
                    if ($tObj.Count -gt 0) {
                        $tTxt = (P $tObj[0] 'properties' $null).text
                        $titre = Get-Literal $tTxt
                        if (-not $titre) {
                            # Titre dynamique (lie a une mesure/colonne plutot qu'a un
                            # texte fixe) : le champ ne remonte dans aucune projection,
                            # donc sans ceci il serait vu a tort comme non utilise.
                            $champTitre = Get-ExprField (P $tTxt 'expr' $null)
                            if ($champTitre) { [void]$usedRefs.Add($champTitre); $titre = "(titre dynamique : $champTitre)" }
                        }
                    }
                    $qs = P (P $vis 'query' $null) 'queryState' $null
                } else {
                    $cfg   = Read-JsonSafe (P $vc 'config')
                    $sv    = P $cfg 'singleVisual' $null
                    $grp   = P $cfg 'singleVisualGroup' $null
                    $vid   = P $cfg 'name'
                    $vtype = if ($sv) { P $sv 'visualType' } elseif ($grp) { 'group' } else { '' }
                    $x = P $vc 'x'; $y = P $vc 'y'; $z = P $vc 'z'; $w = P $vc 'width'; $h = P $vc 'height'
                    $titre = ""
                    # BUG PREEXISTANT CORRIGE : un appel P(...) surnumeraire ici
                    # enveloppait le tableau de titre dans un appel P supplementaire,
                    # qui retombait systematiquement sur "" -- le titre (fixe ou
                    # dynamique) n'etait donc jamais lu sur ce chemin (.pbix /
                    # report.json classique). VERIFIE sur fixture synthetique.
                    $tObj = @(P (P $sv 'vcObjects' $null) 'title' @())
                    if ($tObj.Count -gt 0) {
                        $tTxt = (P $tObj[0] 'properties' $null).text
                        $titre = Get-Literal $tTxt
                        if (-not $titre) {
                            # Titre dynamique : voir commentaire equivalent dans la
                            # branche PBIR ci-dessus.
                            $champTitre = Get-ExprField (P $tTxt 'expr' $null)
                            if ($champTitre) { [void]$usedRefs.Add($champTitre); $titre = "(titre dynamique : $champTitre)" }
                        }
                    }
                    if (-not $titre -and $grp) { $titre = P $grp 'displayName' }
                    $qs = P $sv 'projections' $null
                }

                $nbChamps = 0
                if ($qs) {
                    foreach ($role in $qs.PSObject.Properties) {
                        # Legacy : role -> [projections]. PBIR : role -> { projections: [...] }
                        $projs = $role.Value
                        $sub = P $projs 'projections' $null
                        if ($sub) { $projs = $sub }
                        foreach ($proj in @($projs)) {
                            $qref = P $proj 'queryRef'
                            if (-not $qref) { $qref = P (P $proj 'field' $null) 'NativeQueryRef' }
                            if (-not $qref) { continue }
                            $norm = Normalize-QueryRef $qref
                            [void]$usedRefs.Add($norm)
                            $nbChamps++
                            $tbl = ""; $chp = $norm
                            if ($norm -match '^(?<t>[^.]+)\.(?<c>.+)$') { $tbl = $Matches['t']; $chp = $Matches['c'] }
                            $rowBind.Add([pscustomobject]@{
                                Page = $pageNom; Visuel = $(if ($titre) { $titre } else { $vid }); TypeVisuel = $vtype
                                Role = $role.Name; Table = $tbl; Champ = $chp; QueryRef = $qref
                            })
                        }
                    }
                }

                $rowVis.Add([pscustomobject]@{
                    Page = $pageNom; Visuel = $(if ($titre) { $titre } else { $vid }); TypeVisuel = $vtype
                    NomInterne = $vid; X = $x; Y = $y; Z = $z; Largeur = $w; Hauteur = $h; NbChamps = $nbChamps
                })

                foreach ($f in @(Read-JsonSafe (P $vc 'filters'))) {
                    $champFiltre = Get-FilterField $f
                    if ($champFiltre) { [void]$usedRefs.Add($champFiltre) }
                    $rowFiltr.Add([pscustomobject]@{ Niveau='Visuel'; Page=$pageNom; Visuel=$(if ($titre) { $titre } else { $vid })
                        Champ = $champFiltre
                        Type  = P $f 'type'; Etat = P $f 'howCreated' })
                }
            }
        }

        Save "20_Pages.csv"          $rowPages | Out-Null
        Save "21_Visuels.csv"        $rowVis   | Out-Null
        Save "22_Champs_Visuels.csv" $rowBind  | Out-Null
        if (-not (Save "23_Filtres.csv" $rowFiltr)) { $vides.Add("filtres de rapport") }

        # --- 4d. Objets du modele reellement inutilises ---
        #
        # La question utile n'est pas "cet objet est-il cite quelque part ?" mais
        # "est-il atteignable depuis un visuel ?". On construit donc un graphe de
        # dependances, puis on propage l'usage depuis les racines.
        #
        # Source primaire : DISCOVER_CALC_DEPENDENCY (calculee par le moteur,
        # qualifiee par table, insensible aux commentaires et aux litteraux,
        # couvre RLS, calculation items et tables calculees).
        # Repli hors connexion : analyse textuelle des expressions, apres
        # suppression des commentaires et des chaines.

        $K = { param([string]$t, [string]$o) return ("$t|$o").ToLowerInvariant() }

        $graph  = @{}   # cle -> HashSet des cles dont elle depend
        $roots  = New-Object System.Collections.Generic.HashSet[string]
        $srcDep = ""

        function Add-Edge { param($g, [string]$from, [string]$to)
            if (-not $from -or -not $to -or $from -eq $to) { return }
            if (-not $g.ContainsKey($from)) { $g[$from] = New-Object System.Collections.Generic.HashSet[string] }
            [void]$g[$from].Add($to)
        }

        # Racines "structurelles" : un objet peut etre indispensable au modele
        # sans jamais apparaitre dans un visuel ni dans une expression DAX (ex.
        # colonne technique servant uniquement de cle de relation). $rootMotifs
        # garde la raison de chaque racine directe pour la colonne Motif du CSV.
        $rootMotifs = @{}   # cle -> HashSet des motifs ('relation','tri','hierarchie','RLS','visuel','table de dates','categorie temporelle')
        function Add-Root { param([string]$key, [string]$motif)
            if (-not $key) { return }
            [void]$roots.Add($key)
            if (-not $rootMotifs.ContainsKey($key)) { $rootMotifs[$key] = New-Object System.Collections.Generic.HashSet[string] }
            [void]$rootMotifs[$key].Add($motif)
        }

        if ($calcDep -and @($calcDep).Count -gt 0) {
            $srcDep = "DMV"
            foreach ($d in $calcDep) {
                $ot = [string](P $d 'OBJECT_TYPE')
                $from = & $K ([string](P $d 'TABLE')) ([string](P $d 'OBJECT'))
                $to   = & $K ([string](P $d 'REFERENCED_TABLE')) ([string](P $d 'REFERENCED_OBJECT'))
                Add-Edge $graph $from $to
                # La securite au niveau des lignes est un usage legitime : ses
                # dependances sont des racines au meme titre que les visuels.
                if ($ot -eq 'ROWS_ALLOWED') { Add-Root $to 'RLS' }
            }
        } else {
            $srcDep = "Analyse textuelle"
            # Retrait des commentaires puis des litteraux, dans cet ordre.
            function Clear-Dax { param([string]$x)
                if (-not $x) { return "" }
                $x = [regex]::Replace($x, '/\*.*?\*/', ' ', 'Singleline')
                $x = [regex]::Replace($x, '(//|--).*?$', ' ', 'Multiline')
                $x = [regex]::Replace($x, '"(?:[^"]|"")*"', ' ')
                return $x
            }
            # Index des noms d'objets pour resoudre les references non qualifiees.
            $idxMeas = @{}; $idxCol = @{}
            foreach ($t in $tables) {
                foreach ($m in @(P $t 'measures' @())) { $idxMeas[$m.name.ToLowerInvariant()] = (& $K $t.name $m.name) }
                foreach ($c in @(P $t 'columns'  @())) {
                    $kk = $c.name.ToLowerInvariant()
                    if (-not $idxCol.ContainsKey($kk)) { $idxCol[$kk] = New-Object System.Collections.Generic.List[string] }
                    $idxCol[$kk].Add((& $K $t.name $c.name))
                }
            }
            $scan = {
                param($ownerKey, $expr, $ownerTable)
                $txt = Clear-Dax $expr
                if (-not $txt) { return }
                # 'Table'[Objet] ou Table[Objet] : reference qualifiee.
                foreach ($mm in [regex]::Matches($txt, "'(?<t>[^']+)'\[(?<o>[^\]]+)\]|(?<t2>[A-Za-z_][\w]*)\[(?<o2>[^\]]+)\]")) {
                    $tt = if ($mm.Groups['t'].Success) { $mm.Groups['t'].Value } else { $mm.Groups['t2'].Value }
                    $oo = if ($mm.Groups['o'].Success) { $mm.Groups['o'].Value } else { $mm.Groups['o2'].Value }
                    Add-Edge $graph $ownerKey (& $K $tt $oo)
                }
                # [Objet] seul : mesure si le nom existe, sinon colonne de la table porteuse.
                foreach ($mm in [regex]::Matches($txt, "(?<![\w'\]])\[(?<o>[^\]]+)\]")) {
                    $oo = $mm.Groups['o'].Value.ToLowerInvariant()
                    if ($idxMeas.ContainsKey($oo)) { Add-Edge $graph $ownerKey $idxMeas[$oo]; continue }
                    $own = (& $K $ownerTable $mm.Groups['o'].Value)
                    if ($idxCol.ContainsKey($oo)) {
                        if ($idxCol[$oo] -contains $own) { Add-Edge $graph $ownerKey $own }
                        elseif ($idxCol[$oo].Count -eq 1) { Add-Edge $graph $ownerKey $idxCol[$oo][0] }
                    }
                }
            }
            foreach ($t in $tables) {
                foreach ($m in @(P $t 'measures' @())) { & $scan (& $K $t.name $m.name) (E (P $m 'expression')) $t.name }
                foreach ($c in @(P $t 'columns'  @())) { & $scan (& $K $t.name $c.name) (E (P $c 'expression')) $t.name }
                $cg = P $t 'calculationGroup' $null
                if ($cg) { foreach ($ci in @(P $cg 'calculationItems' @())) { & $scan (& $K $t.name $ci.name) (E (P $ci 'expression')) $t.name } }
            }
            # RLS : racines.
            foreach ($r in @(P $mdl 'roles' @())) {
                foreach ($tp in @(P $r 'tablePermissions' @())) {
                    $rk = & $K "RLS" "$($r.name)/$(P $tp 'name')"
                    & $scan $rk (E (P $tp 'filterExpression')) (P $tp 'name')
                    Add-Root $rk 'RLS'
                }
            }
        }

        # Racines structurelles : relations, tri, hierarchies, tables/colonnes
        # de dates. Aucune de ces trois-la n'apparait forcement dans un visuel
        # ou une expression DAX, mais les retirer casse le modele (bug corrige :
        # des colonnes de relation comme Absences[Matricule] ressortaient a tort
        # "Supprimable" faute d'etre une racine du graphe).
        foreach ($r in @(P $mdl 'relationships' @())) {
            Add-Root (& $K (P $r 'fromTable') (P $r 'fromColumn')) 'relation'
            Add-Root (& $K (P $r 'toTable')   (P $r 'toColumn'))   'relation'
        }
        foreach ($t in $tables) {
            foreach ($c in @(P $t 'columns' @())) {
                $sbc = P $c 'sortByColumn' $null
                if ($sbc) { Add-Root (& $K $t.name $sbc) 'tri' }
            }
            foreach ($h in @(P $t 'hierarchies' @())) {
                foreach ($l in @(P $h 'levels' @())) {
                    $lc = P $l 'column' $null
                    if ($lc) { Add-Root (& $K $t.name $lc) 'hierarchie' }
                }
            }
            # Table marquee "table de dates" (Table.DataCategory = "Time") :
            # ses colonnes, y compris techniques (numeros de mois, etc.), sont
            # utilisees par la hierarchie de dates integree meme sans lien
            # explicite dans le modele ni pose dans un visuel.
            if (([string](P $t 'dataCategory' '')).Trim() -ieq 'Time') {
                foreach ($c in @(P $t 'columns' @())) { Add-Root (& $K $t.name $c.name) 'table de dates' }
            }
            # Colonnes dont le DataCategory releve de la taxonomie date/heure
            # Power BI (Year, Quarter, Month, Day, ...), meme hors table de
            # dates marquee comme telle.
            foreach ($c in @(P $t 'columns' @())) {
                $dc = [string](P $c 'dataCategory' '')
                if ($dc -match '(?i)^(year|years|quarter|quarters|month|months|day|days|date|dates|time|paddeddatetabledates)$') {
                    Add-Root (& $K $t.name $c.name) 'categorie temporelle'
                }
            }
        }

        # Racines : tout champ pose dans un visuel.
        foreach ($ref in $usedRefs) {
            if ($ref -match '^(?<t>[^.]+)\.(?<o>.+)$') { Add-Root (& $K $Matches['t'] $Matches['o']) 'visuel' }
        }

        # Propagation : si A est utilise, tout ce dont A depend l'est aussi.
        $reach = New-Object System.Collections.Generic.HashSet[string]
        $queue = New-Object System.Collections.Generic.Queue[string]
        foreach ($r in $roots) { if ($reach.Add($r)) { $queue.Enqueue($r) } }
        while ($queue.Count -gt 0) {
            $cur = $queue.Dequeue()
            if (-not $graph.ContainsKey($cur)) { continue }
            foreach ($nxt in $graph[$cur]) { if ($reach.Add($nxt)) { $queue.Enqueue($nxt) } }
        }

        # Verdict par objet non pose directement dans un visuel.
        $rowUnused = New-Object System.Collections.Generic.List[object]
        foreach ($t in $tables) {
            $objs = @()
            foreach ($m in @(P $t 'measures' @())) { $objs += ,@('Mesure',  $m.name, (P $m 'isHidden' $false)) }
            foreach ($c in @(P $t 'columns'  @())) {
                if ((P $c 'type' 'data') -eq 'rowNumber') { continue }
                $objs += ,@('Colonne', $c.name, (P $c 'isHidden' $false))
            }
            foreach ($o in $objs) {
                $key = & $K $t.name $o[1]
                $direct = $usedRefs.Contains("$($t.name).$($o[1])")
                if ($direct) { continue }
                $atteignable = $reach.Contains($key)
                $appelants = @($graph.Keys | Where-Object { $graph[$_].Contains($key) }).Count
                $verdict = if ($atteignable) { 'Intermediaire - conserver' }
                           elseif ($appelants -gt 0) { 'Chaine morte - a verifier' }
                           else { 'Supprimable' }
                # Motif : pourquoi l'objet est retenu. Racine directe (relation,
                # tri, hierarchie, RLS, visuel, table de dates, categorie
                # temporelle) sinon simple dependance transitive d'une racine.
                $motif = ""
                if ($atteignable) {
                    if ($rootMotifs.ContainsKey($key)) { $motif = (@($rootMotifs[$key]) | Sort-Object) -join ', ' }
                    else { $motif = 'dependance DAX' }
                }
                $rowUnused.Add([pscustomobject]@{
                    Type                = $o[0]
                    Table               = $t.name
                    Objet               = $o[1]
                    PoseDansVisuel      = $false
                    AtteignableDepuisVisuel = $atteignable
                    NbAppelantsDirects  = $appelants
                    Verdict             = $verdict
                    Motif               = $motif
                    Masque              = $o[2]
                    SourceAnalyse       = $srcDep
                })
            }
        }
        $rowUnused = $rowUnused | Sort-Object @{e={ @('Supprimable','Chaine morte - a verifier','Intermediaire - conserver').IndexOf($_.Verdict) }}, Table, Objet
        Save "24_Champs_NonUtilises.csv" $rowUnused | Out-Null
        if ($srcDep -eq "Analyse textuelle") {
            Write-Host "   (dependances deduites du texte : DMV indisponible, verdicts a confirmer)" -ForegroundColor DarkYellow
        }

        # --- 4e. JSON rapport pour agents IA ---
        $docRep = [ordered]@{
            '$schema'   = 'powerbi-report-layer/1.0'
            reportName  = $ReportName
            source      = $(if ($srcRapport) { Split-Path $srcRapport -Leaf } else { '' })
            generatedAt = (Get-Date -Format 'o')
            summary     = [ordered]@{ pages = $rowPages.Count; visuals = $rowVis.Count; boundFields = $usedRefs.Count }
            pages = @(foreach ($pg in $rowPages) {
                [ordered]@{
                    name    = $pg.Page
                    ordinal = $pg.Ordre
                    hidden  = $pg.Masquee
                    visuals = @(foreach ($v in ($rowVis | Where-Object { $_.Page -eq $pg.Page })) {
                        [ordered]@{
                            title    = $v.Visuel
                            type     = $v.TypeVisuel
                            position = [ordered]@{ x = $v.X; y = $v.Y; width = $v.Largeur; height = $v.Hauteur }
                            fields   = @(foreach ($b in ($rowBind | Where-Object { $_.Page -eq $pg.Page -and $_.Visuel -eq $v.Visuel })) {
                                [ordered]@{ role = $b.Role; table = $b.Table; field = $b.Champ }
                            })
                        }
                    })
                }
            })
        }
        $repOut = Join-Path $OutputFolder "$ReportName.report.json"
        $txtRep = $docRep | ConvertTo-Json -Depth 12 -Compress
        $txtRep = [regex]::Replace($txtRep, '(?<!\\)\\u(?<c>[0-9a-fA-F]{4})', { param($m) [char][int]::Parse($m.Groups['c'].Value, 'HexNumber') })
        $txtRep = Format-JsonLeger $txtRep
        [System.IO.File]::WriteAllText($repOut, $txtRep, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host ("   OK  {0,-36} {1,5:N0} Ko" -f "$ReportName.report.json", ((Get-Item $repOut).Length / 1KB)) -ForegroundColor DarkGray
    }
}

# ==================================================================
# ETAPE 5 : fichiers prepares pour l'IA (le script calcule, l'IA redige)
# ==================================================================
# Meme principe que les decisions 017 et 019 : tout ce qui est calcul
# (sommes de tailles, comptages, jointures entre fichiers) est fait ici, de
# facon deterministe. Les prompts n'ont plus qu'a lire et prioriser.
# Chaque fichier est non bloquant : un echec n'interrompt pas l'export.

function Get-NomStockage { param([string]$n) return ($n -replace '\s\(\d+\)$', '') }

# Poids memoire (octets) par colonne, cle "table|colonne" en minuscules :
# segments de donnees + dictionnaire + hierarchie d'attribut.
# A VALIDER sur poste reel : noms de colonnes DMV (DIMENSION_NAME, COLUMN_ID,
# USED_SIZE, ATTRIBUTE_NAME, DICTIONARY_SIZE) non verifies sur ce depot.
function Get-MemoireParColonne { param($Segments, $ColonnesStockage)
    $res = @{}
    $ajout = { param([string]$t, [string]$c, [string]$champ, [double]$v)
        if (-not $t -or -not $c -or $c -like 'RowNumber-*') { return }
        $k = ("$t|$c").ToLowerInvariant()
        if (-not $res.ContainsKey($k)) { $res[$k] = @{ Donnees = 0.0; Dictionnaire = 0.0; Hierarchie = 0.0 } }
        $res[$k][$champ] = $res[$k][$champ] + $v
    }
    foreach ($s in @($Segments)) {
        if ($null -eq $s) { continue }
        $tid    = [string](P $s 'TABLE_ID' '')
        $taille = [double](P $s 'USED_SIZE' 0)
        if ($tid -match '^H\$(?<t>.+?)\s\(\d+\)\$(?<c>.+?)\s\(\d+\)$') { & $ajout $Matches['t'] $Matches['c'] 'Hierarchie' $taille; continue }
        if ($tid -match '^[HRU]\$') { continue }
        $t = [string](P $s 'DIMENSION_NAME' ''); if (-not $t) { $t = Get-NomStockage $tid }
        & $ajout $t (Get-NomStockage ([string](P $s 'COLUMN_ID' ''))) 'Donnees' $taille
    }
    foreach ($c in @($ColonnesStockage)) {
        if ($null -eq $c) { continue }
        if ([string](P $c 'TABLE_ID' '') -match '^[HRU]\$') { continue }
        if ([string](P $c 'COLUMN_TYPE' 'BASIC_DATA') -ne 'BASIC_DATA') { continue }
        $n = [string](P $c 'ATTRIBUTE_NAME' ''); if (-not $n) { $n = Get-NomStockage ([string](P $c 'COLUMN_ID' '')) }
        & $ajout ([string](P $c 'DIMENSION_NAME' '')) $n 'Dictionnaire' ([double](P $c 'DICTIONARY_SIZE' 0))
    }
    return $res
}

# Une ligne par colonne et par mesure du modele : verdict d'usage, poids,
# cardinalite. Remplace, pour l'IA, le croisement de 24_Champs_NonUtilises,
# DMV_Colonnes_Memoire, DMV_Colonnes_Cardinalite et 02_Colonnes.
function Get-NettoyageObjets { param($Tables, $Unused, [bool]$AvecRapport, $Memoire, $Card, [string]$Source)
    $verd = @{}
    foreach ($u in @($Unused)) { if ($u) { $verd[("$($u.Table)|$($u.Objet)").ToLowerInvariant()] = $u } }
    $cardIdx = @{}
    foreach ($c in @($Card)) { if ($c) { $cardIdx[("$($c.Table)|$($c.Colonne)").ToLowerInvariant()] = $c } }
    $ordre = @('Supprimable', 'Chaine morte - a verifier', 'Non calcule (couche rapport absente)', 'Intermediaire - conserver', 'Utilise dans un visuel')
    $rows = foreach ($t in $Tables) {
        $objs = @()
        foreach ($c in @(P $t 'columns' @())) {
            if ((P $c 'type' 'data') -eq 'rowNumber') { continue }
            $objs += ,@('Colonne', [string]$c.name, (P $c 'isHidden' $false), (P $c 'dataType'), ((P $c 'type' 'data') -eq 'calculated'))
        }
        foreach ($m in @(P $t 'measures' @())) { $objs += ,@('Mesure', [string]$m.name, (P $m 'isHidden' $false), '', $false) }
        foreach ($o in $objs) {
            $k = ("$($t.name)|$($o[1])").ToLowerInvariant()
            if ($verd.ContainsKey($k)) { $v = $verd[$k].Verdict; $motif = $verd[$k].Motif }
            elseif ($AvecRapport)      { $v = 'Utilise dans un visuel'; $motif = 'visuel' }
            else                       { $v = 'Non calcule (couche rapport absente)'; $motif = '' }
            $taille = ''
            if ($o[0] -eq 'Colonne' -and $Memoire -and $Memoire.ContainsKey($k)) {
                $mm = $Memoire[$k]; $taille = [math]::Round(($mm.Donnees + $mm.Dictionnaire + $mm.Hierarchie) / 1KB, 1)
            }
            $cd = $cardIdx[$k]
            [pscustomobject]@{
                Type          = $o[0]
                Table         = $t.name
                Objet         = $o[1]
                Verdict       = $v
                Motif         = $motif
                Masque        = [bool]$o[2]
                TailleKo      = $taille
                Cardinalite   = if ($cd) { $cd.Cardinalite } else { '' }
                NbLignes      = if ($cd) { $cd.NombreLignes } else { '' }
                DataType      = $o[3]
                Calculee      = [bool]$o[4]
                SourceAnalyse = $Source
            }
        }
    }
    return @($rows | Sort-Object @{ Expression = { $ordre.IndexOf($_.Verdict) } },
                                 @{ Expression = { if ($_.TailleKo -eq '') { -1 } else { [double]$_.TailleKo } }; Descending = $true },
                                 Table, Objet)
}

# Une ligne par colonne et par mesure : nombre d'objets qui l'utilisent et
# leur liste. $Aretes : objets { Appelant = libelle ; Cle = "table|objet" }.
function Get-DependancesObjets { param($Tables, $Aretes, [string]$Source)
    $app = @{}
    foreach ($a in @($Aretes)) {
        if ($null -eq $a) { continue }
        if (-not $app.ContainsKey($a.Cle)) { $app[$a.Cle] = New-Object System.Collections.Generic.HashSet[string] }
        [void]$app[$a.Cle].Add($a.Appelant)
    }
    $rows = foreach ($t in $Tables) {
        $objs = @()
        foreach ($c in @(P $t 'columns' @())) { if ((P $c 'type' 'data') -ne 'rowNumber') { $objs += ,@('Colonne', [string]$c.name) } }
        foreach ($m in @(P $t 'measures' @())) { $objs += ,@('Mesure', [string]$m.name) }
        foreach ($o in $objs) {
            $k = ("$($t.name)|$($o[1])").ToLowerInvariant()
            $soi = "$($t.name)[$($o[1])]"
            $liste = @(if ($app.ContainsKey($k)) { $app[$k] | Where-Object { $_ -ne $soi } | Sort-Object })
            $txt = ($liste | Select-Object -First 15) -join ', '
            if ($liste.Count -gt 15) { $txt += " + $($liste.Count - 15) autres" }
            [pscustomobject]@{ Type = $o[0]; Table = $t.name; Objet = $o[1]; NbAppelants = $liste.Count; Appelants = $txt; SourceAnalyse = $Source }
        }
    }
    return @($rows | Sort-Object @{ Expression = 'NbAppelants'; Descending = $true }, Table, Objet)
}

# Aretes de dependance : DMV si disponible, sinon graphe deduit du texte des
# expressions (construit a l'etape 4, uniquement avec une couche rapport).
function Get-AretesDependances { param($CalcDep, $Graph, $Tables)
    $aretes = New-Object System.Collections.Generic.List[object]
    if ($CalcDep -and @($CalcDep).Count -gt 0) {
        foreach ($d in $CalcDep) {
            $ot = [string](P $d 'OBJECT_TYPE'); $rt = [string](P $d 'REFERENCED_OBJECT_TYPE')
            if ($ot -in @('ATTRIBUTE_HIERARCHY', 'HIERARCHY', 'PARTITION') -or $rt -match 'TABLE') { continue }
            $tb = [string](P $d 'TABLE'); $ob = [string](P $d 'OBJECT')
            $lib = switch -regex ($ot) {
                'ROWS_ALLOWED' { "RLS sur $tb"; break }
                'RELATIONSHIP' { "Relation"; break }
                'CALC_TABLE'   { "Table calculee $tb"; break }
                default        { "$tb[$ob]" }
            }
            $aretes.Add([pscustomobject]@{ Appelant = $lib; Cle = ("$(P $d 'REFERENCED_TABLE')|$(P $d 'REFERENCED_OBJECT')").ToLowerInvariant() })
        }
        return [pscustomobject]@{ Source = 'DMV'; Aretes = $aretes.ToArray() }
    }
    if ($Graph -and $Graph.Count -gt 0) {
        $libIdx = @{}
        foreach ($t in $Tables) {
            foreach ($c in @(P $t 'columns' @()))  { $libIdx[("$($t.name)|$($c.name)").ToLowerInvariant()] = "$($t.name)[$($c.name)]" }
            foreach ($m in @(P $t 'measures' @())) { $libIdx[("$($t.name)|$($m.name)").ToLowerInvariant()] = "$($t.name)[$($m.name)]" }
        }
        foreach ($de in $Graph.Keys) {
            $lib = if ($libIdx.ContainsKey($de)) { $libIdx[$de] } elseif ($de -like 'rls|*') { "RLS $($de.Substring(4))" } else { $de }
            foreach ($vers in $Graph[$de]) { $aretes.Add([pscustomobject]@{ Appelant = $lib; Cle = $vers }) }
        }
        return [pscustomobject]@{ Source = 'Analyse textuelle'; Aretes = $aretes.ToArray() }
    }
    return $null
}

# "a, b, c + N autres"
function Format-Liste { param($Items, [int]$Max = 10)
    $l = @($Items)
    if ($l.Count -eq 0) { return 'aucun' }
    $txt = ($l | Select-Object -First $Max) -join ', '
    if ($l.Count -gt $Max) { $txt += " + $($l.Count - $Max) autres" }
    return $txt
}

# Diagnostic_IA.md : chiffres cles et constats calcules, en un seul fichier
# court, point d'entree du prompt "Diagnostic express". Aucune chaine de
# connexion, aucun membre RLS, aucun chemin.
function New-DiagnosticIA { param($Props, $Tables, $Rels, $Roles, $Pages, $NbVisuels, $Nettoyage, $Vol, [string]$SrcDep, $Vides, [bool]$AvecRapport, [bool]$AvecDmv)
    $L = New-Object System.Collections.Generic.List[string]
    $rels = @($Rels)
    $cols = @(foreach ($t in $Tables) { foreach ($c in @(P $t 'columns' @())) { if ((P $c 'type' 'data') -ne 'rowNumber') { [pscustomobject]@{ T = $t.name; C = $c } } } })
    $meas = @(foreach ($t in $Tables) { foreach ($m in @(P $t 'measures' @())) { [pscustomobject]@{ T = $t.name; M = $m } } })
    $tCalc = @($Tables | Where-Object { @(P $_ 'partitions' @()) | Where-Object { (P $_.source 'type') -eq 'calculated' } })
    $tCg   = @($Tables | Where-Object { $null -ne (P $_ 'calculationGroup' $null) })
    $mVis  = @($meas | Where-Object { -not (P $_.M 'isHidden' $false) })
    $pVis  = @($Pages | Where-Object { -not $_.Masquee })

    $L.Add("# Diagnostic IA - $ReportName")
    $L.Add("")
    $L.Add("Calcule par l'outil le $(Get-Date -Format 'dd/MM/yyyy HH:mm') a partir des metadonnees (aucune donnee metier). Ces chiffres font foi.")
    $L.Add("")
    $L.Add("## Chiffres cles")
    $L.Add("| Indicateur | Valeur |")
    $L.Add("|---|---|")
    $L.Add("| Produit | $($Props['Produit']) |")
    $L.Add("| Tables | $(@($Tables).Count) (dont $($tCalc.Count) calculees, $($tCg.Count) groupes de calcul) |")
    $L.Add("| Colonnes | $($cols.Count) (dont $(@($cols | Where-Object { (P $_.C 'type' 'data') -eq 'calculated' }).Count) calculees, $(@($cols | Where-Object { P $_.C 'isHidden' $false }).Count) masquees) |")
    $L.Add("| Mesures | $($meas.Count) (dont $($mVis.Count) visibles) |")
    $L.Add("| Relations | $($rels.Count) (dont $(@($rels | Where-Object { -not [bool](P $_ 'isActive' $true) }).Count) inactives) |")
    $L.Add("| Roles RLS | $(@($Roles).Count) |")
    if ($AvecRapport) {
        $L.Add("| Pages | $(@($Pages).Count) (dont $(@($Pages).Count - $pVis.Count) masquees) |")
        $L.Add("| Visuels | $NbVisuels |")
    } else {
        $L.Add("| Pages / visuels | Non disponible (couche rapport non lue) |")
    }
    $L.Add("| Mode de stockage | $($Props['DefaultMode']) |")
    $L.Add("")

    # --- Inventaire : de quoi deduire la finalite du rapport sans le
    # model.json (trop volumineux pour certains assistants IA). ---
    $L.Add("## Inventaire des tables")
    $L.Add("| Table | Lignes | Colonnes | Mesures | Source |")
    $L.Add("|---|---|---|---|---|")
    $lignesT = @{}; foreach ($v in @($Vol)) { if ($v) { $lignesT[[string]$v.Table] = $v.NombreLignes } }
    $natureT = @{}; try { foreach ($s in @(Get-SourcesParTable $Tables)) { $natureT[[string]$s.Table] = $s.Nature } } catch { }
    foreach ($t in ($Tables | Sort-Object { [string]$_.name })) {
        $nbC = @(@(P $t 'columns' @()) | Where-Object { (P $_ 'type' 'data') -ne 'rowNumber' }).Count
        $lg  = if ($lignesT.ContainsKey([string]$t.name)) { '{0:N0}' -f $lignesT[[string]$t.name] } else { '-' }
        $src = if ($null -ne (P $t 'calculationGroup' $null)) { 'Groupe de calcul' } elseif ($natureT.ContainsKey([string]$t.name)) { $natureT[[string]$t.name] } else { '-' }
        $L.Add("| $($t.name)$(if (P $t 'isHidden' $false) { ' (masquee)' }) | $lg | $nbC | $(@(P $t 'measures' @()).Count) | $src |")
    }
    $L.Add("")
    if ($AvecRapport) {
        $L.Add("## Pages")
        $L.Add("- Visibles : $(Format-Liste @($pVis | ForEach-Object { $_.Page }) 40)")
        $L.Add("- Masquees : $(Format-Liste @(@($Pages) | Where-Object { $_.Masquee } | ForEach-Object { $_.Page }) 40)")
        $L.Add("")
    }

    # --- Modele et relations ---
    $L.Add("## Modele et relations")
    $fmtRel = { param($r) "$(P $r 'fromTable')[$(P $r 'fromColumn')] -> $(P $r 'toTable')[$(P $r 'toColumn')]" }
    $bidir = @($rels | Where-Object { (P $_ 'crossFilteringBehavior' 'oneDirection') -eq 'bothDirections' } | ForEach-Object { & $fmtRel $_ })
    $inact = @($rels | Where-Object { -not [bool](P $_ 'isActive' $true) } | ForEach-Object { & $fmtRel $_ })
    $m2m   = @($rels | Where-Object { (P $_ 'fromCardinality' 'many') -eq 'many' -and (P $_ 'toCardinality' 'one') -eq 'many' } | ForEach-Object { & $fmtRel $_ })
    $dansRel = New-Object System.Collections.Generic.HashSet[string]
    foreach ($r in $rels) { [void]$dansRel.Add([string](P $r 'fromTable')); [void]$dansRel.Add([string](P $r 'toTable')) }
    $autoDate = @($Tables | Where-Object { $_.name -match '^(LocalDateTable_|DateTableTemplate_)' })
    $sansRel = @($Tables | Where-Object {
        $nbCol = @(@(P $_ 'columns' @()) | Where-Object { (P $_ 'type' 'data') -ne 'rowNumber' }).Count
        -not $dansRel.Contains([string]$_.name) -and
        $null -eq (P $_ 'calculationGroup' $null) -and
        $_.name -notmatch '^(LocalDateTable_|DateTableTemplate_)' -and
        -not (@(P $_ 'measures' @()).Count -gt 0 -and $nbCol -le 1)
    } | ForEach-Object { $_.name })
    $L.Add("- Relations bidirectionnelles : $($bidir.Count) ($(Format-Liste $bidir))")
    $L.Add("- Relations inactives : $($inact.Count) ($(Format-Liste $inact))")
    $L.Add("- Relations plusieurs-a-plusieurs : $($m2m.Count) ($(Format-Liste $m2m))")
    $L.Add("- Tables sans aucune relation (hors tables de mesures et groupes de calcul) : $($sansRel.Count) ($(Format-Liste $sansRel))")
    $L.Add("- Tables de dates automatiques (option Date/heure automatique active) : $($autoDate.Count)")
    $L.Add("")

    # --- Poids et performance ---
    $L.Add("## Poids et performance")
    if ($Vol -and @($Vol).Count -gt 0) {
        $L.Add("- Tables les plus volumineuses : $(Format-Liste @($Vol | Select-Object -First 5 | ForEach-Object { '{0} ({1:N0} lignes)' -f $_.Table, $_.NombreLignes }) 5)")
    } else {
        $L.Add("- Volumetrie : Non disponible (DMV non lues)")
    }
    $nt = @($Nettoyage)
    if ($AvecRapport) {
        $supC = @($nt | Where-Object { $_.Verdict -eq 'Supprimable' -and $_.Type -eq 'Colonne' })
        $supM = @($nt | Where-Object { $_.Verdict -eq 'Supprimable' -and $_.Type -eq 'Mesure' })
        $morte = @($nt | Where-Object { $_.Verdict -eq 'Chaine morte - a verifier' })
        $koSup = ($supC | Where-Object { $_.TailleKo -ne '' } | Measure-Object TailleKo -Sum).Sum
        $gain = if ($koSup) { " ; poids connu : {0:N0} Ko" -f $koSup } else { "" }
        $L.Add("- Objets supprimables (utilises nulle part) : $($supC.Count) colonnes, $($supM.Count) mesures$gain")
        $L.Add("- Objets a verifier (chaines mortes) : $($morte.Count)")
        $topSup = @($supC | Select-Object -First 10 | ForEach-Object { if ($_.TailleKo -ne '') { "$($_.Table)[$($_.Objet)] ($($_.TailleKo) Ko)" } else { "$($_.Table)[$($_.Objet)]" } })
        $L.Add("- Colonnes supprimables les plus lourdes : $(Format-Liste $topSup)")
    } else {
        $L.Add("- Objets supprimables : Non calcule (couche rapport non lue)")
    }
    $lourdes = @($nt | Where-Object { $_.Type -eq 'Colonne' -and $_.TailleKo -ne '' } | Sort-Object { [double]$_.TailleKo } -Descending | Select-Object -First 10 |
                 ForEach-Object { "$($_.Table)[$($_.Objet)] ($($_.TailleKo) Ko)" })
    if ($lourdes.Count -gt 0) { $L.Add("- Colonnes les plus lourdes : $(Format-Liste $lourdes)") }
    $texteCard = @($nt | Where-Object { $_.Type -eq 'Colonne' -and $_.DataType -eq 'string' -and $_.Cardinalite -ne '' -and [int64]$_.Cardinalite -ge 10000 } |
                   Sort-Object { [int64]$_.Cardinalite } -Descending | Select-Object -First 5 | ForEach-Object { '{0}[{1}] ({2:N0} valeurs)' -f $_.Table, $_.Objet, [int64]$_.Cardinalite })
    if ($AvecDmv) { $L.Add("- Colonnes texte a forte cardinalite (>= 10 000 valeurs) : $($texteCard.Count) ($(Format-Liste $texteCard 5))") }
    $L.Add("- Colonnes calculees : $(@($cols | Where-Object { (P $_.C 'type' 'data') -eq 'calculated' }).Count)")
    $L.Add("")

    # --- Lisibilite ---
    $L.Add("## Lisibilite")
    $mSansDesc = @($mVis | Where-Object { -not (E (P $_.M 'description')) } | ForEach-Object { "$($_.T)[$($_.M.name)]" })
    $tSansDesc = @($Tables | Where-Object { -not (P $_ 'isHidden' $false) -and -not (E (P $_ 'description')) } | ForEach-Object { $_.name })
    $mTest = @($mVis | Where-Object { $_.M.name -match '(?i)(^|[^a-z])(debug|test|tmp|temp)([^a-z]|$)' } | ForEach-Object { "$($_.T)[$($_.M.name)]" })
    $L.Add("- Mesures visibles sans description : $($mSansDesc.Count) sur $($mVis.Count) ($(Format-Liste $mSansDesc))")
    $L.Add("- Tables visibles sans description : $($tSansDesc.Count) sur $(@($Tables | Where-Object { -not (P $_ 'isHidden' $false) }).Count)")
    $L.Add("- Mesures visibles de test ou de debug : $($mTest.Count) ($(Format-Liste $mTest))")
    if (-not [bool]$Props['DiscourageImplicitMeasures']) {
        $implicites = @($cols | Where-Object { -not (P $_.C 'isHidden' $false) -and (P $_.C 'dataType') -in @('int64', 'double', 'decimal') -and (P $_.C 'summarizeBy' 'default') -ne 'none' })
        $L.Add("- Colonnes numeriques visibles agregees automatiquement (mesures implicites possibles) : $($implicites.Count)")
    }
    $L.Add("")

    # --- Securite ---
    $L.Add("## Securite (RLS)")
    $roles = @($Roles)
    if ($roles.Count -eq 0) {
        $L.Add("- Aucun role RLS.")
    } else {
        $tFiltrees = @($roles | ForEach-Object { @(P $_ 'tablePermissions' @()) | Where-Object { E (P $_ 'filterExpression') } | ForEach-Object { [string](P $_ 'name') } } | Sort-Object -Unique)
        $rSansFiltre = @($roles | Where-Object { @(@(P $_ 'tablePermissions' @()) | Where-Object { E (P $_ 'filterExpression') }).Count -eq 0 } | ForEach-Object { $_.name })
        $L.Add("- Roles : $($roles.Count) ($(Format-Liste @($roles | ForEach-Object { $_.name })))")
        $L.Add("- Tables filtrees par la RLS : $(Format-Liste $tFiltrees)")
        $L.Add("- Roles sans aucun filtre : $($rSansFiltre.Count) ($(Format-Liste $rSansFiltre))")
    }
    $L.Add("")

    # --- Limites ---
    $L.Add("## Limites de ces chiffres")
    if ($AvecRapport) {
        $L.Add("- Usage des champs calcule sur ce rapport uniquement ; source des dependances : $SrcDep$(if ($SrcDep -eq 'Analyse textuelle') { ' (indicatif)' }).")
        $L.Add("- Non couverts : mise en forme conditionnelle, info-bulles de type page, autres rapports branches sur le meme modele.")
    }
    if (-not $AvecDmv) { $L.Add("- DMV non lues : poids memoire, cardinalite et volumetrie non disponibles.") }
    if (@($Vides).Count -gt 0) { $L.Add("- Sections absentes du modele : $(@($Vides) -join ', ').") }
    return ($L -join "`r`n")
}

# PIEGE PS 5.1 (decision 008) : "@($x)" sur une List[object] leve une
# ArgumentException ("Les types des arguments ne correspondent pas"). Les
# listes produites plus haut sont donc converties en tableaux par une simple
# enumeration avant d'etre passees aux fonctions ci-dessus.
$pagesArr   = @(foreach ($x in $rowPages)         { $x })
$visArr     = @(foreach ($x in $rowVis)           { $x })
$unusedArr  = @(foreach ($x in $rowUnused)        { $x })
$calcDepArr = @(foreach ($x in $calcDep)          { $x })
$segArr     = @(foreach ($x in $segments)         { $x })
$colStArr   = @(foreach ($x in $colonnesStockage) { $x })

$memoire = @{}
try { $memoire = Get-MemoireParColonne $segArr $colStArr }
catch { Write-Host "   (poids memoire par colonne non calcule : $($_.Exception.Message))" -ForegroundColor DarkYellow }

$avecRapport = ($pagesArr.Count -gt 0 -or $visArr.Count -gt 0)
$nettoyage = @()
try {
    $nettoyage = Get-NettoyageObjets $tables $unusedArr $avecRapport $memoire $card $(if ($srcDep) { $srcDep } else { 'Non calcule' })
    Save "Nettoyage_Objets.csv" $nettoyage | Out-Null
} catch { Write-Host "   (Nettoyage_Objets.csv non produit : $($_.Exception.Message))" -ForegroundColor DarkYellow }

try {
    $ar = Get-AretesDependances $calcDepArr $graph $tables
    if ($ar) { Save "Dependances_Objets.csv" (Get-DependancesObjets $tables $ar.Aretes $ar.Source) | Out-Null }
    else { Write-Host "   (Dependances_Objets.csv non produit : ni DMV ni couche rapport)" -ForegroundColor DarkGray }
} catch { Write-Host "   (Dependances_Objets.csv non produit : $($_.Exception.Message))" -ForegroundColor DarkYellow }

try {
    $diag = New-DiagnosticIA $props $tables @(P $mdl 'relationships' @()) @(P $mdl 'roles' @()) $pagesArr $visArr.Count `
                             $nettoyage $cleanVol $srcDep @(foreach ($x in $vides) { $x }) $avecRapport ([bool]($segArr.Count -gt 0 -or ($card -and @($card).Count -gt 0)))
    [System.IO.File]::WriteAllText((Join-Path $OutputFolder "Diagnostic_IA.md"), $diag, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("   OK  {0,-36}" -f "Diagnostic_IA.md") -ForegroundColor DarkGray
} catch { Write-Host "   (Diagnostic_IA.md non produit : $($_.Exception.Message))" -ForegroundColor DarkYellow }

# ==================================================================
# Masquage des fichiers produits hors .bim (couche rapport, DMV)
# ==================================================================
if (-not $SansMasquage) {
    foreach ($nomFichier in $FichiersProduits) {
        $cible = Join-Path $OutputFolder $nomFichier
        if ($nomFichier -match '\.(csv|json|md|svg|bim|txt)$' -and (Test-Path -LiteralPath $cible)) {
            try { Protect-Fichier $cible }
            catch { Write-Host "ATTENTION : masquage impossible pour $nomFichier ($($_.Exception.Message))" -ForegroundColor DarkYellow }
        }
    }
    Write-Host "-> Donnees personnelles masquees : $($script:Pseudos.Count) identifiant(s) remplace(s) par un pseudonyme." -ForegroundColor Green
} else {
    Write-Host "-> ATTENTION : masquage desactive (-SansMasquage). Ne transmettez pas ces fichiers a un assistant IA." -ForegroundColor DarkYellow
}

# ==================================================================
# Bilan
# ==================================================================
$sw.Stop()
$files = Get-ChildItem $OutputFolder -File | Sort-Object Name
Write-Host "`nTermine en $([math]::Round($sw.Elapsed.TotalSeconds,1))s - $($files.Count) fichiers dans :" -ForegroundColor Green
Write-Host $OutputFolder -ForegroundColor Yellow
$files | ForEach-Object { "   {0,-40} {1,8:N0} Ko" -f $_.Name, ($_.Length / 1KB) }
if ($vides.Count -gt 0) {
    Write-Host "`nSections absentes du modele (aucun fichier) : $($vides -join ', ')" -ForegroundColor DarkGray
}

# --- Resume.md : lecture rapide sans ouvrir les CSV un a un -----
$verdicts = [ordered]@{ 'Supprimable' = 0; 'Chaine morte - a verifier' = 0; 'Intermediaire - conserver' = 0 }
foreach ($u in $rowUnused) { if ($verdicts.Contains($u.Verdict)) { $verdicts[$u.Verdict]++ } }

$resume = New-Object System.Text.StringBuilder
[void]$resume.AppendLine("# Resume de l'export - $ReportName")
[void]$resume.AppendLine("")
[void]$resume.AppendLine("Genere le $(Get-Date -Format 'yyyy-MM-dd HH:mm') en $([math]::Round($sw.Elapsed.TotalSeconds,1))s.")
[void]$resume.AppendLine("")
[void]$resume.AppendLine("## Modele")
[void]$resume.AppendLine("- Produit : $($props['Produit'])")
[void]$resume.AppendLine("- Tables : $($props['NbTables'])")
[void]$resume.AppendLine("- Colonnes : $($props['NbColonnes'])")
[void]$resume.AppendLine("- Mesures : $($props['NbMesures'])")
[void]$resume.AppendLine("- Relations : $($props['NbRelations'])")
[void]$resume.AppendLine("- Roles RLS : $($props['NbRoles'])")
[void]$resume.AppendLine("")
[void]$resume.AppendLine("## Confidentialite")
if ($SansMasquage) {
    [void]$resume.AppendLine("- ATTENTION : masquage desactive. Ces fichiers peuvent contenir des e-mails et des identifiants : ne pas les transmettre a un assistant IA.")
} else {
    [void]$resume.AppendLine("- Donnees personnelles masquees : $($script:Pseudos.Count) identifiant(s) (e-mails, membres RLS) remplace(s) par utilisateur_N$($script:SuffixePseudo).")
    [void]$resume.AppendLine("- Identifiants et mots de passe des chaines de connexion remplaces par ***.")
}
if ($rowPages.Count -gt 0 -or $rowVis.Count -gt 0) {
    [void]$resume.AppendLine("")
    [void]$resume.AppendLine("## Rapport")
    [void]$resume.AppendLine("- Pages : $($rowPages.Count)")
    [void]$resume.AppendLine("- Visuels : $($rowVis.Count)")
    [void]$resume.AppendLine("- Champs utilises dans les visuels, titres et filtres : $($usedRefs.Count)")
}
if ($rowUnused.Count -gt 0) {
    [void]$resume.AppendLine("")
    [void]$resume.AppendLine("## Pistes de nettoyage (voir 24_Champs_NonUtilises.csv)")
    [void]$resume.AppendLine("- Supprimable : $($verdicts['Supprimable'])")
    [void]$resume.AppendLine("- Chaine morte - a verifier : $($verdicts['Chaine morte - a verifier'])")
    [void]$resume.AppendLine("- Intermediaire - a conserver : $($verdicts['Intermediaire - conserver'])")
    [void]$resume.AppendLine("- Fiabilite des verdicts : $srcDep$(if ($srcDep -eq 'Analyse textuelle') { ' (indicatif, DMV indisponible lors de cet export)' })")
}
if ($vides.Count -gt 0) {
    [void]$resume.AppendLine("")
    [void]$resume.AppendLine("## Sections absentes du modele")
    [void]$resume.AppendLine("- $($vides -join ', ')")
}
if (Test-Path (Join-Path $OutputFolder "Diagnostic_IA.md")) {
    [void]$resume.AppendLine("")
    [void]$resume.AppendLine("## Pour commencer")
    [void]$resume.AppendLine("- Prompt 1 (Diagnostic express) avec le seul fichier Diagnostic_IA.md : etat du rapport et 5 actions prioritaires.")
}
[void]$resume.AppendLine("")
[void]$resume.AppendLine("## Fichiers produits ($($files.Count))")
foreach ($f in $files) { [void]$resume.AppendLine("- $($f.Name) ($([math]::Round($f.Length / 1KB, 1)) Ko)") }

$resumePath = Join-Path $OutputFolder "Resume.md"
[System.IO.File]::WriteAllText($resumePath, $resume.ToString(), (New-Object System.Text.UTF8Encoding($false)))
Write-Host "`nResume : Resume.md" -ForegroundColor Yellow

# --- Signal de succes pour un appelant (interface graphique) -------
if ($FichierResultat) {
    [System.IO.File]::WriteAllText($FichierResultat, $OutputFolder, (New-Object System.Text.UTF8Encoding($false)))
}

# --- Ouverture automatique du dossier ----------------------------
if (-not $SansOuverture) {
    try { Start-Process -FilePath "explorer.exe" -ArgumentList "`"$OutputFolder`"" | Out-Null } catch { }
}

# --- Resume console + choix du prompt a coller dans l'assistant IA -
if (-not $SansMenu) {
    Write-Host $resume.ToString()
    $repoRootPrompts = Split-Path $PSScriptRoot -Parent
    $promptsDisponibles = Get-PromptsDisponibles $repoRootPrompts
    Show-MenuPrompts $promptsDisponibles $OutputFolder $repoRootPrompts
}

exit 0
