# 6. Aide pour les utilisateurs

**Fichiers** : `20_Pages.csv`, `22_Champs_Visuels.csv`, `03_Mesures.csv`

**Quand l'utiliser** : pour rédiger les fiches d'aide des indicateurs d'un rapport destiné aux opérationnels (panneaux d'aide, page d'aide).
**Résultat** : une fiche par indicateur, sans jargon technique, prête à coller dans le rapport.
**Avant d'envoyer** : facultatif, indiquer en première ligne une page ou une liste d'indicateurs pour cibler un lot.
**Recherche SharePoint** : utilisée pour retrouver définitions officielles, cibles, sources et contacts.

```
PÉRIMÈTRE (facultatif, une page ou des indicateurs séparés par des virgules ; vide = tous les indicateurs des pages visibles) :

# Objectif
Rédige les fiches d'aide des indicateurs de ce rapport pour des utilisateurs opérationnels : langage simple, aucun nom de fonction DAX ni terme de modélisation.

# Fichiers
- 20_Pages.csv : Page, Masquee.
- 22_Champs_Visuels.csv : Page, Visuel, Table, Champ.
- 03_Mesures.csv : Table, Mesure, Description, Expression_DAX.

# Ce que tu fais
1. Indicateurs : les mesures de 03_Mesures.csv affichées dans un visuel d'une page visible (Masquee = False), ou celles du périmètre demandé.
2. Pour chacun, cherche dans SharePoint un document qui le cite explicitement (note de cadrage, guide) : finalité, cible de l'année en cours, outil source, fréquence de mise à jour, contact. Ne retiens que des documents qui nomment l'indicateur ; sinon écris « [À compléter] ». N'invente jamais une cible ni un chiffre.
3. Traduis le DAX en règles métier : ce qui est compté, ce qui est exclu, la date prise en compte, les seuils de couleur éventuels.

# Format de réponse
Une fiche par indicateur, exactement sous cette forme :

Information sur l'indicateur [nom métier]
📌 CONCEPT — 2 à 3 phrases sur la finalité terrain. Exclusions : [liste ou « Aucune »].
🎯 OBJECTIF — But : [finalité de pilotage]. Cible de l'année : [cible du document ou « [À compléter] »].
🧮 CALCUL — [Nom] = [formule en mots simples, en gras]. Compté : [conditions]. Exclu : [conditions]. Période : [cumul annuel, instantané…].
🎨 COULEURS — 🟢 [règle] · 🟠 [règle] · 🔴 [règle] (bloc omis s'il n'y a pas de seuil).
⚠️ VIGILANCE — [condition de saisie dans l'outil source, effets de bord].
📄 Source : [titre exact du document ou « [À compléter] »]

Puis une section « Informations du rapport » : fréquence de rafraîchissement, systèmes sources, contact métier (« [À compléter] » si introuvable).

**À vérifier** — 3 puces maximum (cibles et définitions à faire valider par le référent métier).
```
