# ValaReborn 1.1.0

Première version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0`) : support **ARM64 (`aarch64`) natif** pour
Debian 13, API publique de tests d’application en pur Vala
**`ValaReborn.Testing`**, et intégration légère **Vim / Neovim** sans Node.js
ni CoC.

## Nouveautés majeures de la 1.1.0

### 1. Support ARM64 (`aarch64`) natif
- **Paquet Debian 13 `arm64` officiel** (`valareborn_1.1.0_arm64.deb`) construit
  et validé nativement sans accès aux sources dans Debian 13 vierge (`amd64` et
  `arm64` en parallèle dans la CI sur `ubuntu-24.04` et `ubuntu-24.04-arm`).
- **Outillage multi-architecture et matériel modeste** :
  - `tools/validate-release.py --deb` et `tools/package-deb.sh` acceptent
    nativement `amd64` et `arm64` (`armhf` 32 bits hors périmètre), avec
    `VR_BUILD_JOBS` (`-j1`/`-j2`) et permissions `DEBIAN/` sûres (`0755`).
  - Correction ABI AArch64 sur l’appel variadique `prctl` dans `tools/dev.py`
    et vérification `-funsigned-char -Wtype-limits`.
  - Script de mesure reproductible `tools/measure-platform.py` distinguant
    explicitement exécution native (`native-arm64`, `native-x86_64`) et
    émulation QEMU (`debian-arm64-qemu`, vérification de secours uniquement).
  - Validé nativement sur ARM Neoverse-N1 (`-j1`, 1 CPU / 900 Mio RAM) :
    démarrage HTTP `36,5 ms`, RSS `11,87 Mio`, banc mixte SQLite `956,6 req/s`
    (p50 `1,04 ms`), test starter Vala en `0,04 s`.

### 2. Tests d’application en pur Vala (`ValaReborn.Testing`)
- **Cycle de vie `Application` enrichi (additif, rétrocompatible)** :
  `Application.listen_ephemeral()`, `Application.stop()`,
  `Application.bound_port` et `Application.local_url`.
- **Espace public `ValaReborn.Testing`** (`src/testing.vala`) :
  - `TestServer` : démarre l’application sur `127.0.0.1` avec port éphémère,
    expose son URL réelle et libère ses circuits/sockets à l’arrêt.
  - `TestClient` et `TestResponse` : requêtes `GET`/`HEAD`/`POST`/`PUT`/`PATCH`/`DELETE`
    (en-têtes, cookies automatiques via `CookieJar`, JSON, formulaires, corps
    bruts) pilotant le `MainContext` courant sans blocage avec `Soup.Server` ni
    `DatabaseExecutor`.
  - `TempSqliteDatabase` et `TestPostgresDatabase` : base SQLite temporaire
    nettoyée automatiquement, et base PostgreSQL de test protégée contre toute
    cible distante/production grâce à un schéma isolé `vr_test_*`.
- **Projets générés prêts à tester** : `valareborn new` génère désormais
  `tests/app_test.vala` (raccordé à `meson test -C build --print-errorlogs`) et
  le dépôt inclut le scénario réaliste complet `tests/testing_integration.vala`
  (authentification, dashboard SSR, pagination, jointures/tags `ManyToMany`,
  création transactionnelle + rollback, erreurs `400`/`401`/`404`).

### 3. Intégration légère Vim et Neovim (`editors/vim/`)
- Détection `.vala`, `.vapi` et `.vr` (remplaçant le type historique `vera` de
  Vim 9.1), coloration syntaxique Vala et directives `.vr`, indentation 4 espaces.
- Diagnostics `tools/pages.py --check` et `meson compile` directement dans la
  liste `quickfix` (`:ValaRebornCompile`, `:ValaRebornTest`, `:ValaRebornCheckVr`,
  `:ValaRebornDiagnostics`).
- Support LSP `vala-language-server` (racine `meson.build`) via le client
  natif **Neovim** (`vim.lsp.start`) et **`vim-lsp`** sur Vim classique, sans
  CoC ni Node.js, avec démarrage/arrêt explicite et mode dégradé sans LSP pour
  machines modestes.

## Mise à niveau depuis 1.0.0

Aucune modification de code ni migration de schéma n’est requise pour passer de
`1.0.0` à `1.1.0` : toutes les évolutions sont additives et rétrocompatibles.
Sur Debian 13 (`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.1.0_$(dpkg --print-architecture).deb"
```

## Fichiers publiés (1.1.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.1.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.1.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.1.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.0.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
