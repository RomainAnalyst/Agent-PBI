# APEX : Assistant PBI d'Export et d'eXpertise

APEX décrit un rapport Power BI ouvert dans Power BI Desktop (modèle sémantique et couche
rapport), puis prépare des prompts prêts à coller dans l'assistant IA de votre entreprise :
diagnostic, allègement du modèle, relecture du DAX, contrôle des bonnes pratiques,
documentation, analyse d'impact.

- **Local** : aucun envoi réseau, aucune télémétrie, aucun compte.
- **En lecture seule** : rien n'est modifié dans le rapport, aucune ligne de données n'est lue.
- **Sans installation** : ni droits administrateur, ni installeur. Supprimer le dossier suffit à
  désinstaller APEX.
- **Données personnelles masquées par défaut** : e-mails, membres RLS, identifiants de connexion.

## ⬇️ Télécharger

**[Télécharger la dernière version](https://github.com/RomainAnalyst/APEX/releases/latest)** :
fichier `APEX-vX.Y.Z.zip` dans la section *Assets*.

Décompressez le zip, ouvrez votre rapport dans Power BI Desktop, puis double-cliquez sur
`Lancer-APEX.bat`. Le mode d'emploi complet est dans [LISEZ-MOI.md](LISEZ-MOI.md).

> N'utilisez pas le bouton vert « Code > Download ZIP » : il télécharge la version de
> développement, avec les tests et les notes de travail.

## Documents pour la DSI

| Document | Contenu |
|---|---|
| [SECURITE-ET-CONFIDENTIALITE.md](SECURITE-ET-CONFIDENTIALITE.md) | Ce que fait l'outil sur le poste, flux réseau, droits, données produites, masquage |
| [CONDITIONS-D-UTILISATION.md](CONDITIONS-D-UTILISATION.md) | Règles d'usage : assistant IA autorisé, RGPD, vérification des résultats |
| [COMPOSANTS-TIERS.md](COMPOSANTS-TIERS.md) | Composants redistribués et leurs licences |
| [LICENSE](LICENSE) | Licence MIT |
| [CHANGELOG.md](CHANGELOG.md) | Historique des versions |

## Pour contribuer

| Élément | Rôle |
|---|---|
| `src\Export-PowerBIMetadata-Full.ps1` | Export : Tabular Editor 2 → `.bim` → CSV et JSON, DMV, couche rapport, masquage |
| `src\ui_app.py`, `src\ui_backend.py` | Interface graphique (customtkinter) |
| `src\Prompts.ps1`, `docs\prompts\` | Bibliothèque de prompts (source unique pour l'interface et la console) |
| `tests\Invoke-Tests.ps1` | Tests de non-régression, sans Power BI : `powershell -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1` |
| `outils\Construire-Release.ps1` | Fabrique le zip de diffusion et son empreinte SHA-256 |
| `outils\Capture-Fixture.ps1` | Capture un modèle réel comme jeu de test |
| `DECISIONS.md` | Journal des choix structurants |
| `TODO.md` | Travaux en cours |

### Publier une version

1. Mettre à jour `VERSION` et `CHANGELOG.md`, puis lancer les tests.
2. `powershell -ExecutionPolicy Bypass -File outils\Construire-Release.ps1`
   Le script produit `dist\APEX-vX.Y.Z.zip` et `dist\APEX-vX.Y.Z.zip.sha256`.
3. Sur GitHub : *Releases > Draft a new release*, tag `vX.Y.Z`, joindre les deux fichiers, coller
   la section du `CHANGELOG.md` et l'empreinte SHA-256.
