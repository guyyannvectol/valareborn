# ValaReborn 1.7.0

Septième version mineure de la série stable `1.x` (strictement rétrocompatible
**SemVer 2.0.0** avec `1.0.0` à `1.6.0`), regroupant l’intégration de la
recherche plein texte `FullTextIndex` dans l’administration, la validation
croisée multi-champs dans `FormSchema`, la combinaison `@state` + champs
scalaires en WebAssembly `.vr` automatique (`ValaReborn Pages 1.2.0`) ainsi que
le durcissement et la promotion au statut **stable** des circuits privés SQL.

## Nouveautés majeures de la 1.7.0

### 1. Recherche plein texte `FullTextIndex` dans l’administration
- **`AdminModelPolicy.enable_search(FullTextIndex index)`** et propriété
  `search_index` (`src/admin_policy.vala`, `src/admin.vala`) :
  - Opt-in par modèle monté avec vérification de correspondance entre
    `index.model` et le modèle administré.
  - Ajoute un champ `<input type="search" name="q">` au formulaire de filtre de
    l’administration, combiné avec les filtres actifs (`column`, `value`,
    `related_id`), le périmètre par enregistrement (`AdminModelPolicy` /
    `AccessPolicy`), la pagination (`offset`) et l’export CSV
    (`export.csv?q=...` et `?export=csv&q=...`).
  - Classe par défaut par pertinence (`rank` SQLite FTS5 / `ts_rank_cd`
    PostgreSQL) lorsque `q` est non vide et qu’aucun tri explicite n’est
    demandé, tout en permettant le tri par `order`/`direction`.
  - Protection complète contre les erreurs FTS5 (`"`, `*`, `-`, `:`, `OR`,
    parenthèses), zéro injection SQL et respect strict de `<table_name>.view`.
  - Activée sur `/admin/taches-politique/` dans `examples/demo.vala` (migration
    additive `12`) et couverte sur SQLite + PostgreSQL (`tests/core.vala`,
    `tests/authz_bulk.vala`).

### 2. Validation croisée multi-champs dans `FormSchema`
- **`FormRule`** (délégué `(FormResult result)`), **`FormSchema.add_rule(rule)`**,
  **`FormResult.add_form_error(message)`** et **`FormResult.get_form_errors()`**
  (`src/forms.vala`) :
  - Évalue les règles de validation croisée dans l’ordre d’inscription après la
    normalisation par champ, avec erreurs ciblées (`set_field_error`) ou
    globales multiples (`add_form_error`, rétrocompatible avec `form_error`).
  - Comportement strictement identique pour `FormEncoding.URL_ENCODED`, `JSON`,
    `MULTIPART` et `FormData.memory()` (`@bind`), utilisé dans
    `examples/form_demo.vala` et `examples/interactive_form.vr`
    (`tests/core.vala`, `tests/forms_http.vala`, `tests/async_binding.vala`).

### 3. Combinaison `@state` + champs scalaires en WebAssembly `.vr` automatique
- **`tools/pages.py`** et **`ValaReborn Pages 1.2.0`** (`editors/vscodium`) :
  - Autorise la combinaison de `@state <collection> <version>` avec des champs
    scalaires (`int`, `bool`, `string`), `@bind` / `@bind:input` /
    `@bind:after`, `@onclick`, `@onsubmit`, prédicats `@if` et
    `{{ collection.length.to_string () }}` sur la même ABI texte
    `vr_text_validate` / `vr_text_view` / `vr_text_dispatch` et zéro import WASI.
  - Préserve le format `valareborn-list:<version>\n` pour les composants
    `@state` sans champ scalaire supplémentaire, et utilise un format canonique
    versionné `valareborn-state:<version>:<champs>:...` dès que des scalaires
    sont présents.
  - Diagnostics stricts pour tout construct hors sous-ensemble portable et
    parité HTML octet pour octet vérifiée sur `/liste-parite/`
    (`examples/filtered_list_parity.vr`, `tests/keyed_lines.vala`,
    `tests/standalone_app.py`, `tests/vr_lsp.py`, `editors/vscodium`).

### 4. Durcissement et stabilisation des circuits privés SQL
- **`src/private_circuits.vala`** et **`src/application.vala`** :
  - Comparaison en temps constant du défi à usage unique et journalisation
    corrélée des événements périmés ou mal formés (`1008`).
  - Gestion propre de la course optimiste pendant `view.save()` : si une
    transaction concurrente a avancé la révision entre `load` et `save`, le
    circuit renvoie un signal `conflict` avec la vue SQL rafraîchie au lieu de
    fermer en `1011`, tout en conservant `1011` pour les erreurs de contrainte
    métier non liées à la révision.
  - Comptabilisation des rejets de saturation de circuits dans
    `vr_private_rejected_total`, propagation `X-Request-ID` (`<id>:e<n>`) et
    couverture complète SQLite + PostgreSQL (`tests/core.vala`,
    `tests/public_accounts.py`, `tests/pilot_metrics.py`,
    `tests/multi_instance_hardening.py`, `tests/accounts.cjs`).
  - Promotion officielle de `add_private_circuit`,
    `add_authorized_private_circuit` et `respond_private_page` au statut
    **stable / testé** dans `AUDIT.md`, `COMPATIBILITY.md`, `ROADMAP.md` et
    `site/content/api.md` (l’intégralité de `valareborn.vapi` est désormais
    stable sous SemVer 2.0.0).

## Mise à niveau depuis 1.0.0 à 1.6.0

Aucune modification de code ni migration de schéma obligatoire n’est requise :
toutes les évolutions sont strictement additives et rétrocompatibles. Sur
Debian 13 (`amd64` ou `arm64`) :

```sh
sudo apt update
sudo apt install "./valareborn_1.7.0_$(dpkg --print-architecture).deb"
valareborn doctor
```

## Fichiers publiés (1.7.0)

| Fichier | Usage |
| --- | --- |
| `valareborn_1.7.0_amd64.deb` | Installation sur Debian 13 `amd64` |
| `valareborn_1.7.0_arm64.deb` | Installation sur Debian 13 `arm64` (`aarch64`) |
| `valareborn-1.7.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.2.0.vsix` | Extension `.vr` pour VSCodium et VS Code |
