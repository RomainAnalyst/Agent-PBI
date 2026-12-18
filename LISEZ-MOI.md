# APEX : Assistant PBI d'Export et d'eXpertise

APEX décrit un rapport Power BI ouvert dans Power BI Desktop (tables, colonnes, mesures DAX,
relations, Power Query, pages et visuels), puis prépare des prompts prêts à coller dans
l'assistant IA de votre entreprise : diagnostic, allègement du modèle, relecture du DAX,
documentation, etc.

**Rien n'est modifié dans le rapport.** APEX lit la structure du modèle, jamais les lignes de
données.

## Prérequis

| Élément | Détail |
|---|---|
| Windows 10 ou 11 | PowerShell 5.1, présent par défaut |
| Power BI Desktop | Version Microsoft Store, installeur classique ou « for Report Server » |
| Python 3.10 ou plus (recommandé) | Pour l'interface graphique. Sans Python, APEX fonctionne en mode console. |

Aucune installation et aucun droit administrateur ne sont nécessaires. Tabular Editor 2 et les
librairies de l'interface sont fournis dans le dossier.

## Premier lancement

1. Décompressez le zip dans un dossier de votre choix, par exemple `Documents\APEX`.
   Gardez tous les fichiers ensemble.
2. Ouvrez votre rapport dans Power BI Desktop (un seul rapport ouvert à la fois).
3. Double-cliquez sur **`Lancer-APEX.bat`**.
   - Si Windows affiche « Windows a protégé votre ordinateur », cliquez sur
     *Informations complémentaires*, puis sur *Exécuter quand même*. C'est l'avertissement
     habituel pour un fichier téléchargé.
   - Le premier lancement prend environ 30 secondes (préparation de l'environnement Python).
4. Cliquez sur **Lancer l'export**. Comptez 1 à 5 minutes selon la taille du modèle.
5. Choisissez un prompt (commencez par le n° 1, *Diagnostic express*). Cliquez sur
   **Copier les fichiers**, puis **Copier le prompt**, et collez le tout dans votre assistant IA.

Les exports sont rangés dans `Documents\PowerBI_Metadata\<nom du rapport>\`.

## Confidentialité

- Les **adresses e-mail**, les **comptes des membres RLS** et les **identifiants et mots de
  passe des chaînes de connexion** sont masqués automatiquement dans les fichiers produits.
  Un e-mail devient `utilisateur_1@masque.invalid`, un mot de passe devient `***`.
  Le fichier `Resume.md` de chaque export indique ce qui a été masqué.
- Les fichiers restent sur votre poste. Seuls ceux que vous joignez vous-même sont envoyés
  à l'assistant IA.
- **N'utilisez que l'assistant IA autorisé par votre entreprise.**

Voir [CONDITIONS-D-UTILISATION.md](CONDITIONS-D-UTILISATION.md) et
[SECURITE-ET-CONFIDENTIALITE.md](SECURITE-ET-CONFIDENTIALITE.md).

## En cas de problème

| Symptôme | Solution |
|---|---|
| « Aucune instance Power BI Desktop détectée » | Ouvrez le rapport dans Power BI Desktop avant de lancer l'export. |
| Une fenêtre noire s'ouvre au lieu de l'interface | Python est absent ou incomplet. L'export fonctionne quand même en mode console. Pour l'interface, installez Python depuis python.org (ou le portail logiciel de l'entreprise) en gardant cochée l'option « tcl/tk and IDLE ». |
| « Fichiers impossibles à remplacer » | Un fichier de l'export précédent est ouvert dans Excel : fermez-le et relancez. |
| Les fichiers `DMV_*.csv` sont absents | Le poste ne permet pas de lire les statistiques du moteur. L'export reste utilisable ; les verdicts de nettoyage sont alors indicatifs. |

## Contenu du dossier

| Élément | Rôle |
|---|---|
| `Lancer-APEX.bat` | Point d'entrée : double-clic |
| `src\` | Code d'APEX (PowerShell et Python) |
| `docs\prompts\` | Bibliothèque de prompts |
| `config\` | Référentiel de bonnes pratiques utilisé par le prompt 4 |
| `TabularEditor\` | Tabular Editor 2 portable (licence MIT), utilisé en lecture seule |
| `wheels\` | Librairies de l'interface, installées sans Internet |
