## Choisir un éditeur

Le compilateur et les tests s’exécutent dans le terminal : aucun IDE n’est imposé. Un éditeur avec le **Vala Language Server** (VLS) ajoute la navigation vers les définitions, l’autocomplétion et les diagnostics. La coloration seule ne nécessite pas le serveur de langage.

| Éditeur | Pour quel usage |
| --- | --- |
| [Visual Studio Code ou VSCodium](#visual-studio-code-et-vscodium) | Extensions pour les pages `.vr` et les fichiers Vala ; VS Code propose aussi WSL ou Remote SSH. |
| [GNOME Builder](#gnome-builder) | IDE Linux orienté GNOME qui détecte les projets Meson. |
| [Kate](#kate) | Éditeur graphique avec client LSP ; utile notamment sur KDE. |
| [Vim et Neovim](#vim-et-neovim) | Interface terminal légère (avec ou sans LSP), y compris à travers SSH. |
| [Autres éditeurs](#autres-editeurs) | Vim, Emacs, Sublime Text ou simple éditeur de texte. |

## Installer le serveur de langage

Installez d’abord [le compilateur et Meson](/docs/installation/). VLS doit tourner **dans le même environnement** que les outils de compilation : dans Linux pour WSL ou SSH, et dans le conteneur si l’éditeur exécute ses extensions dans le conteneur.

- **Fedora** : `sudo dnf install vala-language-server`.
- **Alpine** : `sudo apk add vala-language-server` si le paquet est disponible pour votre branche et architecture.
- **Arch** : le paquet `vala-language-server` est disponible dans l’AUR. Vérifiez son script de construction ou suivez les instructions de compilation amont.
- **Debian, Ubuntu, macOS et autres systèmes** : vérifiez si votre gestionnaire fournit le paquet. À défaut, suivez les [dépendances et instructions de compilation amont](https://github.com/vala-lang/vala-language-server#building-from-source), ou exécutez le serveur sur l’environnement Linux distant. Ne supposez pas que le paquet `valac` installe VLS.

Vérifiez que `command -v vala-language-server`, `valac --version` et `meson --version` aboutissent dans l’environnement de l’éditeur. Ouvrez le **dossier qui contient le `meson.build` principal**, plutôt qu’un `.vala` seul ou le sous-dossier `src/`. Configurez et compilez le projet une première fois : cela crée les fichiers d’introspection Meson et les `.vapi` générés.

## Visual Studio Code et VSCodium

### Pages ValaReborn (`.vr`)

Avec ValaReborn 1.11.0, téléchargez
[ValaReborn Pages 1.5.0 (`.vsix`)](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn-pages-1.5.0.vsix)
([SHA-256](https://github.com/guyyannvectol/valareborn/releases/download/v1.11.0/valareborn-pages-1.5.0.vsix.sha256)).
Pour une ancienne version, utilisez le VSIX fourni dans ses
[fichiers de publication](https://github.com/guyyannvectol/valareborn/releases).
Dans VSCodium, ouvrez la vue **Extensions** → **…** → **Installer à partir
de VSIX…**, puis sélectionnez le fichier téléchargé. Vous pouvez aussi
l’installer depuis un terminal :

```sh
codium --install-extension /chemin/vers/valareborn-pages-1.5.0.vsix
valareborn new mon-app
codium mon-app
```

Ouvrez `pages/counter.vr`. L’extension **ValaReborn Pages** colore les
directives, les blocs (`@if`, `@else`, `@endif`, `@foreach`, `@endforeach`),
le HTML et le Vala. Elle propose les directives dans l’en-tête (`@component`,
`@page`, `@title`, `@rendermode`, `@prerender`, `@factory`, `@state`), les
blocs et attributs déclaratifs (`@onclick`, `@onsubmit`, `@bind`, `@bind:input`,
`@bind:after`) et le HTML dans le balisage. Par exemple, utilisez
`Ctrl+Espace` après `@fa` pour `@factory`, après `@rendermode `,
après `<sec` ou après `<button @on`. Dans le HTML,
tapez `div` et choisissez la suggestion Emmet pour insérer `<div></div>`.
Les diagnostics du
compilateur de pages apparaissent dans le fichier et dans **Problèmes** au fil
de la saisie. Le `.vsix` embarque ce compilateur et requiert Python 3 ; ni le
Marketplace Microsoft, ni un clone du framework, ni `valareborn run` ne
sont nécessaires.

Avec le `.deb` ValaReborn installé, `valac` vérifie également `@code` et les
expressions `{{ … }}`. Pour y activer la complétion, installez aussi
`vala-language-server` (voir ci-dessus). L’extension le cherche dans le `PATH`
ou utilise le chemin défini par le réglage utilisateur
`valaReborn.valaLanguageServerPath`. Aucun build Meson préalable n’est requis :
le serveur travaille sur le Vala généré pour la page et utilise les bindings
ValaReborn du paquet installé. Les suggestions restent disponibles pendant
la saisie d’une interpolation ou d’un bloc `@code` incomplet.
Les diagnostics Vala proviennent directement de `valac`, sur l’instantané
du tampon en cours d’édition, même en l’absence du serveur de langage.
Depuis la version 0.1.9, vous pouvez ajouter dans `.vscode/settings.json`
les paquets Vala et les sources du projet à inclure dans l’analyse, par
exemple :

```json
{
  "valaReborn.valaPackages": ["json-glib-1.0"],
  "valaReborn.diagnosticSources": ["main.vala", "pages/home.vr", "pages/counter.vr"]
}
```

Les paquets servent aux diagnostics et à la complétion. Les chemins `.vala`
et `.vr`, relatifs au dossier de travail ouvert, ajoutent leurs symboles
aux diagnostics **et** à la complétion Vala (`vala-language-server`) ;
l’extension lit leurs versions enregistrées et définit `VR_TEST_BUILD` pour
ignorer `main ()` dans `main.vala`. La page active est analysée avec son
tampon, même si elle figure dans cette liste. Les messages portant uniquement
sur le code généré ne figurent pas dans **Problèmes**.

Pour fabriquer le `.vsix` depuis les sources, avec Node.js 22+ et Python 3 :

```sh
cd editors/vscodium
npm ci
mkdir -p ../../dist
npm run package -- --out ../../dist/valareborn-pages-1.5.0.vsix
```

### Fichiers Vala (`.vala`)

1. Installez [VS Code](https://code.visualstudio.com/download) ou [VSCodium](https://vscodium.com/#install).
2. Dans les extensions, recherchez **Vala** (`prince781.vala`). L’extension est publiée sur le [Marketplace de VS Code](https://marketplace.visualstudio.com/items?itemName=prince781.vala) et sur [Open VSX](https://open-vsx.org/extension/prince781/vala) pour VSCodium.
3. Ouvrez le dossier du projet dans l’environnement où tourne Meson. Avec **VS Code sur Windows**, installez l’[extension WSL](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-wsl), puis lancez `code .` depuis le terminal Ubuntu, à la racine du projet. Installez l’extension Vala **dans WSL** lorsque l’interface le propose. Avec [Remote SSH](https://code.visualstudio.com/docs/remote/ssh), installez Vala et l’extension du côté distant. Ces instructions WSL et Remote SSH concernent VS Code ; vous pouvez utiliser un éditeur installé directement dans l’environnement Linux avec VSCodium.
4. Si l’autodétection de VLS échoue, configurez `.vscode/settings.json` avec le chemin retourné par `command -v vala-language-server`. Le chemin est celui de l’environnement qui exécute l’extension :

```json
{
  "vala.languageServerPath": "/usr/bin/vala-language-server"
}
```

5. Ouvrez `examples/demo.vala` ou le `main.vala` d’une application autonome. Sur `Component`, essayez **Aller à la définition** (`F12` par défaut). Pour compiler et tester, utilisez le terminal intégré avec `meson compile -C build` et `meson test -C build --print-errorlogs`.

## GNOME Builder

Installez [GNOME Builder](https://apps.gnome.org/Builder/) depuis les paquets de votre distribution ou Flathub. Ouvrez le dossier racine comme projet Meson, choisissez un environnement de compilation qui contient `valac`, les bibliothèques de développement et `meson`, puis lancez une compilation depuis l’IDE.

Pour utiliser VLS, suivez [la configuration décrite par le projet VLS](https://github.com/vala-lang/vala-language-server#gnome-builder) pour votre version de Builder. Si vous installez le module VLS en complément d’un module d’assistance Vala déjà actif, n’en activez qu’un. Dans l’édition Flatpak, les outils visibles dans le bac à sable et dans l’environnement de build peuvent différer de ceux de l’hôte ; en cas d’impasse, commencez par configurer et compiler dans un terminal Linux externe.

## Kate

Installez [Kate](https://kate-editor.org/get-it/) et VLS dans le même environnement. Dans **Configuration → Configurer Kate → Modules externes**, activez **Client LSP**. Ouvrez le dossier du projet puis un fichier `.vala`. Si votre version ne reconnaît pas Vala automatiquement, ajoutez cette entrée à la configuration utilisateur du client LSP :

```json
{
  "servers": {
    "vala": {
      "command": ["vala-language-server"],
      "highlightingModeRegex": "^Vala$"
    }
  }
}
```

Redémarrez le serveur de langage depuis le menu LSP, puis testez « Aller à la définition ». Vérifiez que le processus Kate voit aussi `meson` dans son `PATH`.

## Vim et Neovim

Le paquet Debian (`/usr/share/valareborn/vim`) et le dépôt (`editors/vim/`)
fournissent une intégration légère et autonome (sans Node.js ni CoC),
utilisable en local comme en SSH sur `x86_64` et `ARM64` :

- détection automatique de type et coloration syntaxique pour `.vala`, `.vapi`
  et `.vr` (directives `@component`/`@page`/`@rendermode`, blocs `@if`/`@foreach`,
  attributs `@onclick`/`@bind*`, `{{ … }}` et `@code { … }`) ;
- indentation de base (4 espaces) pour `.vala` et `.vr` ;
- serveur LSP léger partagé pour les pages `.vr` (`/usr/share/valareborn/vr-lsp.py`,
  réutilisant `pages.py`, `valac` et `vala-language-server`) : complétion des
  directives, du HTML, des attributs déclaratifs, de `@code { … }` et de
  `{{ … }}` (même pendant la saisie incomplète), aller à la définition et
  diagnostics stricts ;
- diagnostics `quickfix` (`pages.py --check`, `meson compile`, `meson test`) et
  raccourcis `<localleader>c`, `t`, `r`, `d`, `ls`, `lx` ;
- client LSP natif sur **Neovim** (`vim.lsp.start`, racine `meson.build`) et
  support **Vim classique** via [`vim-lsp`](https://github.com/prabirshrestha/vim-lsp),
  avec mode léger sans LSP (`lsp = false` ou `g:valareborn_lsp_enabled = 0`,
  `ninja_jobs = 1`).

### Installer le plugin Vim / Neovim

Sur **Debian 13** avec le paquet `.deb` installé, le plugin est directement
fourni dans `/usr/share/valareborn/vim` (aucun clone Git requis) :

```sh
# Vim classique (activation en une commande)
mkdir -p ~/.vim/pack/valareborn/start && ln -sfn "$(valareborn vim-path)" ~/.vim/pack/valareborn/start/valareborn

# Neovim (activation en une commande)
mkdir -p ~/.local/share/nvim/site/pack/valareborn/start && ln -sfn "$(valareborn vim-path)" ~/.local/share/nvim/site/pack/valareborn/start/valareborn
```

Depuis un checkout source, remplacez `"$(valareborn vim-path)"` par `/chemin/vers/valareborn/editors/vim`.

Pour le guide complet (ressources francophones pour apprendre Vim dont `vimtutor fr`,
configuration Neovim/`vim-lsp`, tous les raccourcis, workflow sur matériel
modeste et scénarios de tutoriels prêts à tourner), consultez le chapitre dédié
**[Vim et Neovim](/docs/vim-neovim/)** ainsi que `editors/vim/README.md`.

### Installer `vala-language-server` sur Debian 13 (`x86_64` et `ARM64`)

Si `vala-language-server` n’est pas empaqueté dans votre dépôt APT, il se
compile nativement sur `amd64` comme sur `arm64` :

```sh
sudo apt update
sudo apt install -y --no-install-recommends \
  git build-essential valac meson ninja-build pkg-config \
  libglib2.0-dev libgee-0.8-dev libjsonrpc-glib-1.0-dev libvala-0.56-dev scdoc

git clone https://github.com/vala-lang/vala-language-server.git
cd vala-language-server
meson setup build --prefix="$HOME/.local" --buildtype=release
meson compile -C build -j 2
meson install -C build
```

## Autres éditeurs

[VLS documente aussi Emacs et Sublime Text](https://github.com/vala-lang/vala-language-server#editors), ainsi que les clients compatibles LSP. Sur une machine distante, un terminal SSH avec Vim, Nano ou Neovim suffit. Pour un éditeur Web sans exécution distante, éditez le code puis compilez-le ailleurs : la coloration dans le navigateur ne remplace pas la chaîne Vala.

## Compiler et déboguer depuis le terminal

Pour déboguer le code serveur, configurez un build Meson avec les symboles et passez le binaire natif à GDB ou LLDB. Exemple sous Linux avec GDB, sur un build de démonstration :

```sh
meson configure build -Dbuildtype=debug
meson compile -C build
gdb --args ./build/valareborn-demo serve
```

Dans GDB, utilisez `run` pour démarrer le serveur et `bt` après un arrêt pour afficher la pile. Pour le navigateur, ouvrez les outils de développement : **Réseau → WS** pour le rendu serveur et **Application → Service Workers** pour le mode hors connexion. Les erreurs Meson et `valac` dans le terminal restent la référence si les diagnostics de l’éditeur divergent.
