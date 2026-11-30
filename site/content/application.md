## Générer un projet

Depuis le dépôt du framework, exécutez le générateur. La commande `valareborn new` est également disponible si vous avez installé les outils du dépôt avec Meson.

```sh
VR_SOURCE="$PWD"
python3 "$VR_SOURCE/tools/valareborn" new /chemin/vers/mon-app
cd /chemin/vers/mon-app
mkdir subprojects
ln -s "$VR_SOURCE" subprojects/valareborn
meson setup build --wrap-mode=nodownload
meson compile -C build
./build/vr-app
```

Ouvrez [http://127.0.0.1:8080/](http://127.0.0.1:8080/) et testez le formulaire fourni. `PORT=9000 ./build/vr-app` change le port.

## Gérer la dépendance

Le générateur crée `main.vala`, `meson.build`, un README et un `.gitignore`. Il ne récupère pas le framework : le projet attend sa source dans `subprojects/valareborn`. Le lien symbolique ci-dessus est pratique sur un poste ; pour une équipe, épinglez une révision de ValaReborn avec un sous-module sur un dépôt auquel les collaborateurs ont accès.

Meson réutilise `valareborn_dep`. La démo et les tests propres au framework sont désactivés dans ce sous-projet ; l’application serveur ne requiert pas Clang ni le sysroot WASI. Les bibliothèques natives GLib, libsoup, SQLite, libpq et OpenSSL restent nécessaires.
