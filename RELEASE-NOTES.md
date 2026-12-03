# ValaReborn 0.7.0

`valareborn makemigrations` propose désormais l’ajout de champs texte
nullables à des tables existantes, en plus des champs entiers nullables.
La CLI compare deux instantanés produits par `ModelSnapshot.capture` sans se
connecter à une base ; les instantanés de ValaReborn 0.6.0 restent lisibles.
La proposition conserve la longueur maximale déclarée sur le nouveau champ
texte. Modifier la longueur d’un champ existant nécessite une migration écrite
à la main.

Relisez la proposition, ajoutez-la à la suite de l’historique sans modifier les
migrations publiées, puis appliquez-la avec `Database.migrate`. Sur SQLite et
PostgreSQL, les lignes existantes conservent leurs données et reçoivent `NULL`
dans la nouvelle colonne. Le [guide des données](https://github.com/guyyannvectol/valareborn/blob/v0.7.0/site/content/donnees.md#proposer-une-migration-à-partir-des-modèles)
illustre ce parcours avec un champ « Notes » sur une table de tâches peuplée.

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
| `valareborn_0.7.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.7.0`, CLI `valareborn 0.7.0`) |
| `valareborn-0.7.0.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).

ValaReborn Pages reste en 0.1.8. Réutilisez le
[VSIX publié avec ValaReborn 0.2.0](https://github.com/guyyannvectol/valareborn/releases/download/v0.2.0/valareborn-pages-0.1.8.vsix)
pour VSCodium.
