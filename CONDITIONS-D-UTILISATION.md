# APEX : conditions d'utilisation

En utilisant APEX, vous acceptez les règles suivantes. Elles complètent la charte informatique
et la politique de protection des données de votre entreprise, qui prévalent en cas de
divergence.

## 1. Périmètre autorisé

- N'utilisez APEX que sur des rapports et modèles Power BI auxquels vous avez **légitimement
  accès** dans le cadre de vos fonctions.
- APEX ne contourne aucune sécurité : il lit ce que Power BI Desktop vous montre déjà.

## 2. Assistant IA

- Ne transmettez les exports et les prompts qu'à un **assistant IA autorisé par votre
  entreprise**, dans le cadre de son contrat (par exemple, un assistant d'entreprise dont les
  échanges ne servent pas à l'entraînement des modèles).
- **N'utilisez jamais un compte personnel** ou un service grand public non validé.
- Si le modèle est classé confidentiel ou sensible, vérifiez avant tout envoi que sa
  classification autorise l'usage de l'assistant.

## 3. Données personnelles (RGPD)

- APEX masque par défaut les adresses e-mail, les comptes des membres RLS et les
  identifiants de connexion (voir [SECURITE-ET-CONFIDENTIALITE.md](SECURITE-ET-CONFIDENTIALITE.md)).
- Le masquage repose sur des motifs et ne détecte pas tout : un nom de personne écrit dans une
  formule DAX ou un filtre reste visible. **Relisez les fichiers avant de les transmettre**
  et ne joignez que ceux que le prompt demande.
- Ne désactivez pas le masquage (option `-SansMasquage`) pour des fichiers destinés à un
  assistant IA.
- Supprimez les exports dont vous n'avez plus besoin : ils sont rangés dans
  `Documents\PowerBI_Metadata\`.

## 4. Résultats de l'IA

- Les réponses de l'assistant IA sont des **propositions**, pas des décisions. Vérifiez-les dans
  Power BI Desktop avant toute modification : suppression d'une colonne ou d'une mesure,
  changement de relation, de sécurité RLS ou de formule DAX.
- Conservez une copie de votre rapport avant d'appliquer des modifications importantes.

## 5. Absence de garantie

APEX est fourni **« en l'état »**, sans garantie d'aucune sorte, sous licence MIT (voir
[LICENSE](LICENSE)). Ses auteurs ne sauraient être tenus responsables d'un dommage lié à son
utilisation ou à celle des réponses d'un assistant IA. APEX est un outil indépendant : il n'est
ni édité, ni approuvé, ni soutenu par Microsoft ou par les éditeurs des composants tiers qu'il
intègre.

## 6. Signaler un problème

Un comportement inattendu, ou une donnée sensible non masquée ? Ouvrez un ticket sur le
dépôt GitHub d'APEX, **sans y joindre de fichier d'export ni de donnée de votre entreprise**.
