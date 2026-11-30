## Créer mon premier projet

Ce parcours utilise la [candidate `v0.1.0-rc.1` sur GitHub](https://github.com/guyyannvectol/valareborn/tree/v0.1.0-rc.1). Le tag fixe la version du générateur et celle du framework. Pour suivre son évolution, consultez la [branche candidate](https://github.com/guyyannvectol/valareborn/tree/feat/release-candidate).

### Installer les outils

Sur Debian 13, installez les paquets suivants. Pour un autre système, consultez le [guide d’installation](/docs/installation/).

```sh
sudo apt update
sudo apt install git ca-certificates build-essential valac meson ninja-build pkg-config python3 \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev
```

### Cloner, générer et compiler

Dans un dossier de travail où `valareborn` et `mon-app` n’existent pas encore :

```sh
git clone --branch v0.1.0-rc.1 --single-branch https://github.com/guyyannvectol/valareborn.git
git -C valareborn rev-parse HEAD
./valareborn/tools/valareborn --version
./valareborn/tools/valareborn new mon-app
mkdir -p mon-app/subprojects/valareborn
git -C valareborn archive HEAD | tar -x -C mon-app/subprojects/valareborn
cd mon-app
meson setup build --wrap-mode=nodownload
meson compile -C build
./build/vr-app
```

Ouvrez [http://127.0.0.1:8080/](http://127.0.0.1:8080/) dans votre navigateur. Vous devez voir **Bienvenue dans ValaReborn**. Cliquez sur **Ouvrir le formulaire**, saisissez `Camille`, puis cliquez sur **Envoyer** : la page affiche **Bonjour, Camille !**.

Le serveur écoute sur la boucle locale. Si le port est occupé, lancez `PORT=9000 ./build/vr-app` et ouvrez [http://127.0.0.1:9000/](http://127.0.0.1:9000/). Arrêtez le serveur avec `Ctrl+C`.

### Où est le code ?

- **Le [framework](https://github.com/guyyannvectol/valareborn/tree/v0.1.0-rc.1)** fournit la bibliothèque, le runtime navigateur et le générateur. `git archive` copie les fichiers suivis de cette version dans `mon-app/subprojects/valareborn`, sans les métadonnées Git.
- **Votre projet `mon-app/`** contient son propre `main.vala`, son `meson.build` et son README. Modifiez `main.vala` pour changer la page d’accueil, puis recompilez et relancez le serveur.
- **Le [code de valareborn.com](https://github.com/guyyannvectol/valareborn/tree/feat/release-candidate/site)** se trouve dans `site/` du dépôt du framework. `site.vala` rend les pages, `content/` contient les guides et `deploy/` les scripts de publication. Le pied de page du site renvoie au commit qui a servi à la publication.

## Utiliser la CLI installée

Si vous avez suivi l’[installation depuis l’archive source](/docs/installation/#installer-depuis-l-archive-source), utilisez le même terminal pour retrouver `prefix` et `VR_SOURCE`. Depuis le dossier de travail temporaire :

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
