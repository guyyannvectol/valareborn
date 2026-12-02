# ValaReborn 0.4.0

`Migration.schema` permet de déclarer en Vala trois changements de schéma
communs à SQLite et PostgreSQL : ajouter une colonne nullable, renommer une
colonne et créer un index. Les migrations SQL restent utilisables dans le même
historique.

La migration 7 de la démo ajoute `tasks.notes` (initialement `NULL`), renomme
`projects.name` en `projects.title` et crée l’index `projects_title_idx`.
Les identifiants, les données existantes et les liens entre tâches et projets
sont conservés.

Avant le premier démarrage de la démo 0.4.0 ou la commande `migrate`,
[sauvegardez la base SQLite ou PostgreSQL](https://valareborn.com/docs/donnees/#mettre-a-niveau-la-demo-vers-0-4-0).
Après application de la migration 7, réinstaller 0.3.0 ne restaure pas l’ancien
schéma : le retour à 0.3.0 nécessite de restaurer la sauvegarde d’avant migration.

Le paquet Debian permet toujours de lancer un projet SSR avec
`valareborn new` et `valareborn run`, sans clone du framework ni chaîne
WebAssembly.

Fichiers préparés pour cette version :

| Fichier | Usage |
| --- | --- |
| `valareborn_0.4.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.4.0`) |
| `valareborn-0.4.0.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).

ValaReborn Pages reste en 0.1.8. Réutilisez le
[VSIX publié avec ValaReborn 0.2.0](https://github.com/guyyannvectol/valareborn/releases/download/v0.2.0/valareborn-pages-0.1.8.vsix)
pour VSCodium.
