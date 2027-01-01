# ValaReborn 1.8.0

Huitième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0` à `1.7.0`), regroupant la gestion et révocation
sélective des sessions actives (admin et comptes publics), la consultation
back-office en lecture seule du journal `AdminAudit`, l’enrichissement du
compilateur WebAssembly `.vr` automatique (`<select @bind>`, `<textarea @bind>`,
comparaisons `int` en `@if`, `ValaReborn Pages 1.3.0`) ainsi que le durcissement
CI et des tests WebSocket.

## Nouveautés majeures de la 1.8.0

### 1. Gestion et révocation sélective des sessions actives & limitation de débit publique
- **`SessionInfo`** (`src/auth.vala`) : expose uniquement des métadonnées sûres
  (`id`, `account`, `created_at`, `expires_at`, `is_current`) avec un identifiant
  opaque dérivé sans jamais exposer le jeton porteur ni son empreinte stockée.
- **`AuthStore`** (`src/auth.vala`) et **`PublicAccountStore`**
  (`src/public_accounts.vala`) :
  - `list_sessions (account, current_token = null)` pour lister les sessions
    actives non expirées d’un compte ;
  - `revoke_session (account, session_id)` pour révoquer une session précise
    appartenant au compte (isolation stricte inter-comptes) ;
  - `revoke_other_sessions (current_token)` pour révoquer toutes les autres
    sessions actives tout en conservant la session courante ;
  - 100 % compatible avec les tables existantes `vr_sessions` et
    `vr_public_sessions` sans aucune migration obligatoire.
- **`PublicAccountHttp.check_rate_limit`** (`src/public_accounts.vala`) :
  limitation de débit opt-in via `RateLimiter` pour les actions sensibles des
  comptes publics (connexion, inscription, réinitialisation — en-têtes
  `X-RateLimit-*`, HTTP `429` + `Retry-After` + `Cache-Control: no-store`),
  démontrée dans `examples/accounts/main.vala` et couverte sur SQLite +
  PostgreSQL (`tests/core.vala`, `tests/public_accounts.py`).

### 2. Consultation back-office du journal `AdminAudit`
- **`mount_admin_audit (app, path, database, auth, permission = "vr_admin_audit.view", enable_csv_export = false, csv_max_rows = 10000)`**
  (`src/admin.vala`) :
  - Vue strictement **en lecture seule** (`GET`/`HEAD`, `405` sur `POST`),
    protégée par session `AdminAuth` et permission dédiée ou personnalisée
    (`vr_admin_audit.view` par défaut) ;
  - Compatible avec `AdminAuth.with_executor`, paginée par `offset` (20 entrées
    par page), filtrable par `model`, `actor` et `correlation_id`, servie avec
    `Cache-Control: no-store` et `X-Frame-Options: DENY` et échappement HTML
    complet sans exposer de secrets ;
  - Export CSV sécurisé opt-in (`export.csv` / `?export=csv`) réutilisant
    `AdminModelPolicy.escape_csv_cell` (RFC 4180 + neutralisation anti-injection
    de formules) ;
  - Montée sur `/admin/audit/` dans `examples/demo.vala` et couverte sur SQLite
    et PostgreSQL (`tests/core.vala`, `tests/authz_bulk.vala`).

### 3. WebAssembly `.vr` automatique (`<select @bind>`, `<textarea @bind>`, comparaisons `int` en `@if`)
- **`tools/pages.py`** et **`ValaReborn Pages 1.3.0`** (`editors/vscodium`) :
  - Prise en charge vérifiée en WebAssembly automatique (seul et combiné avec
    `@state`) de `<select @bind="champ">` et `<textarea @bind="champ">` (y
    compris saisies multilignes UTF-8) vers un champ `string` ;
  - Comparaisons simples d’entiers dans `@if` (`==`, `!=`, `<`, `<=`, `>`, `>=`
    entre un champ `int` ou `<state>.length` et une constante entière littérale),
    ainsi que `{{ <state>.length.to_string () }}` et `@if <state>.length` y
    compris dans les composants `@state` purs (préservant le format
    `valareborn-list:<version>\n`) ;
  - Préservation stricte de l’ABI texte `vr_text_validate` / `vr_text_view` /
    `vr_text_dispatch`, zéro import WASI, diagnostics stricts pour tout construct
    hors sous-ensemble portable et **parité HTML octet pour octet** entre
    `InteractiveServer`, `InteractiveWebAssembly` et `InteractiveAuto` sur
    `/preparation-parite/` et `/liste-parite/` (`tests/keyed_lines.vala`,
    `tests/standalone_app.py`, `tests/browser.cjs`, `tests/vr_lsp.py`,
    `editors/vscodium`).

### 4. Fiabilité CI et tests WebSocket
- **`meson.build`** et **`site/build.sh`** : copie de `valareborn.deps` dans le
  répertoire de build Meson et passage de `VR_VAPIDIR` au test `vr-lsp` ainsi
  qu’à `VALAREBORN_VERIFY=1` afin de valider systématiquement contre la VAPI
  fraîchement compilée.
- **`src/testing.vala`** : session `Soup.Session` dédiée par connexion WebSocket
  et drainage propre du `MainContext` dans `TestClient.connect_websocket` /
  `TestWebSocket.close`, éliminant la rare course `libsoup` observée sur ARM64.

## Mise à niveau depuis 1.0.0 à 1.7.0

Aucune modification de code ni migration de schéma obligatoire n’est requise :
toutes les évolutions sont strictement additives et rétrocompatibles. Sur
Debian 13 (`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.8.0_$(dpkg --print-architecture).deb"
valareborn doctor
```

## Fichiers publiés (1.8.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.8.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.8.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.8.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.3.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
