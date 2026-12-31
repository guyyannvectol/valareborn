# ValaReborn 1.3.0

Troisième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0`, `1.1.0` et `1.2.0`) : nouvelles commandes CLI
`valareborn check` et `valareborn add-page`, résolution multi-fichiers du
projet dans `tools/vr-lsp.py`, et poursuite de la migration des suites
d’intégration HTTP/WebSocket en pur Vala.

## Nouveautés majeures de la 1.3.0

### 1. Confort CLI applicatif (`valareborn check` et `valareborn add-page`)
- **`valareborn check [fichiers ...]`** : valide toutes les pages `.vr` du
  projet (ou les fichiers passés en argument) via `pages.py --check` sans
  lancer de compilation ni d’outillage WebAssembly, avec sortie au format
  `quickfix`.
- **`valareborn add-page <nom> [--route /chemin/] [--mode MODE] [--title "Titre"]`** :
  génère un squelette déclaratif `pages/<nom>.vr` (`Static`,
  `InteractiveServer`, `InteractiveWebAssembly` ou `InteractiveAuto`),
  met à jour automatiquement la liste `foreach page : [...]` dans `meson.build`
  et affiche la ligne `NomPage.register (app);` à ajouter dans `main.vala`.

### 2. Résolution multi-fichiers dans le serveur LSP `.vr` (`tools/vr-lsp.py`)
- Découverte automatique des fichiers compagnons du projet (`*.vala` hors
  `tests/`/`build/`/`subprojects/` et autres `pages/*.vr`) pour les diagnostics
  stricts `valac`, avec support des tampons `.vr` non encore enregistrés.
- Options `--source <chemin>` (explicite, répétable) et `--no-project-sources`
  pour préserver le mode ultra-léger sur matériel modeste.

### 3. Poursuite de la migration des tests HTTP/WebSocket en pur Vala
- Migration complète en pur Vala (`ValaReborn.Testing`) des suites
  **`async-binding`** (`tests/async_binding.vala`) et **`keyed-lines`**
  (`tests/keyed_lines.vala`, incluant la parité HTML octet pour octet entre
  serveur et module WebAssembly).
- Correction de la durée de vie de chaînes temporaires `Regex.match` sur
  `TestResponse.body` sous `MALLOC_PERTURB_`.
- Documentation CLI consolidée dans `site/content/configuration.md` et
  `ROADMAP.md` actualisé pour la série `1.x`.

## Mise à niveau depuis 1.0.0, 1.1.0 ou 1.2.0

Aucune modification de code ni migration de schéma n’est requise : toutes les
évolutions sont strictement additives et rétrocompatibles. Sur Debian 13
(`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.3.0_$(dpkg --print-architecture).deb"
```

## Fichiers publiés (1.3.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.3.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.3.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.3.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.0.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
