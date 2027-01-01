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
- **Serveur LSP léger partagé pour `.vr`** (`tools/vr-lsp.py`, installé dans
  `/usr/share/valareborn/vr-lsp.py`), réutilisant `tools/pages.py`, `valac` et
  `vala-language-server` :
  - complétion des directives `.vr`, blocs (`@if`, `@foreach`, `@code`),
    balises HTML courantes et attributs déclaratifs (`@onclick`, `@onsubmit`,
    `@bind`, `@bind:input`, `@bind:after`, `data-vr-*`) ;
  - complétion Vala dans `@code { … }`, `{{ … }}` et `@onclick="…"` (y compris
    pendant la saisie d’une directive, d’une interpolation ou d’un bloc `@code`
    encore incomplet) via projection vers `vala-language-server`, incluant les
    symboles déclarés dans `main.vala`, les `.vala` compagnons et les autres
    `pages/*.vr` ;
  - aller à la définition (`textDocument/definition`, remappé vers `@code`,
    les `.vala` compagnons et les autres `pages/*.vr`) et documentation au
    survol (`textDocument/hover`) ;
  - diagnostics stricts (`pages.py` + `valac`) publiés en LSP avec découverte
    automatique des fichiers compagnons du projet (`--no-project-sources` pour
    isoler la page courante).
- Diagnostics `quickfix` hors LSP (`tools/pages.py --check`, `meson compile`,
  `meson test --print-errorlogs`).
- Intégration LSP pour `.vala` (`vala-language-server`) et `.vr` (`vr-lsp.py`)
  avec détection de la racine Meson :
  - **Neovim** : client LSP natif (`vim.lsp.start`), aucune dépendance externe obligatoire ;
  - **Vim classique** : compatible [`vim-lsp`](https://github.com/prabirshrestha/vim-lsp), sans CoC ni Node.js.
- Démarrage/arrêt explicite du LSP et mode léger sans LSP (ou diagnostics
  allégés `--light-diagnostics`) pour les machines à faible RAM.

## Apprendre Vim en français (ressources vérifiées)

- **`vimtutor fr`** (intégré et hors ligne dans Vim ; `:Tutor` dans Neovim) :
  30 minutes de pratique guidée dans le terminal.
- [Apprendre Vim en Y minutes (français)](https://learnxinyminutes.com/fr/vim/) :
  mémo complet en une page.
- [Tutoriel vidéo Vim — Grafikart (français)](https://grafikart.fr/tutoriels/vim-685) :
  prise en main vidéo des modes et déplacements.
- [Vim Cheat Sheet (français)](https://vim.rtorr.com/lang/fr_fr) :
  aide-mémoire rapide en français.
- [OpenVim](https://openvim.com/) : tutoriel interactif dans le navigateur (en anglais).
- [Documentation officielle Vim (`vimhelp.org`)](https://vimhelp.org/) et
  [Documentation LSP Neovim](https://neovim.io/doc/user/lsp.html) (aussi disponibles
  hors ligne via `:help`).

## Installation

### 1. Depuis le paquet Debian 13 (recommandé, sans clone Git)

Le paquet Debian `valareborn` installe le plugin dans `/usr/share/valareborn/vim`
(chemin retourné par `valareborn vim-path`) et le serveur LSP `.vr` dans
`/usr/share/valareborn/vr-lsp.py`. Pour l’activer en une commande :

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
  lsp = true,                       -- passer à false sur machine très modeste
  vr_lsp = true,                    -- complétion/diagnostics .vr via vr-lsp.py
  autostart = true,                 -- passer à false pour démarrer le LSP à la demande
  vls_cmd = { "vala-language-server" },
  vr_lsp_light_diagnostics = false, -- true pour n’exécuter valac qu’à l’ouverture et la sauvegarde
  build_dir = "build",
  ninja_jobs = 0,                   -- ex. 1 ou 2 si la RAM est limitée
  check_vr_on_save = false,         -- true pour vérifier les .vr en quickfix à l’enregistrement
})
```

### 4. Configuration Vim classique (`~/.vimrc`) avec `vim-lsp` (facultatif)

Si vous souhaitez le LSP dans Vim classique (sans Node.js ni CoC), installez
`prabirshrestha/vim-lsp`. Le plugin ValaReborn enregistre automatiquement
`vala-language-server` (pour `.vala`) et `valareborn-vr-lsp` (pour `.vr`) sur
`User lsp_setup`.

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
| `:ValaRebornLspStart` | `<localleader>ls` | Démarre le serveur LSP adapté (`.vala` ou `.vr`) sur la racine Meson |
| `:ValaRebornLspStop` | `<localleader>lx` | Arrête les serveurs LSP (bascule en mode léger) |
| `:ValaRebornLspStatus` | — | Affiche l’état du LSP et la racine Meson détectée |

Navigation `quickfix` associée : `:copen` (ouvrir), `:cn` (erreur suivante),
`:cp` (erreur précédente), `:ccl` (fermer).

Définissez `let g:valareborn_no_mappings = 1` pour désactiver les raccourcis
automatiques.

## Workflow concret sur matériel modeste

```sh
valareborn new mon-app
cd mon-app
valareborn test app -j 1
```

Dans Neovim (`init.lua`), combinez `ninja_jobs = 1`, `autostart = false` (ou
`vr_lsp_light_diagnostics = true`), et utilisez `<localleader>ls` /
`<localleader>lx` pour n’activer le LSP que lorsque vous en avez besoin.

## Installer `vala-language-server` (x86_64 et ARM64)

`vala-language-server` est **facultatif** : la coloration, l’indentation, la
complétion des directives/HTML `.vr`, la compilation, les tests ciblés et les
diagnostics `pages.py` + `valac` fonctionnent sans lui. Il ajoute la complétion
et la navigation Vala dans `.vala`, `@code { … }` et `{{ … }}`.

Sur **Debian 13 (`amd64` et `arm64`)**, il se compile nativement depuis les sources :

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
`command -v vala-language-server` répond. Configurez et compilez votre projet
ValaReborn une première fois (`valareborn test -j 1` ou
`meson setup build --wrap-mode=nodownload && meson compile -C build`) pour
générer les fichiers d’introspection Meson lus par VLS.

## Tutoriels et script de démonstration

Consultez le dossier [`tutorials/`](tutorials/README.md) pour les plans de
tournage détaillés (Tutoriel 1 : débuter avec Vim pour ValaReborn ; Tutoriel 2 :
pages `.vr`, complétion/diagnostics LSP et tests en pur Vala) ainsi que le
script reproductible `tutorials/demo-workflow.sh`.
