# Tutoriel 2 — Pages `.vr`, complétion LSP et tests Vala dans Vim / Neovim

- **Durée cible** : 10 à 12 minutes
- **Public** : développeur déjà à l’aise avec les bases de Vim (Tutoriel 1)
- **Prérequis** : paquet Debian `valareborn` installé, Neovim (recommandé pour le LSP natif) ou Vim + `vim-lsp`, et `vala-language-server` (facultatif, pour la complétion Vala)

## Plan de tournage séquence par séquence

### Séquence 1 — Configuration Neovim prête à l’emploi (00:00 – 01:30)

- **À l’écran** : extrait minimal d’`init.lua` :
  ```lua
  require("valareborn").setup({
    lsp = true,
    vr_lsp = true,
    ninja_jobs = 1,
  })
  ```
- Ouvrir `pages/counter.vr` dans un projet créé avec `valareborn new demo-vim` et lancer `:ValaRebornLspStatus` pour montrer `valareborn_vr_ls` actif sur la racine `meson.build`.

### Séquence 2 — Complétion des directives, HTML et attributs déclaratifs (01:30 – 04:00)

- Créer une nouvelle page `pages/notes.vr` (`:e pages/notes.vr`) :
  1. Taper `@` en début de fichier → complétion des directives (`@component`, `@page`, `@title`, `@rendermode`, `@prerender`, `@state`, `@factory`).
  2. Sur `@rendermode `, montrer les 4 modes (`Static`, `InteractiveServer`, `InteractiveWebAssembly`, `InteractiveAuto`).
  3. Dans le balisage, taper `<but` → `button`, puis `<button @on` → `@onclick`, puis `<input @bi` → `@bind`, `@bind:input`, `@bind:after`.
  4. Sur `@rendermode` ou `@onclick`, appuyer sur `K` (`hover`) pour afficher la documentation en français.

### Séquence 3 — Complétion Vala dans `{{ … }}` et `@code { … }` pendant la saisie (04:00 – 06:30)

- **Scénario démonstratif (même incomplet)** :
  1. Laisser `@rendermode ` ou `{{ count.` non fermé et `@code {` sans `}` final.
  2. Après `count.` dans `<output>{{ count.`, déclencher la complétion (`Ctrl+X Ctrl+O` ou auto-complétion) → `to_string` apparaît via `vr-lsp.py` → `vala-language-server`.
  3. Dans `@code {`, taper `message.` sur un champ `private string message;` → `length`, `strip`, etc.
  4. Compléter la page et utiliser `gd` sur `count` dans `{{ count.to_string () }}` : le curseur saute directement sur `private int count;` dans `@code { … }` !

### Séquence 4 — Diagnostics stricts `pages.py` + `valac` en direct (06:30 – 08:15)

- Introduire une variable inexistante `{{ inconnu }}` dans `pages/counter.vr` :
  - le diagnostic `valac` apparaît sur la ligne exacte du fichier `.vr` ;
  - appuyer sur `<localleader>d` (`:ValaRebornDiagnostics`) pour ouvrir la liste ;
  - corriger la faute de frappe → le diagnostic disparaît immédiatement.

### Séquence 5 — Enregistrer un test Vala et l’exécuter sans quitter Vim (08:15 – 10:15)

- Ouvrir `tests/app_test.vala` en split (`:vsp tests/app_test.vala`), ajouter une assertion sur la nouvelle page ou le compteur, sauvegarder.
- Appuyer sur `<localleader>c` (`:ValaRebornCompile`) puis `<localleader>t app` (`:ValaRebornTest app`) — ou en terminal `valareborn test app -j 1`.
- Montrer la rapidité d’exécution des tests natifs Vala (`ValaReborn.Testing`).

### Séquence 6 — Bascule en mode léger pour matériel modeste (10:15 – 11:30)

- Taper `<localleader>lx` (`:ValaRebornLspStop`) puis `:ValaRebornLspStatus` → « mode léger sans LSP ».
- Montrer que coloration, indentation, `<localleader>r` (`pages.py --check`), `<localleader>c` et `<localleader>t` continuent de fonctionner avec une empreinte RAM minimale.
- Mentionner `vr_lsp_light_diagnostics = true` et `ninja_jobs = 1` pour les machines `ARM64` ou VPS à 1 vCPU.
