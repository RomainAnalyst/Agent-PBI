# src/ui_backend.py
"""Logique métier : détection des dossiers PowerBI_Metadata, exécution PS1 et parsing."""

import os
import re
import glob
import struct
import subprocess
import tempfile
import time
from datetime import datetime

DOSSIER_SRC = os.path.dirname(os.path.abspath(__file__))
DOSSIER_RACINE = os.path.dirname(DOSSIER_SRC)


def _lire_version():
    """Numéro de version d'APEX : fichier VERSION à la racine (source unique,
    lue aussi par outils/Construire-Release.ps1)."""
    try:
        with open(os.path.join(DOSSIER_RACINE, "VERSION"), encoding="utf-8") as f:
            return f.read().strip() or "dev"
    except OSError:
        return "dev"


VERSION = _lire_version()


def obtenir_powershell_64bit():
    """Force PowerShell 64 bits (requis pour MSOLAP / DMV)."""
    root = os.environ.get("SystemRoot", r"C:\Windows")
    sysnative = os.path.join(root, "SysNative", "WindowsPowerShell", "v1.0", "powershell.exe")
    if os.path.exists(sysnative):
        return sysnative
    return os.path.join(root, "System32", "WindowsPowerShell", "v1.0", "powershell.exe")


def lister_dossiers_metadata_potentiels():
    """Retourne tous les emplacements où Export-PowerBIMetadata-Full.ps1 peut écrire."""
    user_profile = os.path.expanduser("~")
    dossiers = [os.path.join(user_profile, "Documents", "PowerBI_Metadata")]

    # Ajout automatique des dossiers OneDrive (ex: OneDrive - Entreprise\Documents\PowerBI_Metadata)
    for d in glob.glob(os.path.join(user_profile, "OneDrive*")):
        dossiers.append(os.path.join(d, "Documents", "PowerBI_Metadata"))
        dossiers.append(os.path.join(d, "PowerBI_Metadata"))

    dossiers.append(DOSSIER_RACINE)
    return [d for d in dossiers if os.path.exists(d)]


def detecter_dernier_export():
    """Trouve le dossier contenant le Resume.md le plus récent (ex: Suivi métriques Alertes_V2)."""
    tous_les_resumes = []
    for base in lister_dossiers_metadata_potentiels():
        tous_les_resumes.extend(glob.glob(os.path.join(base, "**", "Resume.md"), recursive=True))

    if tous_les_resumes:
        plus_recent = max(tous_les_resumes, key=os.path.getmtime)
        return os.path.dirname(plus_recent)

    # Dossier par défaut si aucun export n'existe encore
    for base in lister_dossiers_metadata_potentiels():
        if "PowerBI_Metadata" in base:
            return base
    return DOSSIER_RACINE


def dossier_des_exports():
    """Dossier racine où l'export range un sous-dossier par rapport."""
    for base in lister_dossiers_metadata_potentiels():
        if os.path.basename(base) == "PowerBI_Metadata":
            return base
    return os.path.join(os.path.expanduser("~"), "Documents", "PowerBI_Metadata")


def lister_exports(limite=8):
    """Exports déjà réalisés, du plus récent au plus ancien.

    Retourne une liste de dict : nom du rapport, dossier, horodatage, date (texte).
    """
    resumes = {}  # clé insensible à la casse : un même dossier vu par deux bases
    for base in lister_dossiers_metadata_potentiels():
        for r in glob.glob(os.path.join(base, "**", "Resume.md"), recursive=True):
            r = os.path.abspath(r)
            resumes.setdefault(os.path.normcase(r), r)
    exports = []
    for r in resumes.values():
        try:
            date = os.path.getmtime(r)
        except OSError:
            continue
        dossier = os.path.dirname(r)
        exports.append({"nom": _nom_rapport(r, os.path.basename(dossier)), "dossier": dossier, "horodatage": date,
                        "date": datetime.fromtimestamp(date).strftime("%d/%m/%Y %H:%M")})
    exports.sort(key=lambda e: e["horodatage"], reverse=True)
    return exports[:limite]


