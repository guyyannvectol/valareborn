# ValaReborn 0.1.0

Première version stable de ValaReborn. Elle reprend la rc.9 avec un numéro
stable, sans changement du framework depuis cette candidate.

- Le paquet Debian permet de créer et compiler une application avec
  `valareborn new` et `valareborn run`, sans clone du framework.
- Les pages déclaratives `.vr` prennent en charge les composants, les
  fabriques `@factory` et les modes de rendu statique et interactifs.
- L’administration des modèles SQL prend en charge les sessions, les
  permissions et la protection CSRF. Lorsque le pool SQL refuse un formulaire
  faute de place, la réponse `503` conserve ses champs et ses relations ;
  **Réessayer** soumet le formulaire manuellement après `Retry-After`.

Le pilote indépendant a validé la mise à niveau de la rc.6 vers la rc.9
avec conservation des données et permissions, le déploiement
PostgreSQL/Nginx, le parcours SQLite et la relance manuelle sous charge.

Fichiers de la version GitHub :

| Fichier | Usage |
| --- | --- |
| `valareborn_0.1.0_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.1.0`) |
| `valareborn-0.1.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.7.vsix` | Extension ValaReborn Pages pour VSCodium, même version que dans la rc.9 |

Chaque fichier est accompagné de sa somme SHA-256 (`.sha256`).
