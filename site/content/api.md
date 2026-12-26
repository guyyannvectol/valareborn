Tous ces types appartiennent à l’espace de noms `ValaReborn`. Le build Meson génère les signatures complètes dans `build/valareborn.vapi`, avec les types de retour et les erreurs déclarées.

## Application

| Membre | Rôle |
| --- | --- |
| `Application()` | Initialise le serveur, le runtime et la feuille de style par défaut. |
| `add_page(path, title, factory, mode = null, exportable = false)` | Enregistre une route exacte ; `PageFactory` est un délégué qui retourne un `Mount`. |
| `add_private_circuit(scope, db, executor, load)`, `add_authorized_private_circuit(scope, db, executor, policy, resource, view_action, event_action, load)`, `respond_private_page(message, title, root, scope)`, `format_private_circuit_metrics()` | Expérimental : reprise SQL pour compte vérifié. Autoriser la requête HTTP avant le rendu. `add_authorized_private_circuit` partage une `AccessPolicy` à la connexion et sur chaque événement. `format_private_circuit_metrics()` expose les compteurs et histogrammes Prometheus (transactions, rendu sous verrou, durée totale, conflits et rejets). |
| `enable_circuit_recovery(redis, deployment, ttl_seconds = 1800)`, `add_resumable_page(path, title, factory, mode = null)` | Active la [reprise Redis](/docs/deploiement/#activer-la-reprise-d-une-page-publique) par page publique. La fabrique doit reconstruire le même arbre, ses composants serveur sérialisent leur état en UTF-8 et leurs gestionnaires ne produisent aucun effet externe. |
| `add_asset(path, content_type, bytes)` | Enregistre des `GLib.Bytes` comme ressource servie et exportable. |
| `add_handler(path, handler)` | Enregistre une réponse HTTP, via `Soup.ServerCallback`. |
| `add_websocket(path, handler)` | Enregistre un `Soup.ServerWebsocketCallback` sur la même origine. |
| `add_channel(path, group)` | Branche un `ChannelGroup` à un point d’entrée WebSocket. |
| `listen(port, public_bind = false, public_origin = null)` | Écoute sur la boucle locale par défaut. `public_origin` permet de déclarer l’origine derrière le proxy. |
| `export_static(directory)` | Produit les pages et assets exportables. |
| `respond(message, status, type, body)` | Méthode statique de réponse textuelle HTTP. |
| `render_mode`, `enhanced_navigation`, `pwa` | Mode global (statique), navigation assistée (`true`) et PWA (désactivée par défaut). |
| `development_revision` | Active le comportement de révision et de cache propre au développement. |

## Rendu et événements

| Type | Membres |
| --- | --- |
| `Component` | `render() → string`, `dispatch(event_id) → bool`, `dispatch_payload(event_id, payload) → bool`, `get_render_mode() → RenderMode?`, `get_children() → Mount[]?`. Cycle de vie serveur : `on_mount()`, `on_mount_async(cancellable)`, `on_unmount()`. Propriétés virtuelles : `prerender`, `wasm_module`, `browser_state` et `browser_state_text`. |
| `Component` (reprise) | `save_circuit_state() → string?`, `restore_circuit_state(state) → bool`. |
| `Component.request_render()` | Demande la mise à jour de la vue pendant un événement serveur accepté ou de façon asynchrone sur un circuit actif. Les demandes répétées sont regroupées. |
| `Layout`, `Mount` | `Layout` est un wrapper statique à slots. `Mount(component, mode = null, prerender = null, children = null)` et `Mount.keyed(key, create, update = null, mode = null, prerender = null)` exposent `component`, `children`, `key`, `slot_name` et `dev_state_key`. |
| `RenderMode` | `STATIC`, `INTERACTIVE_SERVER`, `INTERACTIVE_WEBASSEMBLY`, `INTERACTIVE_AUTO`. |
| `RenderError` | `INCOMPATIBLE_MODE`, `MISSING_MODULE`, `SERVER_REQUIRED`, `INVALID_SLOT`, `INVALID_KEY`. |

Voir [composants](/docs/composants/), [rendu](/docs/rendu/) et [WebAssembly](/docs/webassembly/) pour les règles d’héritage et les contrats du runtime.

## Base de données

| Type | Membres |
| --- | --- |
| `Database` | `Database.sqlite(path)`, `Database.postgres(connection_string)`, `query(sql, values = {}) → GenericArray<Row>`, `transaction(work)`, `migrate(changes)`, `plan_migrations(changes)`, `plan_rollback(changes, target_version)`, `rollback_to(changes, target_version)`, `backup_sqlite(destination_path)`. |
| `Migration` | `Migration(version, sqlite, postgres = null)`, `Migration.schema(version, operations)`, `Migration.data(version, backfill)`, `Migration.change_column(version, table, previous, replacement)`, `with_name(label)`, `depends_on(versions)`, `with_rollback(...)`, `with_rollback_schema(operations)`, `with_rollback_data(rollback)`, `order_by_dependencies(changes)`. |
| `MigrationPlan`, `MigrationPlanStep`, `DatabaseBackup` | Prévisualisation SQL (`format_sql()`, `format_summary()`, `pending_steps()`) et sauvegarde/restauration logique portable (`DatabaseBackup.capture`, `DatabaseBackup.restore`) sur SQLite et PostgreSQL. |
| `SchemaOperation` | `create_table`, `create_many_to_many_table`, `add_nullable_*`, `add_required_*`, `rename_column`, `create_index`, `create_unique_index`, `drop_index`, `drop_column`, `drop_table`. |
| `Model` | `Model(table, label, TextField[] fields)` ou `Model.with_fields(table, label, Field[] fields)` ; `label`, `create_table(version)`, `get_fields()`, `get_columns()`, `query() → Query`. |
| `Query`, `SortOrder`, `HavingFilter` | Constructeur immuable (`filter`, `where`, `with_membership`, `select`, `order`, `order_by`, `limit`, `offset`, `page`, `distinct`, `list`, `first`, `count`, `exists`, `aggregate`) avec tri multi-colonnes et clauses `HAVING`. |
| `Model` (CRUD) | `list(db, limit = 100, offset = 0, filters = {})`, `list_where(db, filters = {}, limit = 100, offset = 0)`, `insert(db, values) → int64`, `update(db, id, values) → bool`, `remove(db, id) → bool`. |
| `Model` (relations) | `list_related(db, projection = {}, limit = 100, offset = 0, filters = {}, order_by = "id", descending = true)`, `list_related_where(db, projection = {}, limit = 100, offset = 0, filters = {}, order_by = "id", descending = true)`, `list_with_memberships_where(db, memberships, …) → GenericArray<Row>`. |
| `Field` | Base abstraite : `name`, `label`, `nullable`. Les sous-classes définissent `sql_type()` et `normalize_value(value)` et peuvent surcharger `constraints(sqlite)`. |
| `TextField` | `TextField(name, label, max_length = 200)` ; `max_length`. |
| `IntegerField`, `BooleanField` | Constructeurs `(name, label)`. |
| `ForeignKey` | `ForeignKey(name, label, target, nullable = false)` ; `target`. |
| `Filter` | `Filter(column, value)`, `Filter.compare(column, operator, value)`, `Filter.like(column, pattern)`, `Filter.not_like(column, pattern)`, `Filter.ilike(column, pattern)`, `Filter.between(column, lower, upper)`, `Filter.compare_columns(left, operator, right)`, `Filter.not(inner)`, `Filter.in_subquery(column, subquery, subquery_column = "id")`, `Filter.exists_subquery(subquery, outer_column, inner_column)`, `Filter.any(filters)`, `Filter.all(filters)`, `Filter.in_values(column, values)`. |
| `Aggregate` | `Aggregate(function, column = null)` ; utilisable dans `Model.aggregate_where(db, metrics, filters = {}, group_by = {})`. |
| `FilterOperator` | `EQUAL`, `NOT_EQUAL`, `LESS`, `LESS_OR_EQUAL`, `GREATER`, `GREATER_OR_EQUAL`, `LIKE`, `NOT_LIKE`. |
| `EqualFilter` | `EqualFilter(column, value)` ; raccourci d’égalité, sous-classe de `Filter`. |
| `Row` | `get(index) → string?` empruntée, `get_integer(index) → int64?`, `get_boolean(index) → bool?`. |
| `DatabaseError` | `CONNECTION`, `QUERY`, `MIGRATION`, `INVALID_MODEL`, `INVALID_VALUE`, `CONSTRAINT`. |

`get_fields` retourne les champs texte ; utilisez `get_columns` pour tous les types. Voir [données et migrations](/docs/donnees/).

## Administration et comptes

| Type ou fonction | Membres |
| --- | --- |
| `AdminAuth` | `AdminAuth(app, store, path)`, `AdminAuth.with_executor(...)`, `AdminAuth.session_token(message)`. |
| `mount_admin` | `mount_admin(app, path, database, model, auth)`, `mount_admin_with_relation(...)`, `mount_admin_with_relation_and_policy(...)` au niveau du namespace. |
| `mount_admin_with_policy`, `AdminModelPolicy`, `AdminBulkAction`, `AdminAudit` | Monter une administration avec des filtres par action, des actions groupées atomiques vérifiées par enregistrement (`add_bulk_action`, `AdminBulkAction.delete`) et le journal `AdminAudit` (`migration(version)`, `list(...)`). |
| `AccessPolicy`, `AccessPrincipal`, `PrincipalKind` | Politique d’autorisation transversale partagée entre routes HTTP (`guard_route`, `can_access_record`), circuits privés (`add_authorized_private_circuit`) et administration (`for_admin`). |
| `PublicAccountMailer` | `PublicAccountMailer(executable, sender)`, `send_verification(email, code)`, `send_reset(email, code)` en asynchrone. |
| `AuthStore` | `AuthStore(database)`, `migration(version)` (statique), `bootstrap_admin(username, password)`, `create_account(username, password)`, `set_permission(username, permission, granted)`. |
| `AuthStore` (sessions) | `SESSION_SECONDS`, `sign_in(username, password) → string?` (jeton), `find_session(token) → AccountSession?`, `sign_out(token)`. |
| `AccountSession` | `username`, `csrf_token`, `allows(permission)`. |
| `AuthError` | `INVALID_VALUE`, `CONFLICT`, `CRYPTO`. |

## Formulaires

| Type | Membres |
| --- | --- |
| `FormData` | `FormData.memory()`, `set_value(name, value)`, `read(message, out status)`, `read_with_encodings(message, allowed, out status)`, `lookup(name)`, `lookup_file(name)`, `get_names()`, `get_file_names()`. |
| `FormSchema` | `add_text(...)`, `add_integer(...)`, `add_boolean(...)`, `add_model_field(name, field)`, `validate_field(name, raw, out normalized)`, `bind(data)`. |
| `FormEncoding` | `URL_ENCODED`, `MULTIPART`, `JSON` (options combinables). |
| `FormFile` | `filename`, `content_type`, `bytes`. |

## Temps réel et cache

| Type | Membres |
| --- | --- |
| `ChannelGroup` | `ChannelGroup(name, redis = null)`, `close()`. |
| `RedisClient` | `RedisClient(host = "127.0.0.1", port = 6379)` ; méthodes async `cache_get(key, cancel = null)` et `cache_set(key, value, ttl_seconds, cancel = null)`. |

Voir [Channels et Redis](/docs/channels/) pour les limites et le cycle de vie du groupe.
