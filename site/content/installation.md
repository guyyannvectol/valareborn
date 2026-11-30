## Prérequis

Debian 13 est l’environnement de référence. Meson ≥ 1.2, GLib ≥ 2.70 et OpenSSL ≥ 3.0 sont nécessaires.

- **Archive source** : installez la CLI et générez une application SSR sans Git ni WebAssembly.
- **Checkout de développement** : utilisez Git pour contribuer, lancer la démo ou valider les migrations à partir de l’historique.
- **[Compose](/docs/deploiement/)** : construisez et déployez la démo avec Nginx, PostgreSQL et Redis à partir des sources.

## Installer depuis l’archive source

```sh
sudo apt update
sudo apt install build-essential valac meson ninja-build pkg-config python3 curl \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev
```

Placez l’archive candidate et son fichier `.sha256` dans le même dossier.
Vérifiez la somme, extrayez les sources et installez la CLI dans un préfixe isolé :

```sh
archive=valareborn-0.1.0-rc.1.tar.gz
sha256sum -c "$archive.sha256"
work=$(mktemp -d)
tar -xzf "$archive" -C "$work"
cd "$work"
VR_SOURCE="$PWD/${archive%.tar.gz}"
prefix="$PWD/prefix"
meson setup build-server "$VR_SOURCE" --wrap-mode=nodownload \
  --prefix "$prefix" --bindir bin -Ddemo=disabled -Dtests=disabled
meson compile -C build-server
meson install -C build-server
"$prefix/bin/valareborn" --version  # valareborn 0.1.0-rc.1
```

Le préfixe contient la CLI. [Générez et lancez l’application](/docs/application/)
avec cette CLI et le dossier extrait indiqué par `VR_SOURCE`.
Si les bibliothèques de développement sont dans un préfixe non standard, ajoutez
leur dossier `pkgconfig` à `PKG_CONFIG_PATH` avant `meson setup`.

## Développer depuis un checkout

Depuis la racine du dépôt, là où se trouve `meson.build`, ajoutez l’outillage
Git et WebAssembly pour la démo :

```sh
sudo apt install git clang lld wasi-libc
meson setup build --wrap-mode=nodownload -Ddemo=enabled -Dtests=enabled
meson compile -C build
meson test -C build --print-errorlogs
./build/valareborn-demo serve
```

Ouvrez [http://localhost:8080/mix/](http://localhost:8080/mix/). Arrêtez le serveur avec `Ctrl+C`. Par défaut, le serveur écoute sur l’interface locale et crée `valareborn.db` dans le répertoire courant pour l’administration.

Sur un répertoire Meson déjà configuré, relancez uniquement `meson compile -C build`. Pour changer le sysroot : `meson configure build -Dwasi_sysroot=/chemin/vers/le/sysroot`. Si le port est occupé, utilisez `PORT=9000 ./build/valareborn-demo serve`.

La démo cherche `wasm-ld` ou l’une des variantes versionnées de 17 à 19.
Pour préparer la distribution, le README décrit `tools/package-release.sh`
et `tools/validate-release.py --archive`. La suite sans `--archive` part des
fichiers suivis du checkout et compile aussi la référence historique `67852a1`
pour les tests de migration SQLite et PostgreSQL.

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
