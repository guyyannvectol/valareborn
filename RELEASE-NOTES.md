# ValaReborn 1.5.0

Cinquième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0` à `1.4.0`), regroupant la sécurité HTTP clé en
main (`SecurityHeaders`, `CorsPolicy`, `AdminAuth.login_limiter`), le
diagnostic CLI `valareborn doctor` et la parité multi-fichiers VLS dans
l’extension `ValaReborn Pages 1.1.0`.

## Nouveautés majeures de la 1.5.0

### 1. En-têtes de sécurité HTTP, CORS opt-in et protection login admin
- **`ValaReborn.SecurityHeaders`** (`Application.security_headers` global ou
  `middleware()` par route) :
  - Preset `SecurityHeaders.strict (allow_wasm, hsts_max_age_seconds, trust_forwarded_proto)`
    et helper `SecurityHeaders.default_csp (allow_wasm)` compatibles avec le
    pont JS et WebAssembly (`'wasm-unsafe-eval'` opt-in).
  - Renseigne `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`,
    `Permissions-Policy`, `Content-Security-Policy` et n’émet
    `Strict-Transport-Security` que sur HTTPS (`https://` ou
    `X-Forwarded-Proto: https` quand `trust_forwarded_proto` est activé).
- **`ValaReborn.CorsPolicy`** :
  - Middleware opt-in pour routes API avec gestion des pré-vérifications
    `OPTIONS` (`204` / `403`), maintenance de `Vary: Origin` et refus garanti
    du joker `*` lorsque `allow_credentials = true`.
- **`AdminAuth.login_limiter`** :
  - Limitation de débit anti-brute-force en une ligne sur `POST /admin/login/`
    (`429 Too Many Requests` + `Retry-After` et `X-RateLimit-*` avant
    vérification du mot de passe).

### 2. Diagnostic d’environnement CLI (`valareborn doctor`)
- **`valareborn doctor [--json]`** vérifie en une commande le socle SSR requis
  (`valac`, `meson`, `ninja`, `pkg-config`, `valareborn.vapi`), les outils
  Vim/Neovim/LSP, la chaîne WebAssembly facultative (`clang`, `wasm-ld`,
  `wasi-libc`) et les services PostgreSQL/Redis facultatifs.
- Validé dans `tests/standalone_app.py` et dans une Debian 13 vierge sans
  sources ni WebAssembly (`tools/validate-release.py --deb`).

### 3. Parité multi-fichiers VLS dans `ValaReborn Pages 1.1.0`
- L’extension VSCodium/VS Code (`editors/vscodium`) transmet désormais
  `valaReborn.diagnosticSources` (`.vala` et `.vr`) à `vala-language-server`
  pour la complétion Vala (avec `-D VR_TEST_BUILD` pour `main.vala`), et
  invalide automatiquement la projection à la sauvegarde des fichiers
  compagnons.
- Testé avec `npm test`, `test_vsix.py` et VSCodium réel avec et sans
  `VR_TEST_VLS=1`.

### 4. Gouvernance SemVer
- Règles strictes SemVer 2.0.0 (`PATCH` sans ajout d’API ni commande CLI ;
  regroupement des ajouts `MINOR` en jalons cohérents) formalisées dans
  `AGENTS.md`.

## Mise à niveau depuis 1.0.0 à 1.4.0

Aucune modification de code ni migration de schéma n’est requise : toutes les
évolutions sont strictement additives et rétrocompatibles. Sur Debian 13
(`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.5.0_$(dpkg --print-architecture).deb"
valareborn doctor
```

## Fichiers publiés (1.5.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.5.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.5.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.5.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.1.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