def _nom_rapport(chemin_resume, defaut):
    """Nom du rapport lu sur la première ligne de Resume.md."""
    try:
        with open(chemin_resume, "r", encoding="utf-8", errors="replace") as f:
            m = re.match(r"#\s*Resum[eé]\s+de\s+l'export\s*[-–]\s*(.+)", f.readline())
        return m.group(1).strip() if m else defaut
    except OSError:
        return defaut


def copier_fichiers_presse_papiers(chemins):
    """Place des fichiers dans le presse-papiers Windows, comme un Ctrl+C dans
    l'explorateur : un Ctrl+V les colle ensuite dans une conversation web ou un
    dossier. Aucune librairie externe (ctypes). Retourne (succes, message)."""
    if os.name != "nt":
        return False, "Copie de fichiers disponible sous Windows uniquement."
    chemins = [os.path.abspath(c) for c in chemins if os.path.isfile(c)]
    if not chemins:
        return False, "Aucun fichier à copier."

    import ctypes
    from ctypes import wintypes
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    u32 = ctypes.WinDLL("user32", use_last_error=True)
    k32.GlobalAlloc.argtypes = [wintypes.UINT, ctypes.c_size_t]
    k32.GlobalAlloc.restype = wintypes.HGLOBAL
    k32.GlobalLock.argtypes = [wintypes.HGLOBAL]
    k32.GlobalLock.restype = ctypes.c_void_p
    k32.GlobalUnlock.argtypes = [wintypes.HGLOBAL]
    k32.GlobalFree.argtypes = [wintypes.HGLOBAL]
    k32.GlobalFree.restype = wintypes.HGLOBAL
    u32.OpenClipboard.argtypes = [wintypes.HWND]
    u32.SetClipboardData.argtypes = [wintypes.UINT, wintypes.HANDLE]
    u32.SetClipboardData.restype = wintypes.HANDLE
    u32.RegisterClipboardFormatW.argtypes = [wintypes.LPCWSTR]
    u32.RegisterClipboardFormatW.restype = wintypes.UINT

    def bloc_global(octets):
        h = k32.GlobalAlloc(0x0042, len(octets))  # GHND : mobile, mis à zéro
        if not h:
            raise OSError("mémoire insuffisante")
        p = k32.GlobalLock(h)
        ctypes.memmove(p, octets, len(octets))
        k32.GlobalUnlock(h)
        return h

    # DROPFILES (20 octets) : décalage de la liste, point, fNC, fWide=1 (UTF-16)
    liste = ("\0".join(chemins) + "\0\0").encode("utf-16-le")
    hdrop = struct.pack("<IiiII", 20, 0, 0, 0, 1) + liste
    effet_copie = struct.pack("<I", 1)  # DROPEFFECT_COPY : coller = copier, pas déplacer

    for _ in range(10):  # le presse-papiers peut être occupé un instant
        if u32.OpenClipboard(None):
            break
        time.sleep(0.05)
    else:
        return False, "Presse-papiers occupé par une autre application, réessayez."
    try:
        u32.EmptyClipboard()
        for fmt, octets in ((15, hdrop),  # CF_HDROP
                            (u32.RegisterClipboardFormatW("Preferred DropEffect"), effet_copie)):
            h = bloc_global(octets)
            if not u32.SetClipboardData(fmt, h):
                k32.GlobalFree(h)
                return False, "Le presse-papiers a refusé les fichiers."
    except OSError as e:
        return False, f"Copie impossible : {e}"
    finally:
        u32.CloseClipboard()
    return True, f"{len(chemins)} fichier(s) copié(s)."


def _commande_powershell(script, *args):
    return [obtenir_powershell_64bit(), "-NoProfile", "-ExecutionPolicy", "Bypass",
            "-File", os.path.join(DOSSIER_SRC, script), *args]


def _flags_sans_fenetre():
    return subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0


