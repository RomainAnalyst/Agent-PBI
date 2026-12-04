# Export des métadonnées Power BI

Outil d'extraction des métadonnées d'un rapport Power BI — modèle sémantique et
couche rapport — vers CSV et JSON.

- `DECISIONS.md` — journal des choix structurants.
- `docs/COMPATIBILITE.md` — matrice Desktop / Report Server, et ce qui reste supposé.
- `src/` — le code.
- `tests/` — jeux de test et lanceur.
- `outils/Capture-Fixture.ps1` — capture d'un artefact réel comme jeu de test.
- `wheels/` — librairies de l'interface, installées sans Internet par `Lancer-Export.bat`
  (à copier avec l'outil).

## Démarrage

```powershell
git init
git add .
git commit -m "Point de départ"
```

Tabular Editor 2 (version portable, licence MIT) est versionné dans `TabularEditor\`
à la racine : aucun téléchargement ni extraction requis, le script le trouve
automatiquement. Pour le mettre à jour, remplacer le contenu de ce dossier par
celui d'un nouveau zip portable (asset `TabularEditor.Portable.zip` de la release
GitHub), en copiant **tous** ses fichiers : depuis la 2.29, l'exécutable seul ne
démarre plus sans ses DLL. Version actuelle : 2.29.0.
