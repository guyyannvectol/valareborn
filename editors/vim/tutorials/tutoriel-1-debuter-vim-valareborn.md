# Tutoriel 1 — Débuter avec Vim pour ValaReborn

- **Durée cible** : 8 à 10 minutes
- **Public** : développeur Vala / web qui découvre Vim ou Neovim
- **Prérequis** : Debian 13 avec le paquet `valareborn` installé, `vim` ou `nvim`

## Plan de tournage séquence par séquence

### Séquence 1 — Pourquoi Vim/Neovim et prérequis (00:00 – 01:00)

- **À l’écran** : terminal propre, `valareborn --version` et `valareborn vim-path`.
- **Commandes** :
  ```sh
  valareborn --version
  valareborn vim-path
  mkdir -p ~/.vim/pack/valareborn/start && ln -sfn "$(valareborn vim-path)" ~/.vim/pack/valareborn/start/valareborn
  ```
- **Points clés** : zéro clone Git, zéro Node.js, identique sur `x86_64` et `ARM64` (y compris en SSH). Mentionner `vimtutor fr` pour s’exercer hors ligne.

### Séquence 2 — Créer une application et ouvrir le projet (01:00 – 02:30)

- **Commandes** :
  ```sh
  valareborn new mon-app
  cd mon-app
  valareborn test -j 1
  vim pages/home.vr
  ```
- **À montrer** : détection automatique du type `vr` (`:set filetype?`), coloration des directives `@component`, `@page`, `@title`, `@rendermode` et du HTML.

### Séquence 3 — Modes Normal, Insertion et Commande (02:30 – 04:30)

- **Gestes à montrer lentement** :
  - `j` / `k` / `h` / `l` et `w` / `b` pour se déplacer sur `<h1>Bienvenue dans ValaReborn</h1>`.
  - `cit` (change inner tag) ou `i` pour passer en mode Insertion, modifier le titre, puis `Échap` pour revenir en mode Normal.
  - `u` pour annuler, `Ctrl+R` pour rétablir.
  - `:w` pour sauvegarder.

### Séquence 4 — Buffers et splits entre `.vr`, `main.vala` et `tests/app_test.vala` (04:30 – 06:30)

- **Commandes dans Vim** :
  - `:e main.vala` puis `:ls` et `:b#` (basculer rapidement entre deux fichiers).
  - `:vsp tests/app_test.vala` pour ouvrir le test en Vala côte à côte.
  - `Ctrl+W w` pour passer d’une fenêtre à l’autre ; `:q` pour fermer un split.
  - Recherche rapide avec `/create_app` puis `n` / `N`.

### Séquence 5 — Liste `quickfix` : vérifier `.vr`, compiler et tester (06:30 – 09:00)

- **Scénario concret** :
  1. Ouvrir `pages/home.vr`, introduire volontairement `@rendermode Invalide`, sauvegarder (`:w`).
  2. Taper `\r` (`<localleader>r`, alias `:ValaRebornCheckVr`).
  3. Montrer la fenêtre `quickfix` ouverte avec l’erreur exacte ligne 4 (`:cn`, `:cp`, `:copen`, `:ccl`).
  4. Corriger en `@rendermode Static`, sauvegarder, relancer `\r` → « page `.vr` valide ».
  5. Lancer `\c` (`:ValaRebornCompile`) puis `\t app` (`:ValaRebornTest app`) → tout passe sans quitter Vim.

### Séquence 6 — Conclusion et suite (09:00 – 10:00)

- Rappeler les 3 commandes de survie (`Échap`, `:w`, `:wq` / `:q!`) et les ressources en français (`vimtutor fr`, `learnxinyminutes.com/fr/vim/`, `vim.rtorr.com/lang/fr_fr`).
- Annoncer le **Tutoriel 2** : complétion `.vr` / Vala, aller à la définition et workflow léger.
