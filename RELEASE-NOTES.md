# ValaReborn 0.1.0-rc.8

Les pages déclaratives `.vr` acceptent `@factory` avec `@page`. Le chemin,
le titre, le mode de rendu et le prérendu restent dans le fichier `.vr` ;
`NomDePage.register (app, factory)` reçoit une fabrique typée qui peut lire
le `HttpRequest`, transmettre des dépendances au constructeur et retourner
`null` pour répondre `404`. `NomDePage.register (app)` reste utilisable
pour les pages sans `@factory` qui ont un constructeur sans argument.

Avec la génération WebAssembly automatique, le constructeur s’exécute
côté serveur et peut initialiser l’état entier repris par le navigateur.
Les services injectés restent sur le serveur.

Le guide de routage montre comment lire un paramètre de chemin et fournir
un service à un composant `InteractiveServer`.

ValaReborn Pages 0.1.7 reconnaît `@factory` pour la coloration, la
complétion et les diagnostics.

Fichiers prévus pour la préversion GitHub :

| Fichier | Usage |
| --- | --- |
| `valareborn_0.1.0-rc.8_amd64.deb` | Installation sur Debian 13 amd64 (version APT `0.1.0~rc.8`) |
| `valareborn-0.1.0-rc.8.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.7.vsix` | Extension ValaReborn Pages pour VSCodium |

Chaque fichier sera accompagné de sa somme SHA-256 (`.sha256`).
