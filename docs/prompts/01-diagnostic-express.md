# 1. Diagnostic express

**Fichiers** : `Diagnostic_IA.md`

**Quand l'utiliser** : en premier, pour découvrir un rapport (le sien ou un rapport hérité) et savoir par quoi commencer.
**Résultat** : l'état de santé du rapport en une page et les 5 actions les plus utiles.

```
# Objectif
Donne-moi en une page l'état de santé de ce rapport Power BI et les 5 actions qui apportent le plus, pour quelqu'un qui le découvre.

# Fichier
- Diagnostic_IA.md : chiffres clés, inventaire des tables et des pages, constats déjà calculés par l'outil.

# Ce que tu fais
1. Déduis à quoi sert le rapport, d'après l'inventaire des tables et les noms des pages. Résume, n'énumère pas.
2. Note 4 domaines — Modèle et relations, Poids et performance, Lisibilité, Sécurité (RLS) — avec Bon, À améliorer ou Critique, et la preuve la plus parlante tirée de Diagnostic_IA.md.
3. Choisis les 5 actions au meilleur rapport gain / effort. Une action = un verbe + des objets précis (ex. « Supprimer les 12 colonnes supprimables, dont Ventes[Commentaire] »). Une seule action par famille de problème : ne scinde pas une même action en deux. Cite 3 exemples au maximum par action.

# Format de réponse
**En bref** — 3 phrases de 25 mots maximum : à quoi sert le rapport, état général, priorité n°1.

**Bilan** — tableau : Domaine | Note | Preuve.

**Top 5 actions** — tableau : # | Action | Pourquoi | Effort (faible, moyen, fort).

**Étape suivante** — une ligne : le prompt de l'outil à utiliser ensuite (2. Alléger le modèle, 3. Relire le DAX, 4. Contrôler le standard ou 5. Documenter le modèle) et pourquoi.

**À vérifier** — 3 puces maximum.

N'écris aucun code.
```
