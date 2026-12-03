# 2. Alléger le modèle

**Fichiers** : `Nettoyage_Objets.csv`, `Diagnostic_IA.md`

**Quand l'utiliser** : avant de nettoyer un modèle, ou quand un rapport est lent ou trop lourd.
**Résultat** : ce qu'on peut supprimer sans risque, ce qu'il faut vérifier, le gain mémoire et les autres pistes d'allègement.

```
# Objectif
Rendre le modèle plus léger et plus rapide sans rien casser : ce qu'on peut supprimer, ce qu'il faut vérifier, et le gain attendu.

# Fichiers
- Nettoyage_Objets.csv : une ligne par colonne et par mesure, déjà analysée par l'outil. Colonnes : Type, Table, Objet, Verdict, Motif, Masque, TailleKo, Cardinalite, NbLignes, DataType, Calculee, SourceAnalyse.
- Diagnostic_IA.md : relations, tables de dates automatiques, volumétrie.

# Ce que tu fais
1. Si SourceAnalyse vaut « Analyse textuelle », commence par : « Verdicts indicatifs : à confirmer avant suppression. »
2. À supprimer : les lignes Verdict = Supprimable. Colonnes d'abord, par TailleKo décroissante, puis mesures. Additionne TailleKo des colonnes dont la taille est connue.
3. À vérifier : les lignes Verdict = Chaine morte - a verifier (objets utilisés seulement par d'autres objets inutilisés).
4. Autres gains, à partir des deux fichiers : colonnes texte ou date/heure à forte Cardinalite, identifiants techniques (Cardinalite proche de NbLignes), tables de dates automatiques, relations bidirectionnelles ou plusieurs-à-plusieurs.
Ne propose jamais de supprimer un objet dont le Verdict est « Intermediaire - conserver » ou « Utilise dans un visuel ».

# Format de réponse
**En bref** — 3 lignes : nombre d'objets supprimables, gain mémoire estimé, fiabilité des verdicts.

**À supprimer** — tableau : Table[Objet] | Type | TailleKo | Masqué. 20 lignes maximum, puis « + N autres ».

**À vérifier avant de supprimer** — tableau : Table[Objet] | Type | Pourquoi.

**Autres gains** — tableau : Objet | Constat | Action conseillée | Effort. 5 lignes maximum.

**Avant de supprimer** — 2 puces : supprimer de préférence dans Power Query ; un objet visible peut servir à un autre rapport, à une mise en forme conditionnelle ou à une info-bulle de type page, que l'outil ne voit pas.

N'écris aucun code.
```
