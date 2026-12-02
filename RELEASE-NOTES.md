# ValaReborn 0.5.0

Sur SQLite et PostgreSQL, `Model.list_related` peut suivre plusieurs clés
étrangères. Une requête peut projeter le nom de l’organisation d’une tâche,
filtrer dessus et trier par ce même nom avec le chemin
`project_id.organization_id.name`.

Si une relation facultative manque à un niveau du chemin, la colonne projetée
vaut `NULL` et la tâche reste visible en l’absence de filtre qui l’écarte.
Le tri place les `NULL` en dernier et départage les égalités par identifiant de
la tâche décroissant pour la pagination. Le
[guide des données](https://valareborn.com/docs/donnees/#projeter-filtrer-et-trier-des-relations)
donne un exemple complet.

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
| `valareborn_0.5.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.5.0`, CLI `valareborn 0.5.0`) |
| `valareborn-0.5.0.tar.gz` | Compilation depuis les sources |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).

ValaReborn Pages reste en 0.1.8. Réutilisez le
[VSIX publié avec ValaReborn 0.2.0](https://github.com/guyyannvectol/valareborn/releases/download/v0.2.0/valareborn-pages-0.1.8.vsix)
pour VSCodium.
