# APEX : fiche sécurité et confidentialité

Destinée à la DSI, au RSSI et au DPO. Elle décrit ce que fait APEX sur le poste et les données
qu'il produit. Tout se vérifie dans le code source, public et lisible : APEX est écrit
uniquement en scripts. Le seul exécutable fourni est Tabular Editor 2, logiciel open source
diffusé tel quel par son éditeur.

## En une phrase

APEX est un ensemble de scripts PowerShell et Python, exécutés **localement, sans droits
administrateur et sans installation**. Il lit **en lecture seule** la structure d'un modèle Power
BI ouvert sur le poste et écrit des fichiers texte (CSV, JSON, Markdown, SVG) dans le dossier
Documents de l'utilisateur.

## Ce qu'APEX fait

| Action | Détail |
|---|---|
| Lit la liste des processus | Repère la fenêtre Power BI Desktop ouverte et le port local de son moteur. |
| Se connecte à `localhost` | Au moteur Analysis Services local de Power BI Desktop, sur le poste uniquement. |
| Lance Tabular Editor 2 (fourni) | Option `-B` : sauvegarde de la définition du modèle dans un fichier `.bim`. Lecture seule. |
| Exécute des requêtes DMV | Requêtes `SELECT` sur les vues système (`$SYSTEM.DISCOVER_*`, `TMSCHEMA_*`) : dépendances, volumétrie, cardinalités. |
| Lit le fichier `.pbix` / `.pbip` | Couche rapport (pages, visuels, filtres), par lecture du fichier sur disque. |
| Écrit des fichiers | Dans `%USERPROFILE%\Documents\PowerBI_Metadata\<rapport>\`. |
| Copie dans le presse-papiers | Le texte d'un prompt ou des fichiers, à la demande de l'utilisateur. |

## Ce qu'APEX ne fait pas

- **Aucune modification** du rapport, du modèle ou des sources de données.
- **Aucune lecture des lignes de données** : uniquement la structure et des statistiques
  (nombre de lignes, taille mémoire, nombre de valeurs distinctes).
- **Aucun envoi réseau** : aucun appel vers Internet, une API ou un service d'IA. L'envoi à un
  assistant IA est un geste manuel de l'utilisateur (copier-coller).
- **Aucune télémétrie**, aucun compte, aucune clé d'API.
- **Aucune persistance** : pas de service, de tâche planifiée ni de clé de registre. Supprimer le
  dossier suffit à désinstaller APEX.

## Flux réseau

| Flux | Quand | Destination |
|---|---|---|
| Moteur Power BI local | Chaque export | `localhost` uniquement |
| Installation des librairies de l'interface | Premier lancement, **seulement si** l'installation hors ligne depuis `wheels\` échoue | `pypi.org` via `pip` (repli ; bloquable sans gêner l'outil, qui bascule alors en mode console) |

## Exécution et droits

- **Droits** : utilisateur standard. Aucune élévation.
- **Politique d'exécution PowerShell** : `Lancer-APEX.bat` appelle PowerShell avec
  `-ExecutionPolicy Bypass` **pour ce seul processus**. Il ne modifie pas la politique du poste.
  Il lance aussi `Unblock-File` sur le dossier d'APEX uniquement, pour retirer la marque
  « téléchargé depuis Internet » posée par Windows.
- **Python** : un environnement virtuel est créé dans le dossier d'APEX (`venv\`). L'installation
  Python du poste n'est pas modifiée.
- **PowerShell** : Windows PowerShell 5.1, livré avec Windows.

## Données produites et données personnelles

Les fichiers produits décrivent le modèle : noms de tables, colonnes et mesures, formules DAX,
requêtes Power Query, rôles de sécurité, pages et visuels. Ils peuvent contenir deux catégories
d'informations sensibles, traitées ainsi :

| Information | Où | Traitement par défaut |
|---|---|---|
| Adresses e-mail | Membres des rôles RLS, filtres DAX (`USERPRINCIPALNAME() = "…"`), descriptions, Power Query, rapport | Remplacées par un pseudonyme `utilisateur_N@masque.invalid`, identique dans tous les fichiers d'un même export |
| Comptes des membres RLS (`DOMAINE\compte`, identifiants) | Rôles RLS | Pseudonyme ; identifiant technique remplacé par `***` |
| Identifiants et mots de passe | Chaînes de connexion, Power Query (`User ID`, `Password`, `uid`, `pwd`, `AccountKey`, `SharedAccessSignature`) | Remplacés par `***` |

- Le masquage s'applique à tous les fichiers produits, y compris le `.bim` généré. Il est
  couvert par un test automatisé (`tests\Invoke-Tests.ps1`).
- Il peut être désactivé (option `-SansMasquage` en ligne de commande, absente de l'interface)
  pour un usage strictement local. Le fichier `Resume.md` de l'export le signale alors
  explicitement.
- **Restent visibles** : les noms de serveurs et de bases de données, les noms des objets du
  modèle, et les valeurs littérales écrites dans les formules DAX ou les filtres du rapport
  (par exemple `Region = "Nord"`). Le masquage repose sur des motifs : il ne reconnaît pas un nom
  de personne écrit en clair dans une formule. L'utilisateur relit ce qu'il transmet.
- **Conservation** : les exports restent dans le dossier Documents de l'utilisateur jusqu'à ce
  qu'il les supprime. Ils suivent donc la politique du poste : sauvegarde, et synchronisation
  OneDrive si le dossier Documents est redirigé.

## Usage avec un assistant IA

APEX prépare le texte et les fichiers ; l'utilisateur les colle lui-même dans un assistant IA.
Le choix de l'assistant relève de la politique de l'entreprise. Les conditions d'utilisation
d'APEX imposent un **assistant validé par l'entreprise** et interdisent l'usage de comptes
personnels.

## Composants tiers

Tabular Editor 2 (MIT), customtkinter (MIT), darkdetect (BSD-3-Clause), packaging (Apache-2.0
ou BSD-2-Clause). Détail et versions : [COMPOSANTS-TIERS.md](COMPOSANTS-TIERS.md).

## Intégrité du paquet

Chaque version publiée sur GitHub est accompagnée de l'empreinte SHA-256 de son zip
(fichier `.sha256` et notes de version). Vérification :

```powershell
Get-FileHash .\APEX-v1.0.0.zip -Algorithm SHA256
```

## Points à valider par l'entreprise

APEX fournit ces éléments pour faciliter l'analyse ; la validation reste celle de la DSI et du DPO :

- l'assistant IA autorisé pour cet usage, et le niveau de confidentialité des modèles concernés ;
- l'utilisation de Python sur les postes (sinon : mode console, sans interface) ;
- l'exécution de scripts PowerShell téléchargés (le fichier `.bat` lance PowerShell avec
  `-ExecutionPolicy Bypass` pour son propre processus).