# Sortie console de powershell.exe 5.1 redirigée : page de code OEM du poste.
_ENCODAGE_CONSOLE = "oem" if os.name == "nt" else "utf-8"


def construire_prompt(numero, dossier_export):
    """Texte du prompt tel que le menu console le copie : règles communes,
    fichiers requis, corps, balises du standard remplacées.

    Aucune logique de construction ici : src/Get-Prompt.ps1 s'appuie sur
    src/Prompts.ps1, comme le menu console. Retourne (succes, texte_ou_erreur).
    """
    fd, destination = tempfile.mkstemp(prefix="APEX_prompt_", suffix=".txt")
    os.close(fd)
    try:
        proc = subprocess.run(
            _commande_powershell("Get-Prompt.ps1", "-Numero", str(numero),
                                 "-OutputFolder", dossier_export, "-Destination", destination),
            cwd=DOSSIER_RACINE, stdin=subprocess.DEVNULL, capture_output=True,
            text=True, encoding=_ENCODAGE_CONSOLE, errors="replace",
            creationflags=_flags_sans_fenetre(), timeout=60,
        )
        if proc.returncode != 0:
            return False, (proc.stderr.strip() or proc.stdout.strip()
                           or f"Get-Prompt.ps1 a échoué (code {proc.returncode}).")
        with open(destination, "r", encoding="utf-8") as f:
            texte = f.read()
        if not texte.strip():
            return False, "Get-Prompt.ps1 a produit un prompt vide."
        return True, texte
    except Exception as e:
        return False, f"Impossible de construire le prompt : {e}"
    finally:
        try:
            os.remove(destination)
        except OSError:
            pass


def parser_dossier_export(dossier):
    """Lit Resume.md et liste les fichiers produits dans le dossier."""
    # Si l'utilisateur a sélectionné le dossier parent "PowerBI_Metadata", on descend dans le plus récent
    chemin_resume = os.path.join(dossier, "Resume.md")
    if not os.path.exists(chemin_resume) and os.path.exists(dossier):
        sous_resumes = glob.glob(os.path.join(dossier, "**", "Resume.md"), recursive=True)
        if sous_resumes:
            chemin_resume = max(sous_resumes, key=os.path.getmtime)
            dossier = os.path.dirname(chemin_resume)

    texte_brut = ""
    if os.path.exists(chemin_resume):
        with open(chemin_resume, "r", encoding="utf-8", errors="replace") as f:
            texte_brut = f.read()

    def extraire(pattern, defaut="0"):
        m = re.search(pattern, texte_brut, re.IGNORECASE)
        return m.group(1).strip() if m else defaut

    resume_data = {
        "dossier_reel": dossier,
        "valide": bool(texte_brut),
        "nom_rapport": extraire(r"#\s*Resum[eé]\s+de\s+l'export\s*[-–]\s*(.+)", os.path.basename(dossier)),
        "gen_info": extraire(r"G[eé]n[eé]r[eé]\s+le\s+(.+)", "Export local"),
        "produit": extraire(r"Produit\s*:\s*(.+)", "Power BI Desktop"),
        "tables": extraire(r"Tables\s*:\s*(\d+)"),
        "colonnes": extraire(r"Colonnes\s*:\s*(\d+)"),
        "mesures": extraire(r"Mesures\s*:\s*(\d+)"),
        "relations": extraire(r"Relations\s*:\s*(\d+)"),
        "rls": extraire(r"R[oô]les\s+RLS\s*:\s*(\d+)"),
        "pages": extraire(r"Pages\s*:\s*(\d+)"),
        "visuels": extraire(r"Visuels\s*:\s*(\d+)"),
        "champs_utilises": extraire(r"Champs\s+utilis[eé]s.*?:\s*(\d+)"),
        "supprimables": extraire(r"Supprimable\s*:\s*(\d+)"),
        "chaine_morte": extraire(r"Cha[iî]ne\s+morte.*?:\s*(\d+)"),
        "intermediaire": extraire(r"Interm[eé]diaire.*?:\s*(\d+)"),
        "fiabilite": extraire(r"Fiabilit[eé]\s+des\s+verdicts\s*:\s*(.+)", "DMV"),
        "texte_brut": texte_brut if texte_brut else "Aucun fichier Resume.md trouvé dans ce dossier."
    }

    fichiers_presents = []
    if os.path.exists(dossier):
        for f in sorted(os.listdir(dossier)):
            p = os.path.join(dossier, f)
            if os.path.isfile(p):
                taille_ko = os.path.getsize(p) / 1024.0
                taille_str = f"{taille_ko:.1f} Ko" if taille_ko >= 0.1 else "< 0.1 Ko"
                fichiers_presents.append((f, taille_str))

    return resume_data, fichiers_presents


