# Composants tiers

APEX redistribue les composants suivants, sans modification, sous leur propre licence.

| Composant | Version | Dossier | Licence | Auteur |
|---|---|---|---|---|
| Tabular Editor 2 (portable) | 2.29.0 | `TabularEditor\` | MIT (`TabularEditor\license-TabularEditor.txt`) | Tabular Editor ApS |
| Composants intégrés à Tabular Editor 2 | voir le dossier | `TabularEditor\` | Licences fournies dans `TabularEditor\` (`license-*.txt`, `TabularEditor-license.rtf`) | divers, dont Microsoft (Analysis Services, MSAL) |
| customtkinter | 6.0.0 | `wheels\` | MIT | Tom Schimansky |
| darkdetect | 0.8.0 | `wheels\` | BSD-3-Clause | Alberto Sottile |
| packaging | 26.4 | `wheels\` | Apache-2.0 ou BSD-2-Clause | Donald Stufft et contributeurs |

Les textes de licence des librairies Python sont inclus dans chaque fichier `.whl`
(`*.dist-info/LICENSE*`).

Prérequis non fournis, installés séparément par l'utilisateur ou l'entreprise :
Power BI Desktop (Microsoft), Windows PowerShell 5.1 (Microsoft), Python 3.10+ (Python Software
Foundation, licence PSF).

## Mettre à jour Tabular Editor 2

Remplacez le contenu de `TabularEditor\` par celui du nouveau zip portable
(`TabularEditor.Portable.zip`, publié sur le dépôt GitHub de Tabular Editor 2). Copiez **tous**
les fichiers : depuis la version 2.29, l'exécutable seul ne démarre pas sans ses DLL. Mettez
ensuite à jour la version indiquée ci-dessus.
