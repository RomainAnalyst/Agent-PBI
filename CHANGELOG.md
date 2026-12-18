# Historique des versions

## 1.0.0 (2026-12-18)

Première version diffusée.

- **Export** des métadonnées d'un rapport ouvert dans Power BI Desktop (Microsoft Store,
  installeur classique, *for Report Server*) : modèle sémantique, Power Query, rôles RLS,
  couche rapport (pages, visuels, filtres), statistiques du moteur (DMV).
- **Fichiers préparés pour l'IA** : `Diagnostic_IA.md`, `Nettoyage_Objets.csv`,
  `Dependances_Objets.csv`, `Volumetrie_Propre.csv`, `Sources_Par_Table.csv`,
  `Schema_Relations.svg`.
- **Bibliothèque de 11 prompts** : diagnostic express, alléger le modèle, relire le DAX,
  contrôler le standard, documenter, aide aux utilisateurs, analyse d'impact, assistant de
  création, et 3 prompts avancés.
- **Interface graphique** : lancer un export, rouvrir un export existant, copier le prompt et
  les fichiers à joindre. Mode console de secours sans Python.
- **Confidentialité** : masquage par défaut des adresses e-mail, des membres des rôles RLS et
  des identifiants des chaînes de connexion, dans tous les fichiers produits.
- **Documents de diffusion** : fiche sécurité et confidentialité, conditions d'utilisation,
  licence MIT, composants tiers.
