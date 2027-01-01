## Choisir un environnement

Vous pouvez lire la documentation depuis n’importe quel navigateur moderne. Pour compiler le framework ou lancer un serveur, il faut un environnement disposant de Vala, d’un compilateur C et des bibliothèques de développement.

| Votre appareil | Parcours |
| --- | --- |
| Linux (PC ou ARM 64 bits) | [Installer les dépendances sur Linux](#linux). Debian 13 est la référence testée ; les commandes des autres distributions sont des points de départ. |
| Windows | [WSL 2](#windows-avec-wsl-2) pour les outils de développement, ou [un conteneur Linux](#essayer-dans-un-conteneur) pour la démo. Le build natif Windows n’est pas validé. |
| macOS (Apple Silicon ou Intel) | [Conteneur Linux](#essayer-dans-un-conteneur) pour la démo complète ; [Homebrew](#macos) pour essayer le serveur en natif. |
| Chromebook | [Environnement Linux de ChromeOS ou machine distante](#chromebook-tablette-et-mobile). |
| Android, iPhone, iPad ou poste sans droits d’installation | [Machine Linux distante et navigateur](#chromebook-tablette-et-mobile). Il n’y a pas d’installateur mobile du serveur. |

## Récupérer les sources

Pour les parcours avancés, téléchargez [l’archive source de ValaReborn 1.11.0](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn-1.11.0.tar.gz) et [sa somme SHA-256](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn-1.11.0.tar.gz.sha256), ou récupérez un checkout de [ValaReborn sur GitHub](https://github.com/guyyannvectol/valareborn). Placez-vous à la racine du dossier qui contient `meson.build` et `Dockerfile`. L’historique Git est nécessaire pour [valider une version complète](/docs/validation/).

Si vous mettez à niveau une démo existante, [sauvegardez sa base avant le premier démarrage](/docs/donnees/).

Trois éléments sont à distinguer :

- **Serveur et exporteur :** `valac`, un compilateur C, Meson ≥ 1.2, Ninja, `pkg-config`, GLib/GIO ≥ 2.70, libsoup 3, SQLite, libpq, libcrypto (OpenSSL ≥ 3) et JSON-GLib ≥ 1.8.
- **Démo avec WebAssembly :** ajoutez Clang, `wasm-ld` et une libc pour WASI Preview 1. Python 3 sert aux tests et au rechargement de développement.
- **Outils facultatifs :** l’[éditeur et le serveur de langage](/docs/editeurs/) aident à écrire du Vala. PostgreSQL et Redis ne sont pas nécessaires pour essayer la démo avec SQLite et les groupes WebSocket locaux.

## Linux

### Debian 13, Ubuntu 24.04 et distributions dérivées

Sur Debian 13, les paquets suivants correspondent à l’environnement de référence du projet. Sur Ubuntu 24.04, vérifiez également que les dépôts Ubuntu qui fournissent les outils sont activés (notamment Universe si `wasi-libc` est introuvable).

```sh
sudo apt update
sudo apt install git build-essential valac meson ninja-build pkg-config python3 \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev libjson-glib-dev
# Pour la démo WebAssembly :
sudo apt install clang lld wasi-libc
```

Si la version de Meson du système est trop ancienne (par exemple Debian 12), installez `pipx`, exécutez `pipx ensurepath`, puis rouvrez le terminal et utilisez `pipx install 'meson>=1.2'`. Vérifiez avec `meson --version` que le terminal voit cette version. Si les autres dépendances restent trop anciennes, le conteneur embarque l’outillage de référence.

### Fedora

```sh
sudo dnf install git gcc vala meson ninja-build pkgconf-pkg-config python3 \
  glib2-devel libsoup3-devel sqlite-devel libpq-devel openssl-devel json-glib-devel
```

### Arch Linux

```sh
sudo pacman -Syu --needed git base-devel vala meson ninja pkgconf python \
  glib2 libsoup3 sqlite postgresql-libs openssl json-glib
```

Sur Fedora, Arch et les autres distributions, commencez par le [parcours serveur](#compiler-le-serveur-seul). Pour la démo, vérifiez aussi le [sysroot WASI](#configurer-wasi) ou utilisez le conteneur. Les noms de paquets varient : cherchez les fichiers `.pc` indiqués dans [la liste de vérification](#verifier-les-outils).

## Windows avec WSL 2

Dans PowerShell, utilisez le [guide Microsoft pour installer WSL](https://learn.microsoft.com/windows/wsl/install). Par exemple, sur un PC compatible :

```powershell
wsl --list --online
wsl --install -d Ubuntu-24.04
wsl --list --verbose
```

Redémarrez si Windows le demande. Ouvrez la distribution Ubuntu et vérifiez qu’elle est en version WSL 2. **À partir de là, exécutez les commandes Linux dans le terminal Ubuntu**, avec le dépôt dans le `$HOME` Linux (par exemple `~/dev/valareborn`), plutôt que sous `/mnt/c`. Suivez [le parcours Ubuntu](#debian-13-ubuntu-24-04-et-distributions-derivees). Le navigateur Windows peut accéder au serveur via `http://localhost:8080` avec la redirection locale habituelle de WSL.

Pour éditer avec VS Code, utilisez [l’extension WSL et installez l’extension Vala dans la distribution](/docs/editeurs/#visual-studio-code-et-vscodium). Si WSL n’est pas disponible sur votre poste, utilisez un conteneur Linux, une VM ou une machine Linux distante.

## macOS

Pour la démo complète et le mode `dev`, utilisez de préférence [le conteneur](#essayer-dans-un-conteneur) ou une VM Linux. Le mode `dev` de la démo utilise notamment `/proc/self/exe`, spécifique à Linux. La compilation du serveur en natif avec [Homebrew](https://brew.sh/) est un parcours à vérifier sur votre machine, sans garantie de validation pour cette révision.

```sh
xcode-select --install
brew install git vala meson ninja pkgconf glib libsoup sqlite libpq openssl@3
export PKG_CONFIG_PATH="$(brew --prefix sqlite)/lib/pkgconfig:$(brew --prefix libpq)/lib/pkgconfig:$(brew --prefix openssl@3)/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
```

Exécutez `xcode-select --install` seulement si les outils en ligne de commande Xcode manquent, puis attendez la fin de l’installation. Utilisez un Homebrew de la même architecture que votre terminal et suivez [le parcours serveur](#compiler-le-serveur-seul).

## Chromebook, tablette et mobile

Sur un Chromebook compatible, activez [l’environnement de développement Linux](https://support.google.com/chromebook/answer/9145439), vérifiez sa version avec `cat /etc/os-release` et utilisez la section Linux. L’activation peut être bloquée par l’administrateur de l’appareil. Un serveur dans le conteneur Linux peut être accessible depuis Chrome via `localhost` ; si besoin, utilisez la redirection de ports de ChromeOS.

Depuis un mobile ou un poste verrouillé, connectez-vous par SSH à une machine Linux de développement ou utilisez un environnement de développement distant disposant d’un terminal et d’un port transférable. Compilez sur cette machine, en laissant le serveur lié à sa boucle locale. Par exemple, depuis un client SSH capable de transférer un port :

```sh
ssh -N -L 8080:127.0.0.1:8080 utilisateur@serveur-de-dev
```

Tant que cette connexion reste ouverte, le navigateur du client peut ouvrir `http://localhost:8080`. Si le client mobile ne gère pas les tunnels, utilisez la prévisualisation du service distant ou une URL de test privée en HTTPS. Lire la documentation sur un téléphone n’exige aucun de ces outils.

## Vérifier les outils

```sh
valac --version
meson --version
ninja --version
 pkg-config --modversion gio-2.0 libsoup-3.0 sqlite3 libpq libcrypto json-glib-1.0
```

Lancez ces commandes dans le même terminal qui exécutera Meson. Un paquet d’exécution peut être présent sans ses en-têtes ni son fichier `.pc`. Si un paquet est installé dans un préfixe non standard, ajoutez son dossier `lib/pkgconfig` à `PKG_CONFIG_PATH` avant `meson setup`.

## Compiler le serveur seul

Pour vérifier la chaîne de compilation native sans WebAssembly :

```sh
meson setup build-server --wrap-mode=nodownload -Ddemo=disabled -Dtests=disabled
meson compile -C build-server
```

Le résultat est une bibliothèque statique (`libvalareborn.a` sur les systèmes Unix). Pour obtenir une page SSR et un formulaire, lancez [une application avec les sources locales](#developper-avec-un-sous-projet).

## Construire le paquet Debian

Sur Debian 13 (`amd64` ou `arm64`), installez les [dépendances de compilation](#debian-13-ubuntu-24-04-et-distributions-derivees) du serveur. Depuis une révision qui contient le script d’empaquetage :

```sh
bash tools/package-deb.sh dist
```

Sur une machine à RAM limitée (par exemple un petit VPS ARM64), limitez le parallélisme Ninja :

```sh
VR_BUILD_JOBS=1 bash tools/package-deb.sh dist
```

Le script détecte automatiquement l’architecture (`amd64` ou `arm64`) et produit `dist/valareborn_<version>_<arch>.deb` avec sa somme SHA-256. Utilisez le `.deb` créé dans `dist/` pour suivre le [guide du premier projet](/docs/application/).

## Matériel modeste et compilation sobre

Pour développer confortablement sur une machine peu puissante (`x86_64` ou `ARM64`) :

- **SSR sans WebAssembly** : n’installez ni `clang`, ni `lld`, ni `wasi-libc` si vos pages restent en `Static` ou `InteractiveServer`.
- **SQLite par défaut** : aucun conteneur Docker, serveur PostgreSQL ou Redis n’est nécessaire pour démarrer et exécuter les tests applicatifs.
- **Compilation sobre** : évitez les builds LTO en développement et limitez le parallélisme Ninja avec `meson compile -C build -j 1` (ou `-j 2`).
- **Tests ciblés** : lancez uniquement le test concerné (`meson test -C build app --print-errorlogs`) plutôt que la suite complète après chaque modification.
- **Éditeur léger** : utilisez `editors/vim/` avec le LSP désactivé ou lancé à la demande (`:ValaRebornLspStart` / `:ValaRebornLspStop`).
- **Rechargement honnête** : modifier du CSS (mode `dev` de la démo) met à jour la feuille sans perdre l’état ; modifier une page `.vr` ou du code Vala recompile le binaire natif et redémarre le serveur (pas de remplacement à chaud du code natif).

## Installer depuis l’archive source

Pour installer la CLI et la bibliothèque dans un préfixe local, créez l’archive et sa somme depuis une révision qui contient `valareborn run`. Installez d’abord les dépendances serveur de votre système.

```sh
archive="valareborn-$(cat VERSION).tar.gz"
bash tools/package-release.sh dist
cd dist
sha256sum -c "$archive.sha256"
work=$(mktemp -d)
tar -xzf "$archive" -C "$work"
cd "$work"
VR_SOURCE="$PWD/${archive%.tar.gz}"
prefix="$PWD/prefix"
meson setup build-server "$VR_SOURCE" --wrap-mode=nodownload \
  --prefix "$prefix" --bindir bin --libdir lib -Ddemo=disabled -Dtests=disabled
meson compile -C build-server
meson install -C build-server
export PATH="$prefix/bin:$PATH"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
valareborn new mon-app
cd mon-app
valareborn run
```

## Développer avec un sous-projet

Pour modifier le framework en même temps que votre application, fournissez
un checkout local à Meson. Depuis la racine du framework :

```sh
VR_SOURCE="$PWD"
tools/valareborn new ../mon-app
cd ../mon-app
mkdir -p subprojects
ln -s "$VR_SOURCE" subprojects/valareborn
meson setup build --wrap-mode=nodownload
meson compile -C build
./build/vr-app
```

Le sous-projet local a priorité sur une bibliothèque installée. Les projets
existants qui utilisent `valareborn_dep` gardent les mêmes commandes, y
compris avec le tag public `v0.1.0-rc.1`. Pour partager un projet qui embarque
les sources, vous pouvez remplacer le lien symbolique par un sous-module Git
épinglé à un commit ; chaque collaborateur le récupère avec
`git submodule update --init`.

## Configurer WASI

Cette section est nécessaire uniquement pour compiler la démo et ses modules WebAssembly. Le build cherche `clang` et soit `wasm-ld`, soit l’une des variantes `wasm-ld-17` à `wasm-ld-19`. Il attend la libc WASI sous `lib/wasm32-wasi` dans le sysroot choisi. Pour la disposition Debian 13, `/usr` est déjà la valeur par défaut.

Sur une autre distribution, vérifiez la disposition des paquets installés ou téléchargez un [WASI SDK](https://github.com/WebAssembly/wasi-sdk/releases) pour votre système et votre architecture. Pour ce build, utilisez un SDK qui fournit encore le chemin `lib/wasm32-wasi` (les SDK récents ont supprimé cet alias ; utilisez par exemple la version 27.0 ou le conteneur de référence). Après extraction :

```sh
WASI_SDK="$HOME/opt/wasi-sdk"
# Ajustez ce chemin pour qu’il désigne le répertoire effectivement extrait.
test -f "$WASI_SDK/share/wasi-sysroot/lib/wasm32-wasi/libc.a"
export PATH="$WASI_SDK/bin:$PATH"
meson setup build --wrap-mode=nodownload -Ddemo=enabled -Dtests=enabled \
  -Dwasi_sysroot="$WASI_SDK/share/wasi-sysroot"
```

Si `build/` était déjà configuré, ajoutez `--reconfigure` à la commande. Le compilateur C natif et Clang pour WebAssembly ont des rôles distincts. Si votre SDK redirige `cc` vers un compilateur WASI, définissez `CC=/usr/bin/cc` (ou le chemin de votre compilateur hôte) lors de la première configuration.

## Compiler et lancer la démo

```sh
# Sur Debian 13 avec le sysroot fourni par les paquets :
meson setup build --wrap-mode=nodownload -Ddemo=enabled -Dtests=enabled
# Sautez la ligne précédente si vous avez déjà configuré ce build avec un SDK.
 meson compile -C build
meson test -C build --print-errorlogs
./build/valareborn-demo serve
```

Ouvrez [http://localhost:8080/mix/](http://localhost:8080/mix/). Arrêtez le serveur avec `Ctrl+C`. Par défaut, le serveur écoute sur l’interface locale et crée `valareborn.db` dans le répertoire courant pour l’administration.

Sur un répertoire Meson déjà configuré, relancez uniquement `meson compile -C build`. Pour changer le sysroot : `meson configure build -Dwasi_sysroot=/chemin/vers/le/sysroot`. Si le port est occupé, utilisez `PORT=9000 ./build/valareborn-demo serve`.

## Essayer dans un conteneur

Installez [Docker Desktop](https://docs.docker.com/desktop/) sur Windows ou macOS, ou [Docker Engine](https://docs.docker.com/engine/install/) sur Linux. Démarrez le moteur et vérifiez `docker version`. Sous Windows, configurez Docker pour les **conteneurs Linux**. Ces commandes utilisent le `Dockerfile` livré dans le dépôt ; elles n’exigent pas d’installer Vala sur l’hôte.

```sh
docker build -t valareborn-demo:local .
docker run --rm -p 127.0.0.1:8080:8080 valareborn-demo:local
```

Ouvrez [http://localhost:8080/mix/](http://localhost:8080/mix/). `Ctrl+C` arrête le serveur et `--rm` supprime le conteneur : les données créées dans cette session ne sont pas conservées. Pour une base persistante avec PostgreSQL et Redis, suivez [le guide Compose](/docs/deploiement/). Sous Linux, Podman peut également construire et exécuter ce `Dockerfile` avec `podman build` et `podman run`.

## Explorer la démonstration

| Chemin | Ce qu’il montre |
| --- | --- |
| `/` | Le compteur hérite du mode serveur interactif de l’application. |
| `/mix/` | Du SSR statique, du serveur interactif, du WebAssembly et Auto sous une racine statique. |
| `/listes/` | Trois montages d’une même liste, avec ajout de texte et suppression, en Serveur, WebAssembly et Auto. |
| `/lignes/` | Lignes serveur dynamiques réconciliées par clés stables (`Mount.keyed`, `get_children()`, `on_mount()` / `on_unmount()`). |
| `/formulaire-interactif/` | Initialisation asynchrone (`on_mount_async`), liaison `@bind` / `@bind:input` validée par `FormSchema` et blocs `@if` / `@foreach`. |
| `/preparation-parite/` | Même page `.vr` montée en Serveur, WebAssembly et Auto avec parité HTML vérifiée. |
| `/i18n/` | Page `.vr` localisée avec négociation `Accept-Language`, `?lang=`, pluriels FR/EN et formatage. |
| `/auto/` | Le premier montage utilise typiquement le serveur. Revenez après le chargement du module pour essayer l’hôte navigateur. |
| `/sans-prerendu/` | La vue apparaît à l’ouverture du WebSocket de rendu. |
| `/a-propos/` | Une page SSR statique, exportable. |
| `/offline/` | Un compteur et deux listes indépendantes en WebAssembly, utilisables hors connexion. |
| `/admin/` | L’administration des tâches après [création du compte](/docs/administration/). |

Le point d’entrée de la démo est `examples/demo.vala`. La logique du compteur portable est dans `examples/counter_logic.vala`.
