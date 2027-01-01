# ValaReborn 1.4.0

Quatrième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0` à `1.3.0`) : limitation de débit applicative
`RateLimiter` (mémoire bornée locale ou compteurs atomiques Redis) et
projection multi-fichiers vers `vala-language-server` dans `tools/vr-lsp.py`
pour la complétion, l’aller à la définition (`gd`) et le survol (`K`).

## Nouveautés majeures de la 1.4.0

### 1. Limitation de débit applicative (`ValaReborn.RateLimiter`)
- **`RateLimiter (max_requests, window_seconds, redis = null, key_prefix = "vr:ratelimit:")`** :
  - **Mode local** (mono-instance) : compteurs à fenêtre fixe en mémoire bornée
    (`max_entries`, éviction automatique des entrées expirées, protégé par `Mutex`).
  - **Mode Redis** (multi-instance) : incrémentation et expiration atomiques par
    script Lua `EVAL` sur `RedisClient`, avec politique configurable
    `fail_open` (`false` par défaut).
- **Middleware HTTP prêt à l’emploi (`limiter.middleware (scope, key_func)`)** :
  - Renseigne `X-RateLimit-Limit`, `X-RateLimit-Remaining` et `X-RateLimit-Reset`
    sur chaque requête et répond `429 Too Many Requests` + `Retry-After`
    (JSON si `Accept: application/json`, texte brut sinon).
  - Extraction d’identité par défaut sur `request.principal.identifier` si
    authentifié, sinon adresse IP distante (`trust_forwarded_for` opt-in derrière
    proxy de confiance), et journalisation structurée via `StructuredLogger`.
- Couvert par des tests locaux/HTTP (`tests/core.vala`) et un aller-retour
  Redis (`tools/validate-release.py`).

### 2. Complétion, `gd` et survol multi-fichiers dans `tools/vr-lsp.py`
- `VlsBridge` transmet désormais les fichiers compagnons du projet (`main.vala`,
  fichiers `.vala` et autres pages `pages/*.vr`, y compris tampons ouverts non
  enregistrés) à `vala-language-server` lors des requêtes de complétion,
  d’aller à la définition (`textDocument/definition`) et de survol
  (`textDocument/hover`), y compris pendant une saisie `.vr` encore incomplète.
- Les sauts `gd` vers une autre page `pages/*.vr` sont automatiquement remappés
  vers le fichier `.vr` d’origine et la ligne exacte dans `@code` ou `@component`.
- Couvert par `tests/vr_lsp.py` (`test_project_companion_sources_vls_completion_and_definition`).

### 3. Documentation actualisée
- Référence API (`site/content/api.md`), exemple middleware `RateLimiter`
  (`site/content/routage.md`), guide Vim/Neovim (`site/content/vim-neovim.md`,
  `editors/vim/README.md`), `AUDIT.md` et `ROADMAP.md`.

## Mise à niveau depuis 1.0.0, 1.1.0, 1.2.0 ou 1.3.0

Aucune modification de code ni migration de schéma n’est requise : toutes les
évolutions sont strictement additives et rétrocompatibles. Sur Debian 13
(`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.4.0_$(dpkg --print-architecture).deb"
```

## Fichiers publiés (1.4.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.4.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.4.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.4.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.0.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
