# ValaReborn 1.0.0

Première version **stable** de ValaReborn : gel officiel de la surface publique
`valareborn.vapi` sous **SemVer 2.0.0**, consolidant les quatre modes de rendu
(`Static`, `InteractiveServer`, `InteractiveWebAssembly`, `InteractiveAuto`),
les composants déclaratifs `.vr`, l’ORM relationnel composable, les migrations
planifiables et réversibles, l’administration et les comptes, les tâches
différées durables, les médias privés, l’internationalisation, l’observabilité
corrélée et le durcissement multi-instance.

## Nouveautés majeures depuis la 0.15.0

### 1. Composants `.vr`, clés stables, cycle de vie asynchrone et `@bind`
- **Clés stables et réconciliation dynamique** (`src/render.vala`) :
  `Mount.key`, `Mount.keyed` (création paresseuse et mise à jour de paramètres
  sans remontage), `Component.get_children()` et validation stricte
  `RenderError.INVALID_KEY` (`/lignes/`).
- **Cycle de vie serveur synchrone et asynchrone** : `Component.on_mount()`,
  `Component.on_mount_async(GLib.Cancellable)` avec annulation automatique au
  démontage/fermeture, `Component.on_unmount()` et `Component.request_render()`
  asynchrone.
- **Liaison bidirectionnelle validée et syntaxe `.vr`** (`tools/pages.py`,
  `web/runtime.js`) : `@bind`, `@bind:input` et `@bind:after` sur `<input>`,
  `<textarea>` et `<select>` avec `FormData.memory()` et
  `FormSchema.validate_field()` (`/formulaire-interactif/`), blocs
  `@if`/`@else`/`@endif` (Server et WebAssembly booléen) et `@foreach` général.
- **Parité WebAssembly** : `/preparation-parite/` vérifie une sortie HTML
  identique octet pour octet entre `InteractiveServer`,
  `InteractiveWebAssembly` et `InteractiveAuto`.

### 2. ORM composable, migrations contrôlables, sauvegardes et autorisation
- **Constructeur de requêtes `Query`** (`src/database.vala`) :
  `Model.query()` immuable avec `Filter.not`, `Filter.compare_columns`,
  `Filter.between`, `Filter.ilike`, sous-requêtes contrôlées
  (`Filter.in_subquery`, `Filter.exists_subquery`), tri composé `SortOrder`,
  pagination (`page`, `count`, `first`, `exists`, `distinct`) et `HavingFilter`
  sur SQLite et PostgreSQL.
- **Plans de migration, retour arrière et sauvegardes** (`src/migration_plan.vala`,
  `tools/valareborn`) : prévisualisation SQL lecture seule
  (`Database.plan_migrations`, `Database.plan_rollback`,
  `valareborn makemigrations --plan`), dépendances vérifiées
  (`Migration.depends_on`, `Migration.order_by_dependencies`, `--depends-on`),
  retour arrière transactionnel (`Database.rollback_to`, `--reversible`) et
  sauvegardes (`DatabaseBackup.capture`/`restore` avec resynchronisation des
  séquences PostgreSQL, `Database.backup_sqlite`).
- **Autorisation transversale et actions groupées** (`src/authorization.vala`,
  `src/admin_policy.vala`, `src/admin.vala`) : `AccessPolicy` /
  `AccessPrincipal` partagés entre HTTP (`guard_route`, `can_access_record`),
  circuits privés (`add_authorized_private_circuit`), médias et administration
  (`for_admin`) ; actions groupées atomiques `AdminBulkAction` contrôlées par
  enregistrement et journalisées dans `AdminAudit`.

### 3. Tâches différées durables, médias privés et internationalisation
- **File durable `JobQueue`** (`src/jobs.vala`, table `vr_jobs`) :
  planification transactionnelle après commit, idempotence par clé
  `(kind, idempotency_key)`, verrouillage multi-workers
  (`FOR UPDATE SKIP LOCKED` sur PostgreSQL, `BEGIN IMMEDIATE` sur SQLite),
  backoff exponentiel borné, reprise automatique des baux expirés,
  dead-letter (`retry_dead`, `reap_expired`, `purge_completed`) et métriques
  Prometheus.
- **Stockage de médias sûr `MediaStore`** (`src/media.vala`, table `vr_media`) :
  `LocalMediaBackend` à clés opaques shardées et écriture atomique, contrôle
  de taille et de signatures MIME (`detect_mime`), zéro traversée de chemin,
  téléchargement/suppression gouvernés par `AccessPolicy` (`serve_download`,
  `remove_authorized`) et nettoyage des orphelins (`cleanup_orphans`).
- **Internationalisation (`I18n`)** (`src/i18n.vala`) : `MessageCatalog`
  (JSON/Vala, pluriels français/anglais et règles personnalisées),
  `Translator`, `I18n.locale_middleware` (`?lang=`, cookie `vr_lang`,
  `Accept-Language`) et formatage nombres/dates dans les routes et `.vr`
  (`/i18n/`).

