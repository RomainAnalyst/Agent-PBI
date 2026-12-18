# TODO : préparation du comité (lundi 7 décembre 2026)

Légende : `[ ]` à faire · `[~]` en cours · `[x]` terminé et vérifié (tests passés)

Règle anti-régression : aucune modification de l'étape 1 (Tabular Editor, port,
nom de base) ni de l'accès aux DMV (`Open-AsContext`). Script en PowerShell 5.1,
ASCII uniquement. Chaque correctif est couvert par `tests/Invoke-Tests.ps1`.

## A. Fiabilité : nettoyage de l'outil

- [x] A1. Purger les fichiers produits par un export précédent au début de chaque export
      (CSV, JSON, SVG, Resume.md, et le .bim si Tabular Editor doit le régénérer) ;
      arrêt avec un message clair si un fichier est verrouillé (ouvert dans Excel).
- [x] A2. Cache TempSaves de la couche rapport : ignoré en mode `-BimPath`, utilisé seulement
      si les tables qu'il référence existent dans le modèle (sinon repli sur le .pbix),
      et lu aussi pour Power BI Desktop for Report Server.
- [x] A3. `Lancer-Export.bat` : corriger le repli sur `python` (bug `%ERRORLEVEL%`),
      vérifier que l'interface peut démarrer (customtkinter importable) et sinon,
      basculer en mode console avec un message au lieu d'un échec silencieux.
- [x] A4. `requirements.txt` : version de customtkinter plafonnée (`<7`).
- [x] A5. Interface : message d'erreur visible si elle plante au démarrage.
- [x] A6. Tests de non-régression : fichiers périmés purgés, .bim fourni conservé.

## B. Prompts : moins nombreux, plus légers, réponses simples

- [x] B1. Le script calcule, l'IA rédige : nouveaux fichiers pré-agrégés
      - `Diagnostic_IA.md` : chiffres clés et constats déjà calculés (1 seul fichier à joindre)
      - `Nettoyage_Objets.csv` : verdict + poids mémoire + cardinalité par colonne et par mesure
      - `Dependances_Objets.csv` : nombre d'appelants et appelants par objet
      - `Volumetrie_Propre.csv` : noms de tables lisibles
- [x] B2. Règles communes : 9 règles (≈450 mots) → 5 règles courtes, sans contradiction ;
      plus de chemin local dans le texte copié.
- [x] B3. Gabarit unique et format de réponse fixe : En bref (3 lignes) → tableau d'actions → détail → À vérifier (3 puces).
- [x] B4. Bibliothèque : 14 prompts → 7 principaux + 3 avancés
      | Nouveau | Remplace |
      |---|---|
      | 1. Diagnostic express | nouveau + 11 (rapport hérité) |
      | 2. Alléger le modèle | 1 + 7 |
      | 3. Relire le DAX | 4 |
      | 4. Contrôler le standard (noms, DAX, RLS, Power Query) | 2 + 5 + 9 |
      | 5. Documenter le modèle (synthèse, puis fiches tables) | 3a + 3b |
      | 6. Aide pour les utilisateurs | 6 |
      | 7. Que casse ce changement ? | 8 |
      | 8. (avancé) Script de nettoyage réversible | 10 |
      | 9. (avancé) Comparer deux versions | 12 |
      | 10. (avancé) Migration Report Server → service | 13 |
- [x] B5. Catalogue de l'interface, `PROMPTS.md` et tests alignés ; décision consignée dans `DECISIONS.md`.
- [x] B6. Prompt 11 « Assistant de création » : questions libres sur le modèle (rôle d'une mesure,
      doublons, cumul, table calendrier ou de mesures). Joindre `<Rapport>.model.json`
      (+ `Dependances_Objets.csv`, `22_Champs_Visuels.csv` facultatifs). Catégorie « Assistant »
      dans l'interface ; `DECISIONS.md` #030.

## Hors périmètre pour l'instant (à valider plus tard)

