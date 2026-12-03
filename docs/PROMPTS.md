# Bibliothèque de prompts

Prompts à coller dans l'**assistant IA de l'entreprise**, avec les fichiers produits
par l'export. Le texte copié = règles communes ci-dessous + liste des fichiers à
joindre + prompt choisi.

## Comment s'en servir (3 étapes)

1. Lancer l'export, puis cliquer sur « Copier le prompt » (ou le choisir dans le menu console).
2. Dans l'assistant IA, joindre **uniquement** les fichiers listés pour ce prompt.
3. Coller (Ctrl+V) et envoyer.

**Pour commencer : prompt 1 (Diagnostic express)**, un seul fichier à joindre.

## Règles communes à tous les prompts

Premier bloc de code de ce fichier : c'est celui que lit l'outil. Ne pas insérer
d'autre bloc de code avant lui.

```
Règles de réponse :
1. Base-toi uniquement sur les fichiers joints. N'invente aucun nom : écris chaque objet sous la forme Table[Objet], tel qu'il figure dans les fichiers.
2. Les valeurs déjà calculées par l'outil (Verdict, Motif, TailleKo, Cardinalite, NbAppelants, chiffres de Diagnostic_IA.md) font foi : ne les recalcule pas.
3. Si un fichier manque ou semble tronqué, dis-le en une ligne et continue avec le reste.
4. Ne recopie aucune chaîne de connexion, adresse e-mail, nom de serveur ni chemin de fichier.
5. Réponse courte et concrète, en français : tableaux plutôt que paragraphes, aucune introduction ni explication de méthode. Marque « (à vérifier) » ce que tu déduis sans preuve dans les fichiers.
```

## Index des prompts

| # | Prompt | Pour quoi faire | Fichiers à joindre |
|---|---|---|---|
| 1 | [Diagnostic express](prompts/01-diagnostic-express.md) | Comprendre un rapport et savoir par quoi commencer | `Diagnostic_IA.md` |
| 2 | [Alléger le modèle](prompts/02-alleger-le-modele.md) | Quoi supprimer, quoi vérifier, gain mémoire | `Nettoyage_Objets.csv`, `Diagnostic_IA.md` |
| 3 | [Relire le DAX](prompts/03-relire-le-dax.md) | Mesures à corriger en priorité, réécritures | `03_Mesures.csv` (+ `Dependances_Objets.csv` facultatif) |
| 4 | [Contrôler le standard](prompts/04-controler-le-standard.md) | Écarts au standard : noms, DAX, RLS, Power Query | `<Rapport>.model.json` (+ `20_Pages.csv` facultatif) |
| 5 | [Documenter le modèle](prompts/05-documenter-le-modele.md) | Documentation technique au format du template | `<Rapport>.model.json`, `Sources_Par_Table.csv` (+ 2 facultatifs) |
| 6 | [Aide pour les utilisateurs](prompts/06-aide-utilisateurs.md) | Fiches d'aide des indicateurs, sans jargon | `20_Pages.csv`, `22_Champs_Visuels.csv`, `03_Mesures.csv` |
| 7 | [Que casse ce changement ?](prompts/07-que-casse-ce-changement.md) | Impact avant de renommer, supprimer, modifier | `Dependances_Objets.csv`, `22_Champs_Visuels.csv`, `23_Filtres.csv`, `<Rapport>.model.json` |
| 8 | [Avancé — Script de nettoyage réversible](prompts/08-avance-script-nettoyage.md) | Scripts Tabular Editor de marquage / retour arrière | 4 fichiers |
| 9 | [Avancé — Comparer deux versions](prompts/09-avance-comparer-versions.md) | Note de version entre deux exports | fichiers préfixés `A_` et `B_` |
| 10 | [Avancé — Migration Report Server → service](prompts/10-avance-migration-service.md) | Préparer la migration vers le service Power BI | 5 fichiers |
| 11 | [Assistant de création](prompts/11-assistant-creation.md) | Questions libres : expliquer une mesure, corriger un résultat, écrire du DAX / M, créer une table | `<Rapport>.model.json` (+ `Dependances_Objets.csv`, `22_Champs_Visuels.csv` facultatifs) |

Correspondance avec l'ancienne bibliothèque (14 prompts) : 1 = nouveau + ancien 11 ;
2 = anciens 1 + 7 ; 3 = ancien 4 ; 4 = anciens 2 + 5 + 9 ; 5 = anciens 3a + 3b ;
6 = ancien 6 ; 7 = ancien 8 ; 8, 9, 10 = anciens 10, 12, 13 (voir `DECISIONS.md` #027).

## Format d'un fichier de prompt

Le menu console et l'interface graphique construisent le texte copié de la même
façon (`src/Prompts.ps1`). Chaque fichier `docs/prompts/NN-xxx.md` suit ce gabarit,
contrôlé par `tests/Invoke-Tests.ps1` :

1. première ligne `# NN. Titre` (`NN` = numéro du nom de fichier) ;
2. une ligne `**Fichiers** : ...` (elle peut continuer sur les lignes suivantes
   jusqu'à une ligne vide) ;
3. **un seul** bloc de code, dont le contenu est le corps copié (quatre accents
   graves si le corps contient lui-même des blocs de code, comme le prompt 8).

Le corps suit toujours le même plan (sauf le prompt 11, conversationnel : un message d'accueil, puis le format « En bref / Détail / Code / À vérifier » à chaque question) : **Objectif** (1 phrase) → **Fichiers** →
**Ce que tu fais** (3 à 5 étapes) → **Format de réponse**, qui commence par
« En bref » (3 lignes) et se termine par « À vérifier » (3 puces maximum).
Viser 250 à 400 mots : un prompt plus long est moins bien suivi par l'IA.

## Le standard

Seul le prompt 4 consulte le standard : le fichier « Standard_developpement_Power_BI »
du dossier « 01 - Standards » du référentiel SharePoint. S'il est renommé ou déplacé,
modifier le prompt 4. Le dossier « 04 - BPA » est volontairement exclu : l'assistant
IA y trouvait un script Tabular Editor et le proposait à l'utilisateur. Les règles
vérifiées par le BPA de Tabular Editor ne sont pas recontrôlées par l'IA
(`DECISIONS.md` #022). La référence du standard citée par le prompt 5 est insérée
automatiquement depuis `config/standard-reference.json`.

## Limites à connaître

- L'usage des champs ne couvre ni la mise en forme conditionnelle ni les info-bulles
  de type page, et ne voit que ce rapport (un modèle partagé peut servir ailleurs).
- Les verdicts sont fiables quand `SourceAnalyse = DMV`, indicatifs quand
  `SourceAnalyse = Analyse textuelle`.
- Les colonnes de relation, de tri, de hiérarchie, de RLS et de table de dates ne
  sont jamais « Supprimable » (`DECISIONS.md` #012) ; la colonne `Motif` indique pourquoi.
- Aucun fichier ne contient de données métier. Ceux qui reprennent les requêtes
  Power Query (`<Rapport>.model.json`, `04_Partitions_PowerQuery.csv`,
  `12_SourcesDonnees.csv`) peuvent contenir des noms de serveurs, et les rôles RLS
  peuvent lister des adresses e-mail : la règle 4 interdit à l'IA de les recopier.
  `Diagnostic_IA.md`, `Nettoyage_Objets.csv` et `Dependances_Objets.csv` n'en
  contiennent pas.
