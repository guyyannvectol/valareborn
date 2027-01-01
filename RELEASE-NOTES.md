# ValaReborn 1.9.0

Neuvième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0` à `1.8.0`), regroupant l’interface back-office de
gestion des sessions administrateur, les proxys inverses de confiance explicites
(`TrustedProxies`), l’enrichissement des conditions `@if` en WebAssembly `.vr`
automatique (`ValaReborn Pages 1.4.0`) ainsi que le durcissement de la fiabilité
CI sous Ubuntu 24.04 (`libsoup 3.4.4` et démarrage Compose multi-instance).

## Nouveautés majeures de la 1.9.0

### 1. Interface back-office de gestion des sessions administrateur
- **`mount_admin_sessions (app, path, database, auth, audit = false)`**
  (`src/admin.vala`) :
  - Tout administrateur authentifié consulte et révoque **ses propres** sessions
    actives (isolation stricte inter-comptes, aucune permission spéciale
    requise, jamais de jeton ni de hash exposé) ;
  - Compatible avec `AdminAuth.with_executor` et le mode synchrone ;
  - `GET`/`HEAD` : affiche `SessionInfo.id`, création UTC, expiration UTC et
    badge « Session courante », avec `Cache-Control: no-store`,
    `X-Frame-Options: DENY` et échappement HTML complet ;
  - `POST` protégé par `same_origin` + jeton CSRF de la session courante :
    - `action=revoke` + `session_id=...` révoque une session précise du compte
      (en cas de révocation de la session courante, efface le cookie `vr_session`
      et redirige vers login ; sinon `303` vers `path`) ;
    - `action=revoke_others` appelle `AuthStore.revoke_other_sessions` et
      redirige `303` vers `path` ;
  - Journalisation `AdminAudit` opt-in (`audit = true`, `model = "vr_sessions"`,
    corrélation `X-Request-ID`) ;
  - Montée sur `/admin/sessions/` dans `examples/demo.vala` avec lien discret
    « Mes sessions » dans la barre de navigation de l’admin (`tests/core.vala`,
    `tests/authz_bulk.vala` sur SQLite et PostgreSQL).

### 2. Proxys inverses de confiance explicites (`TrustedProxies`)
- **`TrustedProxies`** (`src/trusted_proxies.vala`) :
  - Liste explicite d’adresses IP et de préfixes CIDR IPv4 et IPv6 (incluant
    les adresses IPv4-mappées `::ffff:...`), preset `TrustedProxies.loopback ()`
    (`127.0.0.0/8` et `::1/128`), méthodes `add`, `is_trusted`,
    `resolve_client_ip` (parcours droite-à-gauche de `X-Forwarded-For` jusqu’au
    premier saut non fiable) et `is_https` (ne fait confiance à
    `X-Forwarded-Proto: https` que si le pair TCP est de confiance) ;
  - Branchement strictement opt-in `TrustedProxies? trusted_proxies` sur
    `Application` (`uses_https`), `RateLimiter` (`client_key_for_message`) et
    `SecurityHeaders` (HSTS conditionnel) : comportement existant inchangé
    lorsque `trusted_proxies == null`, protection anti-usurpation d’IP et
    anti-forging HSTS/Secure lorsqu’il est configuré (`tests/core.vala`).

### 3. WebAssembly `.vr` automatique (`@if` enrichi) et `ValaReborn Pages 1.4.0`
- **`tools/pages.py`** et **`ValaReborn Pages 1.4.0`** (`editors/vscodium`) :
  - Extension de `scalar_condition` (seul et combiné avec `@state`, ainsi que
    `@state` pur) :
    - comparaisons de chaînes contre un littéral simple sûr
      (`@if priority == "express"`, `@if status != "brouillon"`) ;
    - comparaisons entières entre deux opérandes (`int`, `<state>.length` ou
      constante 32 bits : `@if packed < target`, `@if edits > items.length`) ;
    - combinaisons logiques plates `&&` ou `||` (avec refus explicite du
      mélange ambigu `&&` + `||` sans parenthèses) : ex.
      `@if packed > 0 && packed < target`, `@if priority == "express" || ready` ;
  - Préservation stricte de l’ABI texte `vr_text_validate` / `vr_text_view` /
    `vr_text_dispatch`, zéro import WASI, rétrocompatibilité des formats d’état
    (`valareborn-list:...`, `valareborn-fields:...`, `valareborn-state:...`),
    diagnostics stricts et **parité HTML octet pour octet** entre
    `InteractiveServer`, `InteractiveWebAssembly` et `InteractiveAuto` sur
    `/preparation-parite/` et `/liste-parite/` (`tests/keyed_lines.vala`,
    `tests/browser.cjs`, `tests/standalone_app.py`, `tests/vr_lsp.py`,
    `editors/vscodium`, VSIX testé avec et sans `VR_TEST_VLS=1`).

### 4. Fiabilité CI Ubuntu 24.04 (`libsoup 3.4.4` et multi-instance)
- **`src/testing.vala`** : enrichissement du diagnostic d’erreur HTTP exact
  dans `TestClient.connect_websocket`, déduplication de `Origin`, appel
  explicite à `ws_session.abort ()` et drainage `MainContext` à la fermeture ou
  sur échec pour éliminer les courses `libsoup 3.4.4`.
- **`tests/multi-instance.cjs`** : attente active de disponibilité des deux
  upstreams `app` et `app2` derrière Nginx/TLS avant d’ouvrir les visiteurs
  Chromium après `docker compose up`.

## Mise à niveau depuis 1.0.0 à 1.8.0

Aucune modification de code ni migration de schéma obligatoire n’est requise :
toutes les évolutions sont strictement additives et rétrocompatibles. Sur
Debian 13 (`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.9.0_$(dpkg --print-architecture).deb"
valareborn doctor
```

## Fichiers publiés (1.9.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.9.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.9.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.9.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.4.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
