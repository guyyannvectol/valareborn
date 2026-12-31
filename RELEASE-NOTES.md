# ValaReborn 1.2.0

Deuxième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0` et `1.1.0`) : confort CLI (`valareborn test`,
`valareborn vim-path`), plugin Vim/Neovim embarqué dans le `.deb`, serveur LSP
léger partagé pour les pages `.vr` (`vr-lsp.py`), extensions `ValaReborn.Testing`
(multipart et WebSocket) et mesures natives ARM64 PostgreSQL 17.

## Nouveautés majeures de la 1.2.0

### 1. Confort CLI et intégration Vim/Neovim embarquée dans le `.deb`
- **`valareborn test [nom ...] [-j N]`** : prépare `build/` si absent
  (`meson setup --wrap-mode=nodownload`), compile et exécute
  `meson test -C build --print-errorlogs` avec parallélisme borné `-j N`
  pour le matériel modeste. Un projet généré par `valareborn new` se crée,
  se lance (`valareborn run`) et se teste (`valareborn test`) sans manipuler
  directement Meson.
- **Plugin Vim/Neovim embarqué dans `/usr/share/valareborn/vim`** (paquets
  Debian 13 `amd64` et `arm64`) et commande **`valareborn vim-path`** pour
  l’activer en une commande sans clone Git.

### 2. Parité de complétion `.vr` partagée pour Vim et Neovim (`tools/vr-lsp.py`)
- Serveur LSP léger en Python standard (`/usr/share/valareborn/vr-lsp.py`),
  sans Node.js ni CoC, réutilisant `tools/pages.py`, `valac` et
  `vala-language-server` :
  - complétion des directives `.vr` (`@component`, `@page`, `@title`,
    `@rendermode`, `@prerender`, `@state`, `@factory`), blocs (`@if`,
    `@foreach`, `@code`), balises HTML et attributs déclaratifs (`@onclick`,
    `@onsubmit`, `@bind`, `@bind:input`, `@bind:after`, `data-vr-*`) ;
  - complétion Vala dans `@code { … }`, `{{ … }}` et `@onclick="…"` même
    pendant la saisie d’une directive, d’une interpolation ou d’un bloc
    `@code` encore incomplet ;
  - aller à la définition (`textDocument/definition`), survol
    (`textDocument/hover`) et diagnostics stricts `pages.py` + `valac` ;
  - branché sur **Neovim** (`vim.lsp.start`) et **Vim classique** (`vim-lsp`),
    avec mode léger désactivable et option `--light-diagnostics`.

### 3. Guide francophone complet Vim/Neovim et supports tutoriels
- Nouveau chapitre dédié `/docs/vim-neovim/` (et `editors/vim/README.md` mis
  à jour) : ressources francophones vérifiées (`vimtutor fr`, guides et
  aide-mémoires), table complète des raccourcis (`<localleader>c`, `t`, `r`,
  `d`, `ls`, `lx`, `quickfix`), workflow matériel modeste.
- Supports pédagogiques reproductibles dans `editors/vim/tutorials/`
  (également installés dans `/usr/share/valareborn/vim/tutorials/`) :
  plans de tournage séquence par séquence pour deux tutoriels et script
  exécutable `demo-workflow.sh`.

### 4. `ValaReborn.Testing` étendu et tests d’intégration HTTP en pur Vala
- Ajouts rétrocompatibles à `ValaReborn.Testing` :
  - **`TestMultipartFile`** et **`TestClient.post_multipart()`** /
    `TestClient.build_multipart()` pour tester les formulaires fichiers et
    `MediaStore` ;
  - **`TestWebSocket`** et **`TestClient.connect_websocket()`** pour tester
    les circuits serveur interactifs et `ChannelGroup` en pur Vala ;
  - accesseurs JSON supplémentaires sur `TestResponse` (`json_is_null`,
    `json_array_string`, `json_array_int`, `json_array_bool`).
- Migration complète en pur Vala des suites d’intégration HTTP `forms-http`,
  `authz-bulk`, `jobs-media-i18n` et `observability` (validées sur SQLite et
  PostgreSQL 17).

### 5. Hygiène `valac` et mesures natives ARM64 PostgreSQL 17
- Suppression des 12 avertissements `valac` historiques dans `src/`
  (`Mutex`, `GenericSet`, `Soup.ServerMessage.pause/unpause`, `Error`),
  avec **0 modification** des signatures publiques dans `valareborn.vapi`.
- Mesures natives **ARM64 Debian 13 (ARM Neoverse-V3, SQLite 3.46.1 vs
  PostgreSQL 17.12)** relevées dans la CI native `ubuntu-24.04-arm` et
  consignées dans `site/content/validation.md` et `COMPATIBILITY.md`.

## Mise à niveau depuis 1.0.0 ou 1.1.0

Aucune modification de code ni migration de schéma n’est requise : toutes les
évolutions sont strictement additives et rétrocompatibles. Sur Debian 13
(`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.2.0_$(dpkg --print-architecture).deb"
```

## Fichiers publiés (1.2.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.2.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.2.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.2.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.0.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
