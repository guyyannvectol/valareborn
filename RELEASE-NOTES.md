# ValaReborn 0.8.0

`valareborn makemigrations` étend les propositions de migration sur SQLite
et PostgreSQL :

- création des tables des nouveaux modèles, dans l’ordre des clés étrangères ;
- ajout d’une clé étrangère nullable à une table existante ;
- création des tables de liaison des nouvelles relations `ManyToMany` ;
- création d’index ordinaires, sur les tables existantes et nouvelles ;
- renommage de colonnes explicitement déclaré avec `--rename-column`, avec
  conservation des données et des index existants.

La CLI compare deux instantanés sans se connecter à une base. Les instantanés
des versions 0.6.0 et 0.7.0 restent lisibles. Le nouveau mode `--check` signale
en CI un écart avec l’instantané versionné sans écrire de fichier. La commande
refuse les suppressions de colonnes ou de tables, ainsi que les changements
de définition non pris en charge.

Relisez la proposition, ajoutez-la à la suite de l’historique, puis appliquez-la
explicitement avec `Database.migrate`. Le [guide des données](https://github.com/guyyannvectol/valareborn/blob/main/site/content/donnees.md#proposer-une-migration-à-partir-des-modèles)
décrit ce parcours sur une base peuplée. Installer le nouveau paquet ne déclenche
aucune migration d’une application.

Aucune migration n’est ajoutée à la démo depuis 0.4.0. Si votre base n’a pas
encore reçu la migration 7, suivez les
[instructions de sauvegarde et de mise à niveau de la démo](https://valareborn.com/docs/donnees/#mettre-a-niveau-la-demo-vers-0-4-0)
avant le premier démarrage ou la commande `migrate`.

Le paquet Debian permet toujours de lancer un projet SSR avec
`valareborn new` et `valareborn run`, sans clone du framework ni chaîne
WebAssembly.

Fichiers préparés pour cette version :

| Fichier | Usage |
| --- | --- |
| `valareborn_0.8.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.8.0`, CLI `valareborn 0.8.0`) |
| `valareborn-0.8.0.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).

ValaReborn Pages reste en 0.1.8. Réutilisez le
[VSIX publié avec ValaReborn 0.2.0](https://github.com/guyyannvectol/valareborn/releases/download/v0.2.0/valareborn-pages-0.1.8.vsix)
pour VSCodium.
