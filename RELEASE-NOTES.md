# ValaReborn 0.6.0

`ModelSnapshot.capture` enregistre le schéma déclaré par les modèles dans un
instantané texte à versionner. `valareborn makemigrations` compare l’instantané
de référence et le nouvel état pour proposer une migration Vala. Ces deux
étapes ne se connectent à aucune base.

La génération couvre uniquement l’ajout de colonnes entières nullables à
des tables existantes. Relisez la proposition, ajoutez-la à la suite de
l’historique sans modifier les migrations publiées, puis appliquez-la
explicitement avec `Database.migrate` sur SQLite ou PostgreSQL. Les lignes
existantes conservent leurs données et reçoivent `NULL` dans la nouvelle
colonne. Le [guide des données](https://github.com/guyyannvectol/valareborn/blob/v0.6.0/site/content/donnees.md#proposer-une-migration-à-partir-des-modèles)
décrit le parcours complet.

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
| `valareborn_0.6.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.6.0`, CLI `valareborn 0.6.0`) |
| `valareborn-0.6.0.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).

ValaReborn Pages reste en 0.1.8. Réutilisez le
[VSIX publié avec ValaReborn 0.2.0](https://github.com/guyyannvectol/valareborn/releases/download/v0.2.0/valareborn-pages-0.1.8.vsix)
pour VSCodium.
