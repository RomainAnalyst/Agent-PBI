# 7. Que casse ce changement ?

**Fichiers** : `Dependances_Objets.csv`, `22_Champs_Visuels.csv`, `23_Filtres.csv`,
`<Rapport>.model.json`

**Quand l'utiliser** : avant de renommer, supprimer ou modifier une mesure, une colonne ou une table.
**Résultat** : tout ce qui dépend de l'objet, un niveau de risque et la liste des contrôles à faire après le changement.
**Avant d'envoyer** : remplir les deux lignes « Objet » et « Changement » au début du prompt.

```
Objet : Table[Objet]
Changement (un seul) : renommer / supprimer / modifier la formule / changer le type / changer la source

Si la ligne « Objet » vaut encore « Table[Objet] », arrête-toi et demande-moi l'objet.

# Objectif
Dire tout ce que ce changement peut casser, et ce qu'il faudra contrôler ensuite.

# Fichiers
- Dependances_Objets.csv : pour chaque colonne et mesure, NbAppelants et la liste des Appelants (objets qui l'utilisent). Il fait foi.
- 22_Champs_Visuels.csv (Page, Visuel, TypeVisuel, Table, Champ) et 23_Filtres.csv (Niveau, Page, Visuel, Champ) : usages dans le rapport.
- <Rapport>.model.json : relations, colonnes de tri (sortByColumn), hiérarchies, rôles RLS, groupes de calcul.

# Ce que tu fais
1. Vérifie que l'objet existe. Sinon, arrête-toi et propose les 3 noms existants les plus proches.
2. Dépendances : lis ses Appelants, puis les Appelants de chacun, jusqu'au bout de la chaîne.
3. Rapport : pages, visuels et filtres qui utilisent l'objet ou un objet de la chaîne.
4. Modèle : relations, tris, hiérarchies et rôles RLS qui l'utilisent.
5. Risque : Faible (aucun usage), Moyen (usages seulement dans le modèle), Élevé (un visuel, un filtre, une relation, un tri ou un rôle RLS).

# Format de réponse
**En bref** — 3 lignes : l'objet, le niveau de risque, la raison.

**Impacts** — tableau : Catégorie (Mesures et colonnes, Visuels, Filtres, Relations et tris, Hiérarchies, RLS) | Éléments touchés | Effet du changement.

**Chaîne de dépendances** — arbre indenté, de l'objet jusqu'aux objets finaux.

**À contrôler après le changement** — liste ordonnée, du plus critique au moins critique.

**Non couvert par l'outil** — une ligne : signets, mise en forme conditionnelle, info-bulles de type page, autres rapports ou fichiers Excel connectés au même modèle.

N'écris aucun code.
```
