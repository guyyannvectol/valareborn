## Prérequis

Les instructions partent d’une copie du dépôt ValaReborn sur Debian 13. Exécutez les commandes à sa racine, là où se trouve `meson.build`. Meson ≥ 1.2, GLib ≥ 2.70 et OpenSSL ≥ 3.0 sont nécessaires.

```sh
sudo apt update
sudo apt install build-essential valac meson ninja-build pkg-config clang lld wasi-libc \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev python3
```

La démonstration compile un module WebAssembly pendant le build. Sur une autre distribution, indiquez le sysroot de WASI avec `-Dwasi_sysroot=/chemin/vers/le/sysroot`. Meson cherche `wasm-ld` ou l’une des variantes versionnées de 17 à 19.

## Compiler, tester et lancer

```sh
meson setup build
meson compile -C build
meson test -C build --print-errorlogs
./build/valareborn-demo serve
```

Ouvrez [http://localhost:8080/mix/](http://localhost:8080/mix/). Arrêtez le serveur avec `Ctrl+C`. Par défaut, le serveur écoute sur l’interface locale et crée `valareborn.db` dans le répertoire courant pour l’administration.

Sur un répertoire Meson déjà configuré, relancez uniquement `meson compile -C build`. Pour changer le sysroot : `meson configure build -Dwasi_sysroot=/chemin/vers/le/sysroot`. Si le port est occupé, utilisez `PORT=9000 ./build/valareborn-demo serve`.

## Explorer la démonstration

| Chemin | Ce qu’il montre |
| --- | --- |
| `/` | Le compteur hérite du mode serveur interactif de l’application. |
| `/mix/` | Du SSR statique, du serveur interactif, du WebAssembly et Auto sous une racine statique. |
| `/listes/` | Trois montages d’une même liste, avec ajout de texte et suppression, en Serveur, WebAssembly et Auto. |
| `/auto/` | Le premier montage utilise typiquement le serveur. Revenez après le chargement du module pour essayer l’hôte navigateur. |
| `/sans-prerendu/` | La vue apparaît à l’ouverture du WebSocket de rendu. |
| `/a-propos/` | Une page SSR statique, exportable. |
| `/offline/` | Un compteur et deux listes indépendantes en WebAssembly, utilisables hors connexion. |
| `/admin/` | L’administration des tâches après [création du compte](/docs/administration/). |

Le point d’entrée de la démo est `examples/demo.vala`. La logique du compteur portable est dans `examples/counter_logic.vala`.
