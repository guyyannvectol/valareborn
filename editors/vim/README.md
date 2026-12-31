# Intégration Vim et Neovim pour ValaReborn

Intégration légère, sans Node.js ni CoC, prévue pour fonctionner aussi bien sur
un poste classique que sur du matériel modeste (`x86_64` et `ARM64/aarch64`,
y compris en terminal SSH).

## Fonctionnalités

- Détection automatique de type pour `.vala`, `.vapi` (`vala`) et `.vr` (`vr`).
- Coloration syntaxique pour Vala et les pages déclaratives `.vr` (directives
  `@component`, `@page`, `@title`, `@rendermode`, `@prerender`, `@state`,
  `@factory`, contrôle `@if`/`@else`/`@endif`/`@foreach`/`@endforeach`,
  attributs `@onclick`/`@onsubmit`/`@bind*`, interpolations `{{ … }}` et bloc
  `@code { … }`).
- Indentation de base (4 espaces) pour `.vala` et `.vr`.
- Diagnostics du compilateur de pages (`tools/pages.py --check`) et de
  `meson compile` directement dans la liste `quickfix`.
- Raccourcis locaux au tampon pour compiler, lancer un test Meson ciblé et
  afficher les diagnostics.
- Intégration LSP pour `vala-language-server` avec détection de la racine Meson :
  - **Neovim** : client LSP natif (`vim.lsp.start`), aucune dépendance externe obligatoire ;
  - **Vim classique** : compatible [`vim-lsp`](https://github.com/prabirshrestha/vim-lsp), sans CoC ni Node.js.
- Démarrage/arrêt explicite du LSP et mode dégradé sans LSP pour les machines
  à faible RAM.

## Installation

### 1. Depuis le paquet Debian 13 (recommandé, sans clone Git)

Le paquet Debian `valareborn` installe le plugin dans `/usr/share/valareborn/vim`
(chemin retourné par `valareborn vim-path`). Pour l’activer en une commande :

```sh
# Vim classique (paquet natif Vim 8+/9+)
mkdir -p ~/.vim/pack/valareborn/start && ln -sfn "$(valareborn vim-path)" ~/.vim/pack/valareborn/start/valareborn

# Neovim (paquet natif)
mkdir -p ~/.local/share/nvim/site/pack/valareborn/start && ln -sfn "$(valareborn vim-path)" ~/.local/share/nvim/site/pack/valareborn/start/valareborn
```

Ou ajoutez simplement `/usr/share/valareborn/vim` au `runtimepath` dans `~/.vimrc` / `init.vim` :

```vim
set runtimepath+=/usr/share/valareborn/vim
```

### 2. Depuis un checkout du dépôt source

```sh
# Vim classique
mkdir -p ~/.vim/pack/valareborn/start
ln -sfn /chemin/vers/valareborn/editors/vim ~/.vim/pack/valareborn/start/valareborn

# Neovim
mkdir -p ~/.local/share/nvim/site/pack/valareborn/start
ln -sfn /chemin/vers/valareborn/editors/vim ~/.local/share/nvim/site/pack/valareborn/start/valareborn
```

### 3. Configuration Neovim (`init.lua`)

```lua
require("valareborn").setup({
  lsp = true,                 -- passer à false sur machine très modeste
  autostart = true,           -- passer à false pour démarrer VLS à la demande
  vls_cmd = { "vala-language-server" },
  build_dir = "build",
  ninja_jobs = 0,             -- ex. 1 ou 2 si la RAM est limitée
  check_vr_on_save = false,   -- true pour vérifier automatiquement les .vr à l’enregistrement
})
```

### 4. Configuration Vim classique (`~/.vimrc`) avec `vim-lsp` (facultatif)

Si vous souhaitez le LSP dans Vim classique (sans Node.js ni CoC), installez
`prabirshrestha/vim-lsp`. Le plugin ValaReborn s’enregistre automatiquement sur
`User lsp_setup` dès que `vala-language-server` est dans le `PATH`.

Pour un poste très léger **sans LSP** :

```vim
let g:valareborn_lsp_enabled = 0
let g:valareborn_ninja_jobs = 1
```

## Commandes et raccourcis

| Commande | Raccourci (`<localleader>`) | Rôle |
| --- | --- | --- |
| `:ValaRebornCompile [jobs]` | `<localleader>c` | Lance `meson compile -C build` et remplit `quickfix` |
| `:ValaRebornTest [nom]` | `<localleader>t` | Lance un test Meson ciblé (`--print-errorlogs`) |
| `:ValaRebornCheckVr` | `<localleader>r` (sur `.vr`) | Valide la page `.vr` courante via `pages.py --check` dans `quickfix` |
| `:ValaRebornDiagnostics` | `<localleader>d` | Ouvre les diagnostics LSP (ou `.vr` / `quickfix` en mode léger) |
| `:ValaRebornLspStart` | `<localleader>ls` | Démarre `vala-language-server` sur la racine Meson |
| `:ValaRebornLspStop` | `<localleader>lx` | Arrête le serveur LSP (bascule en mode léger) |
| `:ValaRebornLspStatus` | — | Affiche l’état du LSP et la racine Meson détectée |

Définissez `let g:valareborn_no_mappings = 1` pour désactiver les raccourcis
automatiques.

## Installer `vala-language-server` (x86_64 et ARM64)

`vala-language-server` est **facultatif** : la coloration, l’indentation, la
compilation, les tests ciblés et les diagnostics `.vr` fonctionnent sans lui.

Sur **Debian 13 (`amd64` et `arm64`)**, le paquet n’étant pas toujours présent
dans les dépôts par défaut, il se compile nativement depuis les sources :

```sh
sudo apt update
sudo apt install -y --no-install-recommends \
  git build-essential valac meson ninja-build pkg-config \
  libglib2.0-dev libgee-0.8-dev libjsonrpc-glib-1.0-dev libvala-0.56-dev scdoc

git clone https://github.com/vala-lang/vala-language-server.git
cd vala-language-server
meson setup build --prefix="$HOME/.local" --buildtype=release
# Sur une machine ARM64 à RAM modeste, limiter le parallélisme : -j 1 ou -j 2
meson compile -C build -j 2
meson install -C build
```

Vérifiez ensuite que `~/.local/bin` figure dans votre `PATH` et que
`vala-language-server --version` répond. Configurez et compilez votre projet
ValaReborn une première fois (`meson setup build --wrap-mode=nodownload && meson compile -C build`)
pour générer les fichiers d’introspection Meson lus par VLS.

## Préparation de la parité `.vr` (phase ultérieure)

Pour éviter de dupliquer l’analyse `.vr` entre VSCodium, Vim et Neovim, la
logique de validation et de projection vit dans `tools/pages.py` (mode `--check`
déjà utilisé ici pour `quickfix`). La complétion Vala dans `@code` et `{{ … }}`
pourra s’appuyer sur un pont léger ou un serveur de langage partagé réutilisant
`tools/pages.py` et `vala-language-server`.
