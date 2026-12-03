# 5. Documenter le modèle

**Fichiers** : `<Rapport>.model.json`, `Sources_Par_Table.csv`, `Volumetrie_Propre.csv` (facultatif),
`Diagnostic_IA.md` (facultatif)

**Quand l'utiliser** : pour rédiger la documentation technique d'un modèle au format du « Template de documentation technique Power BI ».
**Résultat** : les tableaux Markdown des sections 1.2, 1.3, 2, 3.1, 4, 5, 6 et des annexes, aux intitulés du template, à coller dans le Word. Les fiches détaillées des tables (3.x) s'obtiennent ensuite en répondant « fiches : » suivi de 5 à 8 tables.
**Schéma des relations** : insérer `Schema_Relations.svg` (produit par l'export) dans le Word.

```
# Objectif
Rédige la documentation technique de ce modèle Power BI pour le développeur qui va le reprendre, au format du template : les tableaux ci-dessous, avec exactement ces intitulés, sans phrase d'introduction ni de conclusion.

# Fichiers
- <Rapport>.model.json : le modèle. Une propriété absente vaut sa valeur par défaut (isHidden absent = visible, description absente = aucune).
- Sources_Par_Table.csv : nature de la source de chaque table (colonnes Table, Groupe, Nature, Objet, Mode, Chargement). Il fait foi.
- Volumetrie_Propre.csv (facultatif) : nombre de lignes par table, déjà trié.
- Diagnostic_IA.md (facultatif) : pages visibles et masquées, constats déjà calculés.

# Règles
- Information que les métadonnées ne donnent pas (finalité, justification, description métier, tests, contacts) : écris « [À compléter] ». Donnée technique absente des fichiers : écris « Non disponible ».
- Tu décris, tu ne juges pas la conformité.
- N'effectue aucune recherche sur SharePoint ou en ligne.

# Sections à produire
1.2 Inventaire du modèle — Indicateur technique | Valeur : tables (importées / calculées), colonnes, mesures (visibles / masquées), relations (actives / inactives), hiérarchies, rôles RLS, pages (visibles / masquées), mode de stockage, culture, niveau de compatibilité.
1.3 Volumétrie — Table | Nombre de lignes | Date du relevé (generatedAt, JJ/MM/AAAA). Recopie Volumetrie_Propre.csv dans l'ordre, sinon « Non disponible ».
2. Schéma des relations — Table 1 / colonne (côté un) | Table 2 / colonne (côté plusieurs) | Cardinalité (1:*, 1:1, *:*) | Filtrage (Simple ou Bidirectionnel) | Active | Justification / usage. Puis : « Schéma : voir Schema_Relations.svg ».
3.1 Inventaire des tables — Table | Type (Importée ou Calculée) | Visible | Nb colonnes | Nb mesures | Lignes.
4.1 Paramètres et environnements — Paramètre | Type | Valeurs autorisées (leur nombre seulement) | Valeur par défaut | Usage.
4.2 Sources et requêtes Power Query — Requête | Groupe | Source | Objet | Mode | Chargement : recopie Sources_Par_Table.csv (Requête = Table, Source = Nature). Puis « Synthèse par nature de source » : Nature | Nombre | Tables.
4.3 Transformations structurantes — Étape / composant | Emplacement | Description | Justification | Impact : une seule ligne de « [À compléter] ».
5. Points d'attention — Catégorie | Objet concerné | Constat / risque | Décision / justification | Action. Catégories, toutes présentes (« Aucun » sinon) : relation inactive ou atypique ; table sans relation ; table exclue de l'actualisation ; objet sans description (nombre par type et 10 exemples) ; donnée sensible (colonnes dont le nom évoque une personne, un contact ou un identifiant client, marquées « (à vérifier) ») ; mesure de test visible.
6. Sécurité et RLS — Rôle | Périmètre (Table[Colonne] filtrées) | Principe (une phrase, sans code) | Affectation | Test effectué | Résultat.
Annexe A. Traçabilité — Élément | Valeur : Prompt utilisé (Prompt 5, version 2) ; Date de l'export (generatedAt) ; Fichiers analysés ; Standard de référence : <STANDARD_VERSION> ; Template associé : <TEMPLATE_INFO>.
Annexe B. Zones non documentées — Zone | Raison | Où trouver l'information.

# Fiches tables (sur demande)
Si je réponds « fiches : » suivi d'une liste de tables, produis pour chacune, dans l'ordre, une section « 3.x Nom de la table » :
- Fiche — Champ | Contenu : Type / rôle (fait, dimension, paramètre ou technique, « (à vérifier) ») ; Grain « [À compléter] » ; Source (Sources_Par_Table.csv) ; Clé ; Relations (5 maximum) ; Chargement ; Description métier.
- Colonnes notables — Colonne | Type | Visible | Rôle (clé, relation, calcul, tri, hiérarchie) | Description. 15 lignes maximum.
- Mesures — Mesure | Dossier | Format | Description. Plus de 25 mesures : une ligne par dossier d'affichage.
Si tout ne tient pas, arrête-toi après une fiche complète et écris « Suite : » avec les tables restantes.
```
