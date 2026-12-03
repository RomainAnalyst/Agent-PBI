# src/ui_catalogue.py
"""Catalogue des prompts, aligné avec docs/prompts/ (contrôlé par tests/Invoke-Tests.ps1).

7 prompts principaux, du plus utile au plus spécialisé, puis 3 prompts avancés,
puis l'assistant de création (questions libres sur le modèle).
"""

CATALOGUE_PROMPTS = [
    {
        "id": "1", "categorie": "Audit & Qualité", "titre": "Diagnostic express — par quoi commencer ?",
        "fichiers": ["Diagnostic_IA.md"],
        "fichier_md": "01-diagnostic-express.md"
    },
    {
        "id": "2", "categorie": "Optimisation", "titre": "Alléger le modèle",
        "fichiers": ["Nettoyage_Objets.csv", "Diagnostic_IA.md"],
        "fichier_md": "02-alleger-le-modele.md"
    },
    {
        "id": "3", "categorie": "Optimisation", "titre": "Relire le DAX",
        "fichiers": ["03_Mesures.csv", "Dependances_Objets.csv"],
        "facultatifs": ["Dependances_Objets.csv"],
        "fichier_md": "03-relire-le-dax.md"
    },
    {
        "id": "4", "categorie": "Audit & Qualité", "titre": "Contrôler le standard (noms, DAX, RLS, Power Query)",
        "fichiers": ["<Rapport>.model.json", "20_Pages.csv"],
        "facultatifs": ["20_Pages.csv"],
        "fichier_md": "04-controler-le-standard.md"
    },
    {
        "id": "5", "categorie": "Documentation", "titre": "Documenter le modèle",
        "fichiers": ["<Rapport>.model.json", "Sources_Par_Table.csv", "Volumetrie_Propre.csv", "Diagnostic_IA.md"],
        "facultatifs": ["Volumetrie_Propre.csv", "Diagnostic_IA.md"],
        "fichier_md": "05-documenter-le-modele.md"
    },
    {
        "id": "6", "categorie": "Documentation", "titre": "Aide pour les utilisateurs",
        "fichiers": ["20_Pages.csv", "22_Champs_Visuels.csv", "03_Mesures.csv"],
        "fichier_md": "06-aide-utilisateurs.md"
    },
    {
        "id": "7", "categorie": "Audit & Qualité", "titre": "Que casse ce changement ?",
        "fichiers": ["Dependances_Objets.csv", "22_Champs_Visuels.csv", "23_Filtres.csv", "<Rapport>.model.json"],
        "fichier_md": "07-que-casse-ce-changement.md"
    },
    {
        "id": "8", "categorie": "Migration & Suivi", "titre": "Avancé — Script de nettoyage réversible",
        "fichiers": ["24_Champs_NonUtilises.csv", "02_Colonnes.csv", "05_Relations.csv", "06_Hierarchies.csv"],
        "facultatifs": ["06_Hierarchies.csv"],
        "fichier_md": "08-avance-script-nettoyage.md"
    },
    {
        "id": "9", "categorie": "Migration & Suivi", "titre": "Avancé — Comparer deux versions",
        "fichiers": ["01_Tables.csv", "02_Colonnes.csv", "03_Mesures.csv", "05_Relations.csv", "09_Roles_RLS.csv", "20_Pages.csv", "21_Visuels.csv", "22_Champs_Visuels.csv"],
        "facultatifs": ["09_Roles_RLS.csv"],
        "fichier_md": "09-avance-comparer-versions.md"
    },
    {
        "id": "10", "categorie": "Migration & Suivi", "titre": "Avancé — Migration Report Server vers le service",
        "fichiers": ["00_Modele.csv", "<Rapport>.model.json", "04_Partitions_PowerQuery.csv", "08_ExpressionsPartagees.csv", "12_SourcesDonnees.csv"],
        "facultatifs": ["08_ExpressionsPartagees.csv", "12_SourcesDonnees.csv"],
        "fichier_md": "10-avance-migration-service.md"
    },
    {
        "id": "11", "categorie": "Assistant", "titre": "Assistant de création (questions libres)",
        "fichiers": ["<Rapport>.model.json", "Dependances_Objets.csv", "22_Champs_Visuels.csv"],
        "facultatifs": ["Dependances_Objets.csv", "22_Champs_Visuels.csv"],
        "fichier_md": "11-assistant-creation.md"
    }
]
