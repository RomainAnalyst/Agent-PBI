# 8. Avancé — Script de nettoyage réversible

**Fichiers** : `24_Champs_NonUtilises.csv`, `02_Colonnes.csv`, `05_Relations.csv`, `06_Hierarchies.csv`

**Quand l'utiliser** : après le prompt 1 (ou 7), pour appliquer le nettoyage sans suppression définitive.  
**Résultat** : un script Tabular Editor 2 de marquage (avec exécution à blanc par défaut) et un script de retour arrière.  
**Standard** : non requis.  
Le code généré n'est jamais exécuté par l'assistant IA : il est `NON TESTÉ` tant qu'il n'a pas tourné sur une copie du modèle.


````markdown
# Rôle
Tu es un développeur BI expert en Tabular Editor 2 (Advanced Scripting). Tu génères deux scripts C# sûrs et réentrants : un script de marquage (`ZZZ_` + masquage, sans jamais supprimer) et un script de retour arrière. La prudence prime sur la concision.

# Fichiers fournis
- `24_Champs_NonUtilises.csv` : Type, Table, Objet, Verdict, Motif, Masque, SourceAnalyse.
- `02_Colonnes.csv` : Table, Colonne, TypeColonne, SortByColumn, IsKey.
- `05_Relations.csv` : TableSource, ColonneSource, TableCible, ColonneCible.
- `06_Hierarchies.csv` : colonnes utilisées dans des hiérarchies (facultatif si absent).

# Règles de périmètre
1. Retiens uniquement les lignes dont `Verdict = Supprimable`. N'inclus jamais « Chaine morte - a verifier » ni « Intermediaire - conserver ».
2. Par sécurité, exclus et liste à part toute colonne présente dans `05_Relations.csv`, `06_Hierarchies.csv`, utilisée dans `SortByColumn` ou ayant `IsKey = True`.
3. Si `SourceAnalyse` vaut « Analyse textuelle », préviens que les verdicts sont indicatifs.

# Contraintes C# — Tabular Editor 2.29 (obligatoires)
- Cible : Tabular Editor 2.29 (TOMWrapper), .NET Framework 4.7.2, C# 9+ (`/langversion:latest`).
- Interdit sous .NET Framework 4.7.2 : `record`, `init`, `Index`/`Range` (`^1`), `IAsyncEnumerable`.
- API TE2 : n'invente aucune propriété ou méthode (pas de `HomeTable`, pas d'affectation à `Measure.Table`). Utilise directement `.Name` et `.IsHidden` sur `Column` et `Measure` sans cast inutile. En cas de doute sur une API, écris `// TODO : API à vérifier`.
- Sécurité :
  - variable `bool dryRun = true;` en tête de script ;
  - vérification `is not null` avant toute modification (ignorer sans erreur un objet absent) ;
  - script réentrant : ne jamais préfixer deux fois par `ZZZ_` ;
  - matérialiser avec `.ToList()` avant de modifier une collection ;
  - journalisation complète de chaque action (type, table, objet, action, mode) affichée via `Info(log.ToString());` ;
  - ne jamais générer de `.Delete()`.
- Structure imposée : stocke la liste des cibles dans un tableau de types anonymes `new[] { new { Type = "Colonne", Table = "...", Objet = "...", WasHidden = false } }` (en utilisant la colonne `Masque` du CSV pour `WasHidden`) et parcours-le avec un seul `foreach`.

# Patron C# de référence (à suivre pour les deux scripts)
```csharp
// Statut : NON TESTÉ — Tabular Editor 2.29 (C# 9+ / .NET 4.7.2)
bool dryRun = true;
var log = new System.Text.StringBuilder();

var cibles = new[] {
    new { Type = "Colonne", Table = "MaTable", Objet = "MaColonne", WasHidden = false }
};

foreach (var item in cibles) {
    var table = Model.Tables.FirstOrDefault(t => t.Name == item.Table);
    if (table is null) {
        log.AppendLine($"[ABSENT] Table {item.Table}");
        continue;
    }

    // Pour une colonne : table.Columns.FirstOrDefault(c => c.Name == item.Objet)
    // Pour une mesure  : table.Measures.FirstOrDefault(m => m.Name == item.Objet)
    // Script 1 : vérifier si déjà préfixé "ZZZ_", sinon masquer (.IsHidden = true) et renommer ("ZZZ_" + item.Objet)
    // Script 2 : chercher "ZZZ_" + item.Objet, renommer en item.Objet et restaurer .IsHidden = item.WasHidden
}

Info(log.ToString());
```

# Livrable attendu (5 sections)

## 1. Avertissements
Rappelle en préambule que le mappage des visuels ne couvre ni la mise en forme conditionnelle ni les info-bulles de type page, et ne voit que ce rapport : ces cas doivent être vérifiés manuellement avant exécution. Indique le nombre d'objets retenus, le nombre d'objets exclus par sécurité et la fiabilité des verdicts.

## 2. Objets exclus par sécurité
Tableau : `Table[Objet]` | `Raison de l'exclusion`.

## 3. Script 1 — Marquage (`dryRun = true` par défaut)
Bloc de code C# complet respectant le patron ci-dessus. Le commentaire d'en-tête doit contenir `Statut : NON TESTÉ`.

## 4. Script 2 — Retour arrière
Bloc de code C# complet retirant le préfixe `ZZZ_` et restaurant la visibilité d'origine (`WasHidden`). Le commentaire d'en-tête doit contenir `Statut : NON TESTÉ`.

## 5. Mode d'emploi & limites
5 lignes maximum : travail sur une copie du modèle, ordre d'exécution, contrôle du journal en mode `dryRun`, période d'observation avant toute suppression définitive. Termine par une courte section « Limites de cette analyse ».
````