### 4. Observabilité corrélée, durcissement multi-instance et gel API 1.0.0
- **Corrélation `X-Request-ID`, journaux structurés et Prometheus unifié**
  (`src/observability.vala`) : propagation de bout en bout sur HTTP
  (`HttpRequest.correlation_id`), circuits interactifs (`<id>:e<n>`),
  `DatabaseExecutor`, `AdminAudit` (`record`, `list(..., correlation_id)`) et
  `JobQueue` (`find_by_correlation`, reprise dans les tâches enchaînées) ;
  `StructuredLogger` (JSON-lines thread-safe) et `MetricsRegistry` /
  `Application.format_metrics` (`/_demo/metrics`).
- **Durcissement multi-instance et banc de charge** (`tests/multi_instance_hardening.py`,
  `tests/load_benchmark.py`, `tests/pilot_metrics.py`) : bascule après
  `SIGKILL` sur circuits privés SQL et circuits publics résumables Redis
  `/reprise/`, concurrence multi-workers `JobQueue`, reprise de baux expirés,
  saturation propre `503`/`Retry-After: 1` et `1011`, banc de charge
  reproductible sur SQLite 3.46.1 et PostgreSQL 17.12.
- **Gouvernance SemVer 2.0.0 et extension `ValaReborn Pages 1.0.0`** :
  surface `valareborn.vapi` auditée et gelée (voir `COMPATIBILITY.md`) ;
  extension VSCodium/VS Code `1.0.0` mise à jour pour la coloration, la
  complétion et les diagnostics de `@if`/`@else`/`@endif`, `@foreach` et
  `@bind`/`@bind:input`/`@bind:after`.

## Mise à niveau depuis 0.4 / 0.15.0 / 0.19.0

Avant toute mise à niveau en production, effectuez une sauvegarde vérifiée
(`db.backup_sqlite`, `pg_dump` ou `DatabaseBackup.capture`).

- **Démo ValaReborn** : la démo conserve figées les migrations 1 à 8 (telles
  que publiées en 0.4–0.15.0) et applique les migrations 9 (`vr_jobs`), 10
  (`vr_media`) et 11 (`AdminAudit.correlation_migration`) de façon
  transactionnelle et idempotente.
- **Applications existantes utilisant `vr_admin_audit` ou `vr_jobs`** : si la
  table a été créée avant la 0.20.0, ajoutez
  `AdminAudit.correlation_migration (n)` et/ou
  `JobQueue.correlation_migration (n)` à votre historique de migrations. Sur
  une base neuve, `AdminAudit.migration (n)` et `JobQueue.migration (n)`
  incluent déjà `correlation_id` et son index.
- **Audit VAPI 1.0.0** : les constructeurs sans paramètre qui créaient des
  instances non initialisées sur `Database`, `AccessPrincipal` et
  `SchemaColumn` ont été retirés ; utilisez les constructeurs nommés
  (`Database.sqlite`, `Database.postgres`, `AccessPrincipal.anonymous`,
  `SchemaColumn.text`, etc.). `Model.table_name` et `ManyToMany.table_name`
  sont exposés en lecture seule.

## Stabilité et fichiers de la version 1.0.0

À compter de **ValaReborn 1.0.0**, toute la surface publique déclarée dans
`valareborn.vapi` suit **SemVer 2.0.0** (à l’exception des circuits privés SQL
`add_private_circuit` / `respond_private_page`, encore marqués expérimentaux
dans `AUDIT.md` et `COMPATIBILITY.md`).

| Fichier | Usage |
| --- | --- |
| `valareborn_1.0.0_amd64.deb` | Installation sur Debian 13 amd64 |
| `valareborn-1.0.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-1.0.0.vsix` | Extension `.vr` pour VSCodium et VS Code |

## Préparation de la série `1.1.x` (branche `main`, non publiée)

Les évolutions suivantes sont disponibles dans le dépôt et prêtes pour la prochaine version mineure rétrocompatible (`1.1.0`) :

- **Support ARM64 (`aarch64`) natif** : suppression des hypothèses `amd64` codées en dur dans la CI (`ubuntu-24.04-arm`), `tools/validate-release.py --deb`, `tools/package-deb.sh` (avec `VR_BUILD_JOBS` et permissions `DEBIAN/` sûres), correction ABI `prctl` dans `tools/dev.py` et script de mesure dédié `tools/measure-platform.py` distinguant exécution native et émulation QEMU. Validé nativement sur ARM Neoverse-N1 / Debian 13 `arm64` (`valareborn_1.0.0_arm64.deb` en conteneur vierge sans sources, 16/16 tests dont Vim 9.1 et banc de charge mixte). *(Paquet binaire `arm64` prêt pour la prochaine publication `1.1.0`, non encore publié sur GitHub Releases.)*
- **Tests d’application en Vala (`ValaReborn.Testing`)** : ajout rétrocompatible de `Application.listen_ephemeral`, `stop`, `bound_port`, `local_url` et de l’espace `ValaReborn.Testing` (`TestServer`, `TestClient`, `TestResponse`, `TempSqliteDatabase`, `TestPostgresDatabase`) ; `valareborn new` génère désormais `tests/app_test.vala` exécutable directement via `meson test -C build`.
- **Intégration Vim et Neovim (`editors/vim/`)** : détection et coloration `.vala`/`.vr`, indentation, diagnostics `pages.py --check` et `meson compile` dans `quickfix`, support Neovim (`vim.lsp`) et Vim classique (`vim-lsp`, sans CoC ni Node.js), et mode léger sans LSP pour matériel modeste.
