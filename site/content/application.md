## Générer un projet

Après l’[installation depuis l’archive source](/docs/installation/#installer-depuis-l-archive-source),
gardez le même terminal : `prefix` désigne le préfixe installé et `VR_SOURCE`
le dossier de l’archive extraite. Depuis le dossier de travail temporaire :

```sh
"$prefix/bin/valareborn" new mon-app
cd mon-app
mkdir subprojects
cp -R "$VR_SOURCE" subprojects/valareborn
meson setup build --wrap-mode=nodownload
meson compile -C build
./build/vr-app
```

Ouvrez [http://127.0.0.1:8080/](http://127.0.0.1:8080/) et testez le formulaire fourni. `PORT=9000 ./build/vr-app` change le port.

Dans un second terminal :

```sh
curl -fsS http://127.0.0.1:8080/
curl -fsS http://127.0.0.1:8080/formulaire/
curl -fsS --data-urlencode 'nom=Camille' http://127.0.0.1:8080/formulaire/
```

## Gérer la dépendance

Le générateur crée `main.vala`, `meson.build`, un README et un `.gitignore`. Il ne récupère pas le framework : le projet attend sa source dans `subprojects/valareborn`.
Depuis un checkout de développement, vous pouvez exécuter `tools/valareborn new`
directement et utiliser un lien symbolique vers le checkout à la place de la
copie. Le README généré décrit aussi l’option du sous-module Git épinglé à un commit.

Meson réutilise `valareborn_dep`. La démo et les tests propres au framework sont désactivés dans ce sous-projet ; l’application serveur ne requiert pas Clang ni le sysroot WASI. Les bibliothèques natives GLib, libsoup, SQLite, libpq et OpenSSL restent nécessaires.