- B7 (plusieurs fenêtres Power BI), B9, B10 (B8, masquage : fait, voir `DECISIONS.md` #032)
- Suppression du dossier `.venv/` en double et abîmé

## D. Interface : parcours utilisateur (04/12)

- [x] D1. Copier le prompt **et** les fichiers : bouton « Copier les fichiers » par prompt
      (presse-papiers Windows, comme un Ctrl+C dans l'explorateur), à coller par Ctrl+V dans la conversation.
- [x] D2. L'explorateur ne s'ouvre plus à la fin d'un export lancé depuis l'interface (`-SansOuverture`).
- [x] D3. Accueil : liste des exports déjà réalisés (rouvrables sans Power BI Desktop),
      « Choisir un autre dossier… », « Afficher le dossier des exports ».
- [x] D4. Accueil : mode d'emploi en 4 étapes et « Bon à savoir », toujours visibles.
- [x] D5. Interface sobre : thème clair/sombre selon Windows, une seule couleur d'accent,
      plus d'émojis ni de formules « IA », libellés en français courant.
- [x] D6. Lanceur : librairies livrées dans `wheels/` (installation sans Internet ni proxy),
      message dédié si tkinter est absent de l'installation Python.
- [ ] D7. Vérifier sur le poste professionnel que le collage de fichiers (Ctrl+V) est accepté
      par l'assistant utilisé ; sinon, glisser-déposer depuis le dossier.

## Correctif suite au premier essai réel (02/12)

- [x] F1. `model.json` signalé « tronqué » par l'assistant IA : le fichier était complet mais à moitié
      fait d'espaces (500 000 car.). Indentation allégée : 288 000 car. pour un contenu identique.
- [x] F2. `Diagnostic_IA.md` contient l'inventaire des tables et des pages : le prompt 1 n'a plus besoin du `model.json`.
- [x] F3. Faute « modéle » → « modèle » dans `Sources_Par_Table.csv`.
- [x] F4. Prompt 1 resserré après l'essai réel : « En bref » en 3 phrases de 25 mots maximum,
      3 exemples maximum par action, une seule action par famille de problème.

## À valider sur le poste professionnel (avant lundi)

- [x] V1. Export réel avec Power BI Desktop ouvert : validé sur un rapport réel de référence
      (518 colonnes sur 518 avec un poids, noms de tables lisibles dans `Volumetrie_Propre.csv`).
- [ ] V2. Même export avec Power BI Desktop for Report Server.
- [x] V3. Prompt 1 (Diagnostic express) testé sur le rapport de référence : chiffres conformes au diagnostic, aucun objet
      inventé, rôle du rapport compris, risque RLS sur les tables sans relation détecté. Retouches de
      forme appliquées (F4) ; un dernier essai rapide est conseillé avant lundi.
- [x] V4. Prompt 2 (Alléger le modèle) sur le rapport de référence : réponse jugée de bonne qualité.
- [ ] V5. Prompt 5 (Documenter le modèle) sur le rapport de référence (vérifie que le `model.json` allégé est lu en entier).
- [x] V6. Prompt 11 (Assistant de création) testé : répond sur n'importe quelle métadonnée du modèle
      et génère du DAX simple qui tient compte des relations.

## Points à présenter au comité (issus de l'essai sur le rapport de référence)

- Gain chiffré : 73 995 Ko supprimables sur 98 535 Ko de colonnes (75 %), 314 colonnes et 32 mesures.
- Fiabilité : chiffres calculés par l'outil (DMV), repris sans erreur par l'IA.
- Valeur ajoutée de l'IA : rapprochement de constats (RLS portée par `Annuaire` seule + 10 tables sans relation).
- Prompt 11 : un assistant développeur qui connaît le modèle (explique une mesure, écrit du DAX
  adapté aux relations existantes).
- Précaution à dire à l'oral : contrôle rapide avant suppression (mise en forme conditionnelle,
  info-bulles de type page, autres rapports sur le même modèle ne sont pas couverts).