def resoudre_fichier_attendu(nom_generique, fichiers_presents):
    """Vérifie si un fichier (ou <Rapport>.model.json) est bien présent dans l'export."""
    noms_dispo = [f[0] for f in fichiers_presents]
    if nom_generique in noms_dispo:
        return True, nom_generique
    if "<Rapport>" in nom_generique:
        suffixe = nom_generique.replace("<Rapport>", "")
        for n in noms_dispo:
            if n.endswith(suffixe):
                return True, n
    return False, nom_generique


DELAI_EXPORT_S = 600  # gros modèles + DMV : plusieurs minutes possibles


def lancer_powershell_export(output_dir_custom=None):
    """Exécute Export-PowerBIMetadata-Full.ps1 et retourne (succes, dossier_cree, log).

    Le dossier produit est lu dans le fichier résultat que le script écrit à la
    toute fin d'un export réussi (-FichierResultat), jamais deviné : un export
    interrompu ne doit pas afficher le résultat d'un export précédent.
    """
    fd, fichier_resultat = tempfile.mkstemp(prefix="APEX_export_", suffix=".txt")
    os.close(fd)
    os.remove(fichier_resultat)  # seul le script le recrée, en cas de succès

    cmd = _commande_powershell("Export-PowerBIMetadata-Full.ps1",
                               "-SansMenu", "-SansOuverture", "-FichierResultat", fichier_resultat)
    if output_dir_custom:
        cmd.extend(["-OutputFolder", output_dir_custom])

    try:
        proc = subprocess.Popen(
            cmd, cwd=DOSSIER_RACINE,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding=_ENCODAGE_CONSOLE, errors="replace",
            creationflags=_flags_sans_fenetre()
        )
        try:
            stdout, stderr = proc.communicate(timeout=DELAI_EXPORT_S)
        except subprocess.TimeoutExpired:
            proc.kill()
            stdout, stderr = proc.communicate()
            return False, None, (f"Export interrompu : délai de {DELAI_EXPORT_S} s dépassé.\n\n"
                                 + (stderr.strip() or stdout.strip()))
        log = stdout.strip()
        if stderr.strip():
            log = f"{log}\n\n--- Erreurs ---\n{stderr.strip()}"

        if proc.returncode != 0:
            return False, None, f"Le script s'est arrêté (code {proc.returncode}).\n\n{_fin(log)}"
        if not os.path.exists(fichier_resultat):
            return False, None, f"Le script n'a pas signalé de fin d'export.\n\n{_fin(log)}"
        with open(fichier_resultat, "r", encoding="utf-8") as f:
            dossier = f.read().strip()
        if not os.path.exists(os.path.join(dossier, "Resume.md")):
            return False, None, f"Resume.md absent du dossier signalé : {dossier}\n\n{_fin(log)}"
        return True, dossier, log
    except Exception as e:
        return False, None, str(e)
    finally:
        try:
            os.remove(fichier_resultat)
        except OSError:
            pass


def _fin(log, n=1500):
    """Les erreurs du script sont en fin de sortie : garder la fin, pas le début."""
    return log if len(log) <= n else "…\n" + log[-n:]