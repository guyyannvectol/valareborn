## Pourquoi Vim ou Neovim pour ValaReborn

ValaReborn s’appuie sur des outils en ligne de commande sobres (`valareborn`, `valac`, `meson`, `ninja`). **Vim** et **Neovim** offrent un environnement complet dans le terminal — en local comme en SSH, sur `x86_64` comme sur `ARM64` — sans Electron, sans Node.js et sans CoC.

Le plugin officiel est embarqué directement dans le paquet Debian `valareborn` (`/usr/share/valareborn/vim`) et s’accompagne d’un serveur LSP léger partagé pour les pages `.vr` (`/usr/share/valareborn/vr-lsp.py`).

## Apprendre Vim en français (ressources vérifiées)

Si vous débutez avec l’édition modale, commencez hors ligne puis complétez avec ces ressources francophones :

- **`vimtutor fr`** *(intégré et hors ligne)* : lancez `vimtutor fr` dans un terminal (ou `:Tutor` dans Neovim). En 30 minutes de pratique guidée, vous maîtrisez les modes Normal/Insertion, les déplacements, la suppression et l’enregistrement.
- **[Apprendre Vim en Y minutes (français)](https://learnxinyminutes.com/fr/vim/)** : mémo condensé en une page qui présente la philosophie modale, les déplacements, les opérateurs et les buffers.
- **[Tutoriel vidéo Vim — Grafikart (français)](https://grafikart.fr/tutoriels/vim-685)** : prise en main vidéo en français pour voir les réflexes concrets d’édition dans un terminal.
- **[Vim Cheat Sheet (français)](https://vim.rtorr.com/lang/fr_fr)** : aide-mémoire rapide en français (navigation, copier/coller, recherche, splits, onglets et buffers).
- **[OpenVim (tutoriel interactif dans le navigateur)](https://openvim.com/)** : exercices de mouvements interactifs en ligne (interface en anglais) sans rien installer.
- **[Documentation officielle Vim (`vimhelp.org`)](https://vimhelp.org/)** et **[Documentation LSP de Neovim](https://neovim.io/doc/user/lsp.html)** : références complètes également consultables hors ligne directement dans l’éditeur via `:help`.

## Installation en une commande (Debian 13 ou sources)

### Depuis le paquet Debian 13 (recommandé, sans clone Git)

```sh
# Vim classique (paquet natif Vim 8+/9+)
mkdir -p ~/.vim/pack/valareborn/start && ln -sfn "$(valareborn vim-path)" ~/.vim/pack/valareborn/start/valareborn

# Neovim (paquet natif)
mkdir -p ~/.local/share/nvim/site/pack/valareborn/start && ln -sfn "$(valareborn vim-path)" ~/.local/share/nvim/site/pack/valareborn/start/valareborn
```

`valareborn vim-path` affiche `/usr/share/valareborn/vim` avec le `.deb` installé (ou `editors/vim` depuis un checkout source). Vous pouvez aussi ajouter directement `set runtimepath+=/usr/share/valareborn/vim` dans `~/.vimrc`.

## Configuration Neovim (`init.lua`) et Vim classique (`~/.vimrc`)

### Neovim (client LSP natif, zéro plugin externe requis)

```lua
require("valareborn").setup({
  lsp = true,                       -- passer à false pour le mode léger sans LSP
  vr_lsp = true,                    -- serveur LSP léger pour les pages .vr (vr-lsp.py)
  autostart = true,                 -- false pour démarrer le LSP à la demande (<localleader>ls)
  vls_cmd = { "vala-language-server" },
  vr_lsp_light_diagnostics = false, -- true sur matériel modeste (valac à l’ouverture/sauvegarde)
  build_dir = "build",
  ninja_jobs = 0,                   -- ex. 1 ou 2 si la RAM est limitée
  check_vr_on_save = false,         -- true pour valider les .vr en quickfix à la sauvegarde
})
```

### Vim classique (`~/.vimrc`) avec ou sans `vim-lsp`

Le plugin s’enregistre automatiquement sur `User lsp_setup` si [`prabirshrestha/vim-lsp`](https://github.com/prabirshrestha/vim-lsp) est installé (pour les fichiers `.vala` via `vala-language-server` et pour les pages `.vr` via `vr-lsp.py`), sans CoC ni Node.js.

Pour une configuration sobre (ou sans `vim-lsp`) :

```vim
let g:valareborn_lsp_enabled = 1             " 0 pour désactiver tout LSP (mode léger)
let g:valareborn_vr_lsp_enabled = 1          " 1 pour activer le LSP partagé sur les .vr
let g:valareborn_vr_lsp_light_diagnostics = 1 " limite valac à l’ouverture et à la sauvegarde
let g:valareborn_ninja_jobs = 1              " limite le parallélisme Meson/Ninja
```

## Raccourcis et commandes ValaReborn

Tous les raccourcis sont locaux aux tampons `.vala` et `.vr` (désactivables via `let g:valareborn_no_mappings = 1`). Par défaut dans Vim/Neovim, `<localleader>` est la touche `\`.

| Raccourci | Commande | Effet |
| --- | --- | --- |
| `<localleader>c` | `:ValaRebornCompile [jobs]` | Lance `meson compile -C build` et charge les erreurs dans `quickfix` |
| `<localleader>t` | `:ValaRebornTest [nom]` | Préremplit `:ValaRebornTest ` pour exécuter un test Meson ciblé (`--print-errorlogs`) |
| `<localleader>r` | `:ValaRebornCheckVr` | Sur `.vr`, valide la page courante via `pages.py --check` dans `quickfix` |
| `<localleader>d` | `:ValaRebornDiagnostics` | Ouvre les diagnostics LSP du tampon (ou `quickfix` / `pages.py --check` en mode léger) |
| `<localleader>ls` | `:ValaRebornLspStart` | Démarre le serveur LSP adapté au fichier courant (`vala_ls` ou `valareborn_vr_ls`) |
| `<localleader>lx` | `:ValaRebornLspStop` | Arrête les serveurs LSP actifs pour revenir au mode léger |
| — | `:ValaRebornLspStatus` | Affiche les clients LSP actifs et la racine `meson.build` détectée |

### Naviguer efficacement dans la liste `quickfix`

Après `<localleader>c`, `<localleader>r` ou `<localleader>t` :

- `:copen` : ouvrir la fenêtre des erreurs/résultats ;
- `:cn` (`:cnext`) / `:cp` (`:cprev`) : sauter à l’erreur suivante / précédente ;
- `:ccl` (`:cclose`) : fermer la fenêtre `quickfix`.

## Complétion `.vr`, navigation et diagnostics

Le pont LSP partagé `vr-lsp.py` réutilise directement `tools/pages.py`, `valac` et `vala-language-server` :

- **Directives d’en-tête et blocs** : complétion de `@component`, `@page`, `@title`, `@rendermode` (`Static`, `InteractiveServer`, `InteractiveWebAssembly`, `InteractiveAuto`), `@prerender` (`true`/`false`), `@state`, `@factory`, `@if`/`@else`/`@endif`, `@foreach`/`@endforeach` et `@code`.
- **HTML et attributs déclaratifs** : balises courantes, fermeture automatique `</balise>`, attributs `@onclick`, `@onsubmit`, `@bind`, `@bind:input`, `@bind:after`, `data-vr-focus`, `data-vr-full-load`.
- **Complétion Vala dans `@code { … }`, `{{ … }}` et `@onclick="…"`** : projetée vers `vala-language-server` avec découverte automatique des fichiers compagnons du projet (`main.vala`, autres `.vala` et autres `pages/*.vr`), y compris pendant la saisie d’une directive, d’une interpolation ou d’un bloc `@code` encore incomplet. Si `vala-language-server` est absent, `vr-lsp.py` continue de fournir les directives, le HTML et les diagnostics `pages.py`/`valac` sans erreur.
- **Aller à la définition et survol** : depuis `{{ counter.label () }}` ou `{{ other.greeting () }}`, `gd` (ou `vim.lsp.buf.definition()` / `:LspDefinition`) saute directement sur la déclaration dans `@code { … }`, dans un fichier `.vala` compagnon, dans une autre page `pages/*.vr` ou dans `valareborn.vapi` ; `K` affiche la documentation des directives, attributs ou symboles Vala.
- **Diagnostics à la volée vs à la demande** :
  - **À la volée (par défaut avec LSP)** : `pages.py` + `valac` publient les diagnostics stricts au fil de l’édition, en incluant automatiquement les fichiers compagnons du projet (`main.vala` et autres `pages/*.vr`, désactivable via `--no-project-sources`).
  - **Hybride sobre (`vr_lsp_light_diagnostics = true`)** : `pages.py` vérifie au fil de la saisie, et `valac` ne tourne qu’à l’ouverture et à la sauvegarde.
  - **À la demande (sans LSP)** : désactivez le LSP (`<localleader>lx`) et utilisez `<localleader>r` (`pages.py --check`), `valareborn check` et `<localleader>c` (`meson compile`) dans `quickfix`.

Dans Neovim sans plugin de complétion externe, déclenchez la complétion LSP en mode Insertion avec `Ctrl+X` puis `Ctrl+O` (`omnifunc`), et configurez `gd` / `K` via un `LspAttach` classique :

```lua
vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local opts = { buffer = ev.buf }
    vim.keymap.set("n", "gd", vim.lsp.buf.definition, opts)
    vim.keymap.set("n", "K", vim.lsp.buf.hover, opts)
  end,
})
```

## Workflow concret sur matériel modeste (`x86_64` ou `ARM64`)

Sur une machine limitée en CPU ou en RAM (par exemple 1 vCPU / 900 Mio de RAM) :

1. Créez l’application et vérifiez les tests avec un seul travailleur :
   ```sh
   valareborn new mon-app
   cd mon-app
   valareborn test app -j 1
   ```
2. Configurez Vim/Neovim pour limiter la mémoire :
   - `ninja_jobs = 1` (un seul processus `valac`/`gcc` à la fois) ;
   - `autostart = false` (démarrez le LSP uniquement quand vous éditez un composant complexe via `<localleader>ls`, puis arrêtez-le avec `<localleader>lx`) ;
   - ou `vr_lsp_light_diagnostics = true` pour éviter de relancer `valac` à chaque frappe.
3. Travaillez avec deux terminaux (ou `tmux`) : `valareborn run` dans le premier, Vim/Neovim dans le second, et `<localleader>t` (`:ValaRebornTest app`) ou `valareborn test app -j 1` pour vérifier vos tests Vala sans lancer toute la suite.

## Scénarios de tutoriels et démonstration reproductible

Le dossier `editors/vim/tutorials/` (également installé dans `/usr/share/valareborn/vim/tutorials/` par le paquet `.deb`) contient des supports prêts à l’emploi :

- **`tutoriel-1-debuter-vim-valareborn.md`** : plan de tournage séquence par séquence pour débuter dans Vim avec ValaReborn (modes, navigation, buffers, splits, `quickfix`).
- **`tutoriel-2-pages-vr-lsp-tests.md`** : plan de tournage pour créer et éditer une page `.vr` avec complétion/diagnostics, aller à la définition, compiler et exécuter `valareborn test` sans quitter Vim/Neovim.
- **`demo-workflow.sh`** : script shell reproductible qui exécute tout le parcours CLI (`valareborn new`, `valareborn test`, `pages.py --check`, session LSP `vr-lsp.py`) dans un répertoire temporaire, prêt à être lancé en direct ou enregistré avec `asciinema` ou `vhs`.
