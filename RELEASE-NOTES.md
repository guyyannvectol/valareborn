# ValaReborn 1.6.0

Sixième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0` à `1.5.0`), regroupant la recherche plein texte
SQL portable (`FullTextIndex`, `Query.search`), l’export CSV sécurisé opt-in
dans l’administration (`AdminModelPolicy.enable_csv_export`) et
l’enrichissement du sous-ensemble WebAssembly `.vr` automatique (`string`,
`@bind` / `@bind:input` / `@bind:after`, `@onsubmit` et `@if champ != ""`).

## Nouveautés majeures de la 1.6.0

### 1. Recherche plein texte SQL portable (`SQLite` + `PostgreSQL`)
- **`ValaReborn.FullTextIndex`** (`src/search.vala`) et **`Query.search(index, terms)`** :
  - **SQLite** : table virtuelle `FTS5` (`content=<table>`, `content_rowid='id'`,
    `tokenize='unicode61 remove_diacritics 0'`) maintenue automatiquement par
    déclencheurs `INSERT` / `UPDATE` / `DELETE` (avec repli sûr paramétré si
    FTS5 est absent), requêtes paramétrées `MATCH` et tri par pertinence `rank`
    (`bm25`).
  - **PostgreSQL** : index d’expression `GIN` sur
    `to_tsvector('simple', coalesce(col, '') || ...)`, filtrage par
    `plainto_tsquery('simple', $1)` et tri par pertinence `ts_rank_cd`.
  - Migration additive réversible **`FullTextIndex.migration(version)`**
    (avec `rebuild(db)`), échappement strict **`FullTextIndex.sanitize_query(terms)`**
    sans erreur de syntaxe FTS5 ni injection SQL, et composition native avec
    `Filter`, pagination et `AccessPolicy` (`tests/core.vala`).

### 2. Export CSV sécurisé opt-in dans l’administration et build 100 % propre
- **`AdminModelPolicy.enable_csv_export(max_rows = 10000)`** et
  **`AdminModelPolicy.escape_csv_cell(value)`** (`src/admin.vala`,
  `src/admin_policy.vala`) :
  - Désactivé par défaut (`404`) ; lorsqu’activé, expose `GET <chemin>export.csv`
    et `GET <chemin>?export=csv` ainsi qu’un lien de téléchargement sur la page
    d’administration.
  - Contrôle strict de la session, de la permission `<table_name>.view`, des
    filtres actifs (`column`, `value`, `related_id`, `order`, `direction`) et
    du périmètre par enregistrement (`AdminModelPolicy` / `AccessPolicy`).
  - Encodage UTF-8 RFC 4180 (`CRLF`), en-têtes `Content-Disposition: attachment`,
    `Cache-Control: no-store` et `X-Content-Type-Options: nosniff`,
    neutralisation des injections de formules tableur (`=`, `+`, `-`, `@`,
    `\t`, `\r`), et journalisation `export_csv` dans `AdminAudit` corrélée par
    `X-Request-ID` (`tests/core.vala`, `tests/authz_bulk.vala`).
- Nettoyage du dernier avertissement `valac` dans les exemples
  (`examples/packing_order.vr`) : 0 avertissement `valac` sur `src/`,
  `examples/` et `tests/`.

### 3. Sous-ensemble WebAssembly `.vr` automatique enrichi
- **`tools/pages.py`** étend la compilation WebAssembly automatique sans
  `@state` (réutilisant l’ABI texte `vr_text_validate` / `vr_text_view` /
  `vr_text_dispatch`, zéro import WASI) :
  - Prise en charge des champs **`string`** (sérialisation canonique
    `valareborn-fields:...` préfixée par longueur en octets UTF-8) et des
    interpolations échappées `{{ texte }}`.
  - Conditions **`@if texte != ""`** / **`@if texte == ""`** en complément de
    `@if booléen` / `@if !booléen`.
  - Liaisons déclaratives **`@bind`**, **`@bind:input`**, **`@bind:after`** et
    **`@onsubmit`** avec diagnostics stricts pour tout type ou construct hors
    sous-ensemble portable.
  - Parité HTML octet pour octet vérifiée entre `InteractiveServer`,
    `InteractiveWebAssembly` et `InteractiveAuto` (`/preparation-parite/`,
    `tests/keyed_lines.vala`, `tests/standalone_app.py`, `tests/browser.cjs`,
    `tests/vr_lsp.py`, `editors/vscodium`).

## Mise à niveau depuis 1.0.0 à 1.5.0

Aucune modification de code ni migration de schéma obligatoire n’est requise :
toutes les évolutions sont strictement additives et rétrocompatibles. Sur
Debian 13 (`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.6.0_$(dpkg --print-architecture).deb"
valareborn doctor
```

## Fichiers publiés (1.6.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.6.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.6.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.6.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.1.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
