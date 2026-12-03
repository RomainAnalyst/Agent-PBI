# 3. Relire le DAX

**Fichiers** : `03_Mesures.csv`, `Dependances_Objets.csv` (facultatif)

**Quand l'utiliser** : avant une livraison, ou pour reprendre un modèle dont le DAX est difficile à lire ou lent.
**Résultat** : les problèmes DAX par type, et les 5 mesures à corriger en priorité avec une réécriture.

```
# Objectif
Repérer les mesures DAX à corriger en priorité et proposer pour chacune une version plus simple ou plus rapide.

# Fichiers
- 03_Mesures.csv : Table, Mesure, Description, Expression_DAX.
- Dependances_Objets.csv (facultatif) : NbAppelants = nombre d'objets qui utilisent la mesure. Une mesure très utilisée est prioritaire. Sans ce fichier, priorise par longueur d'expression et dis-le.

# Ce que tu fais
1. Repère ces problèmes, et seulement ceux-là :
   - FILTER sur une table entière dans CALCULATE, remplaçable par une condition sur une colonne ;
   - division avec « / » ou IFERROR au lieu de DIVIDE ;
   - même sous-expression répétée, à mettre dans une VAR ;
   - itérateur (SUMX, AVERAGEX, FILTER…) sur une table entière ;
   - valeur codée en dur (année, code, seuil) ;
   - mesure visible sans description.
2. Retiens les 5 mesures où corriger apporte le plus (gravité du problème × NbAppelants).
3. Pour chacune, propose une réécriture courte et dis si le résultat peut changer (valeurs vides, contexte de filtre).

# Format de réponse
**En bref** — 3 lignes : nombre de mesures, nombre avec au moins un problème, problème le plus fréquent.

**Problèmes par type** — tableau : Problème | Nombre de mesures | Exemples (3 maximum).

**Top 5 à corriger** — pour chacune :
- Table[Mesure] — le problème en une phrase
- le code proposé dans un bloc DAX, précédé de « Non testé »
- Résultat identique : oui, non ou à vérifier, avec la raison

**À vérifier** — 3 puces maximum.
```
