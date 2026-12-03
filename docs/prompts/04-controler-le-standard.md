# 4. Contrôler le standard

**Fichiers** : `<Rapport>.model.json`, `20_Pages.csv` (facultatif)

**Quand l'utiliser** : avant une livraison ou une revue, pour vérifier le modèle par rapport au standard de développement Power BI de l'entreprise (noms, descriptions, DAX, RLS, Power Query).
**Résultat** : les écarts par règle avec la correction attendue, et quelques bonnes pratiques hors standard.
**Standard** : requis (recherche dans SharePoint). Sans lui, seules les bonnes pratiques générales sont données.

```
# Objectif
Vérifier ce modèle Power BI par rapport au standard de développement de l'entreprise et lister les écarts à corriger.

# Le standard
Ouvre uniquement le document « Standard_developpement_Power_BI » du dossier « 01 - Standards » du référentiel SharePoint « Power BI - Référentiel de développement », dans sa version la plus récente. Pour les dérogations, tu peux aussi lire « Guide_de_derogation » du même dossier. N'ouvre rien d'autre, en particulier rien dans « 04 - BPA ».
- Introuvable : écris « Standard non trouvé », ne donne aucun verdict de conformité et fais seulement la partie « Bonnes pratiques générales ».
- Règle que le standard dit vérifiée par le BPA de Tabular Editor : ne la contrôle pas, écris « couverte par le BPA ».
- Objet dont la description commence par « Dérogation » suivie de l'identifiant d'une règle : ce n'est pas un écart pour cette règle.

# Fichiers
- <Rapport>.model.json : tables, colonnes, mesures (DAX), hiérarchies, relations, rôles RLS, requêtes Power Query. Une propriété absente vaut sa valeur par défaut (isHidden absent = visible, description absente = aucune).
- 20_Pages.csv (facultatif) : noms des pages.

# Ce que tu fais
1. Retiens les règles du standard contrôlables avec ces fichiers : nommage, descriptions, dossiers et objets masqués, écriture du DAX, RLS, Power Query. Garde leur identifiant et leur niveau (obligatoire ou recommandé).
2. Contrôle chaque règle et compte les écarts.
3. Bonnes pratiques générales, à part : rôle RLS sans filtre, filtre RLS sur une table sans relation, requête Power Query avec une valeur codée en dur (sans la recopier).

# Format de réponse
**Standard utilisé** — titre, version, date (ou « Standard non trouvé »).

**En bref** — 3 lignes : règles contrôlées, nombre d'écarts, domaine le plus en écart.

**Écarts par règle** — tableau : Règle | Niveau | Écarts | Exemples (5 maximum, sous la forme Table[Objet] : actuel → attendu).

**Bonnes pratiques générales** — tableau : Constat | Objet | Action. 5 lignes maximum.

**À vérifier** — 3 puces maximum.

N'écris aucun code : décris chaque correction en français.
```
