Tous ces types appartiennent à l’espace de noms `ValaReborn`. Le build Meson génère les signatures complètes dans `build/valareborn.vapi`, avec les types de retour et les erreurs déclarées.

## Groupes administratifs

Après migration, `new AuthStore.with_groups (db)` active la résolution
pour `AdminAuth` ou `AdminAuth.with_executor`. `mount_admin_groups (app,
"/admin/groups/", auth)` utilise leur base et leur exécuteur. `allows`
teste l’union des sources ; la politique par enregistrement s’applique ensuite.

`new AdminGroups (db, session_token)` vérifie la session administrative
superutilisateur à chaque appel. Conservez le jeton côté serveur.
`create (key, label)`, `rename (key, label, revision)`,
`delete_group (key, confirmation, revision)`,
`set_member (key, username, present, revision)` et
`set_permission (key, permission, granted, revision)` acceptent un dernier
argument `correlation_id` facultatif. Résultat `AdminGroupResult` :
`CHANGED`, `UNCHANGED`, `INVALID`, `CONFLICT` ou `FORBIDDEN`. Une erreur
SQL lève `DatabaseError`. Clé au format identifiant de compte, libellé de
1 à 128 octets, permission au format des droits directs. Révision initiale 1.
La confirmation doit être égale à la clé. Une clé supprimée reste réservée.
Une clé absente ou une révision périmée lors d’une modification donne
`CONFLICT`. Seul `CHANGED` avance la révision et produit une trace.

`list_groups ()` renvoie clé, libellé et révision ; `members (key)` et
`permissions (key)` donnent une colonne chacun. `sources (username)` renvoie
une ligne par couple permission/source : chaîne vide pour une source directe,
clé pour un groupe, permission `*` pour le superutilisateur. Ces lectures
acceptent `offset` en dernier argument (0 par défaut, 50 lignes maximum)
et lèvent `DatabaseError.INVALID_VALUE` si l’accès ou la pagination est invalide.

## Application

| Membre | Rôle |
| --- | --- |
| `Application()` | Initialise le serveur, le runtime et la feuille de style par défaut. |
| `add_page(path, title, factory, mode = null, exportable = false)` | Enregistre une route exacte ; `PageFactory` est un délégué qui retourne un `Mount`. |
| `add_private_circuit(scope, db, executor, load)`, `add_authorized_private_circuit(scope, db, executor, policy, resource, view_action, event_action, load)`, `respond_private_page(message, title, root, scope)`, `format_private_circuit_metrics()` | Reprise SQL stable pour compte vérifié. Autoriser la requête HTTP avant le rendu. `add_authorized_private_circuit` partage une `AccessPolicy` à la connexion et sur chaque événement. `format_private_circuit_metrics()` expose les compteurs et histogrammes Prometheus (transactions, rendu sous verrou, durée totale, conflits et rejets). |
| `enable_circuit_recovery(redis, deployment, ttl_seconds = 1800)`, `add_resumable_page(path, title, factory, mode = null)` | Active la [reprise Redis](/docs/deploiement/#activer-la-reprise-d-une-page-publique) par page publique. La fabrique doit reconstruire le même arbre, ses composants serveur sérialisent leur état en UTF-8 et leurs gestionnaires ne produisent aucun effet externe. |
| `add_asset(path, content_type, bytes)` | Enregistre des `GLib.Bytes` comme ressource servie et exportable. |
| `add_handler(path, handler)` | Enregistre une réponse HTTP, via `Soup.ServerCallback`. |
| `add_websocket(path, handler)` | Enregistre un `Soup.ServerWebsocketCallback` sur la même origine. |
| `add_channel(path, group)` | Branche un `ChannelGroup` à un point d’entrée WebSocket. |
| `listen(port, public_bind = false, public_origin = null)` | Écoute sur la boucle locale par défaut. `public_origin` permet de déclarer l’origine derrière le proxy. |
| `listen_ephemeral(public_origin = null) → uint`, `stop()`, `bound_port`, `local_url` | Écoute sur `127.0.0.1` avec un port éphémère attribué par le système, expose le port/URL réel et arrête proprement le serveur (circuits et tickets libérés). |
| `export_static(directory)` | Produit les pages et assets exportables. |
| `respond(message, status, type, body)`, `respond_bytes(message, status, type, body)` | Méthodes statiques de réponse textuelle ou binaire HTTP. |
| `render_mode`, `enhanced_navigation`, `pwa`, `default_language`, `logger`, `security_headers`, `trusted_proxies`, `accept_incoming_request_id` | Mode global (statique), navigation assistée (`true`), PWA (désactivée par défaut), langue par défaut du document (`"fr"`), journal structuré facultatif, en-têtes HTTP de sécurité (`SecurityHeaders`), proxys inverses de confiance explicites (`TrustedProxies`, opt-in pour `X-Forwarded-Proto` / cookies `Secure`) et acceptation d’un `X-Request-ID` entrant (`true`). |
| `enable_observability(logger = null, accept_incoming_request_id = true)`, `format_http_metrics()`, `format_metrics(executor = null, queue = null, db = null)` | Active la journalisation structurée et la corrélation `X-Request-ID` ; exporte les métriques HTTP/circuits ou l’ensemble Prometheus unifié. |
| `HttpRequest` | `message`, `principal`, `locale`, `correlation_id`, `param(name)`, `query_param(name)`, `respond(...)`, `respond_bytes(...)`. |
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
| `Model` | `Model(table, label, TextField[] fields)` ou `Model.with_fields(table, label, Field[] fields)` ; `table_name`, `label`, `create_table(version)`, `get_fields()`, `get_columns()`, `query() → Query`. |
| `Query`, `SortOrder`, `HavingFilter` | Constructeur immuable (`filter`, `where`, `search`, `with_membership`, `select`, `order`, `order_by`, `limit`, `offset`, `page`, `distinct`, `list`, `first`, `count`, `exists`, `aggregate`) avec tri multi-colonnes, recherche plein texte et clauses `HAVING`. |
| `FullTextIndex` | `FullTextIndex(model, name, columns)`, `model`, `name`, `get_columns()`, `migration(version)`, `rebuild(db)`, `search(db, terms, limit = 100, offset = 0, filters = {})`, `FullTextIndex.sanitize_query(terms)`. Recherche plein texte portable (SQLite FTS5 / PostgreSQL `to_tsvector` + `GIN`), composable avec `Query.search` et `AccessPolicy`. |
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
| `AdminAuth` | `AdminAuth(app, store, path)`, `AdminAuth.with_executor(...)`, `AdminAuth.session_token(message)`, `login_limiter`. |
| `mount_admin` | `mount_admin(app, path, database, model, auth)`, `mount_admin_with_relation(...)`, `mount_admin_with_relation_and_policy(...)`, `mount_admin_audit(app, path, database, auth, permission = "vr_admin_audit.view", enable_csv_export = false, csv_max_rows = 10000)`, `mount_admin_sessions(app, path, database, auth, audit = false)` au niveau du namespace. |
| `mount_admin_with_policy`, `AdminModelPolicy`, `AdminBulkAction`, `AdminAudit` | Monter une administration avec des filtres par action, des actions groupées atomiques vérifiées par enregistrement (`add_bulk_action`, `AdminBulkAction.delete`), la recherche plein texte opt-in (`enable_search(index)`, `search_index`), l’export CSV sécurisé opt-in (`enable_csv_export(max_rows = 10000)`, `csv_export`, `csv_max_rows`, `AdminModelPolicy.escape_csv_cell(value)`), la consultation back-office en lecture seule (`mount_admin_audit`) et le journal `AdminAudit` (`migration(version)`, `correlation_migration(version)`, `record(...)`, `list(..., correlation_id = null, action = null, since = null, until = null)`). Bornes inclusives en secondes Unix (`int64?`). |
| `AccessPolicy`, `AccessPrincipal`, `PrincipalKind` | Politique d’autorisation transversale partagée entre routes HTTP (`guard_route`, `can_access_record`), circuits privés (`add_authorized_private_circuit`) et administration (`for_admin`). |
| `PublicAccountStore`, `PublicAccountSession`, `PublicAccountHttp` | Comptes publics isolés de l’administration (`register`, `sign_in`, `find_session`, `lock_session`, `sign_out`, `list_sessions(email, current_token = null)`, `revoke_session(email, session_id)`, `revoke_other_sessions(current_token)`, vérification/réinitialisation), aides HTTP/CSRF (`private_response`, `form_token`, `read_form`, `session_token`, `set_session`) et limitation de débit opt-in (`PublicAccountHttp.check_rate_limit(message, limiter, action = "public-account")`). |
| `PublicAccountMailer` | `PublicAccountMailer(executable, sender)`, `send_verification(email, code)`, `send_reset(email, code)` en asynchrone. |
| `AuthStore` | `AuthStore(database)`, `migration(version)` (statique), `bootstrap_admin(username, password)`, `create_account(username, password)`, `set_permission(username, permission, granted)`. |
| `AuthStore` (sessions) | `SESSION_SECONDS`, `sign_in(username, password) → string?` (jeton), `find_session(token) → AccountSession?`, `sign_out(token)`, `list_sessions(username, current_token = null) → GenericArray<SessionInfo>`, `revoke_session(username, session_id) → bool`, `revoke_other_sessions(current_token) → int`. |
| `SessionInfo` | Métadonnées sûres d’une session active (`id`, `account`, `created_at`, `expires_at`, `is_current`) ; n’expose jamais le jeton porteur ni son empreinte stockée. |
| `AccountSession` | `username`, `csrf_token`, `allows(permission)`. |
| `PublicAccountStore` | `PublicAccountStore(database)`, `migration(version)` (statique), `register(email, password)`, `sign_in(email, password)`, `find_session(token)`, `sign_out(token)`, `issue_verification(session_token)`, `verify_email(session_token, code)`, `issue_reset(email)`, `reset_password(code, password)`. |
| `PublicAccountSession` | `email`, `email_verified`. |
| `PublicAccountHttp` | Méthodes statiques : `private_response(message)`, `form_token(app, message)`, `read_form(app, message)`, `session_token(message)`, `set_session(app, message, token)`. |
| `AuthError` | `INVALID_VALUE`, `CONFLICT`, `CRYPTO`. |

## Formulaires

| Type | Membres |
| --- | --- |
| `FormData` | `FormData.memory()`, `set_value(name, value)`, `read(message, out status)`, `read_with_encodings(message, allowed, out status)`, `read_with_limit(message, allowed, max_bytes, out status)`, `lookup(name)`, `lookup_file(name)`, `get_names()`, `get_file_names()`. |
| `FormSchema` | `add_text(...)`, `add_integer(...)`, `add_boolean(...)`, `add_model_field(name, field)`, `add_rule(rule)`, `validate_field(name, raw, out normalized)`, `bind(data)`. |
| `FormRule` | Délégué `(FormResult result)` évalué après la normalisation par champ pour les règles de validation croisée multi-champs. |
| `FormResult` | `raw(name)`, `value(name)`, `integer(name)`, `boolean(name)`, `field_error(name)`, `set_field_error(name, message)`, `form_error`, `add_form_error(message)`, `get_form_errors()`, `valid`. |
| `FormEncoding` | `URL_ENCODED`, `MULTIPART`, `JSON` (options combinables). |
| `FormFile` | `filename`, `content_type`, `bytes`. |

## Temps réel et cache

| Type | Membres |
| --- | --- |
| `ChannelGroup` | `ChannelGroup(name, redis = null)`, `close()`. |
| `RedisClient` | `RedisClient(host = "127.0.0.1", port = 6379)` ; méthodes async `cache_get(key, cancel = null)` et `cache_set(key, value, ttl_seconds, cancel = null)`. |

Voir [Channels et Redis](/docs/channels/) pour les limites et le cycle de vie du groupe.

## Tâches différées durables

| Type | Membres |
| --- | --- |
| `JobQueue` | `JobQueue(worker_id = "", base_backoff_seconds = 5, max_backoff_seconds = 300, lease_seconds = 60)`, `logger`, `migration(version)`, `correlation_migration(version)`, `enqueue(db, kind, payload, options = null, now = null)`, `register(kind, handler)`, `claim_next(db, now = null)`, `process_next(db, now = null)`, `drain(db, max_jobs = 100, now = null)`, `reap_expired(db, now = null)`, `start(db, executor, poll_interval_ms = 250)`, `stop()`, `find(db, id)`, `find_by_key(db, kind, key)`, `find_by_correlation(db, correlation_id, limit = 100)`, `list(db, status = null, kind = null, limit = 100, offset = 0)`, `retry_dead(db, id, now = null)`, `purge_completed(db, older_than_seconds, now = null)`, `compute_backoff(attempt, base_seconds = 5, max_seconds = 300)`, `format_metrics(db = null)`, `format_queue_metrics(db)`. |
| `JobRecord`, `JobOptions`, `JobStatus`, `JobError` | Instantané d’une tâche SQL (`id`, `kind`, `idempotency_key`, `payload`, `status`, `attempts`, `max_attempts`, `run_after`, `locked_by`, `locked_until`, `last_error`, `created_at`, `updated_at`, `completed_at`, `correlation_id`), options (`idempotency_key`, `max_attempts`, `delay_seconds`, `run_after`, `correlation_id`) et états `PENDING`, `RUNNING`, `SUCCEEDED`, `DEAD`. |

## Stockage de médias

| Type | Membres |
| --- | --- |
| `MediaStore` | `MediaStore(backend, max_bytes = DEFAULT_MAX_BYTES, allowed_mime_types = null)`, `migration(version)`, `model()`, `is_valid_storage_key(key)`, `sanitize_filename(raw, content_type)`, `detect_mime(data, declared_mime = null)`, `save(...)`, `save_upload(...)`, `find(db, id)`, `read_data(record)`, `list(...)`, `list_authorized(db, policy, principal, action = "view", limit = 100, offset = 0)`, `remove(db, id)`, `remove_authorized(db, policy, principal, id, action = "delete")`, `cleanup_orphans(db)`, `serve_download(request, db, policy, id, action = "download", attachment = true)`. |
| `MediaBackend`, `LocalMediaBackend`, `MediaRecord`, `MediaError` | Abstraction de stockage (`write_bytes`, `read_bytes`, `delete_key`, `list_keys`, `cleanup_temp_files`), stockage local sûr par clés opaques shardées (`LocalMediaBackend(root_directory)`), métadonnées `MediaRecord` et erreurs `MediaError`. |

## Internationalisation (i18n)

| Type | Membres |
| --- | --- |
| `MessageCatalog` | `MessageCatalog(default_locale = "fr")`, `add(locale, key, message)`, `add_plural(locale, key, singular, plural, zero = null)`, `add_plural_form(locale, key, form, message)`, `set_plural_rule(locale, selector)`, `load_json(locale, json_text)`, `load_json_file(locale, path)`, `locales()`, `negotiate(accept_language, explicit_locale = null)`, `translate(locale, key, args = {})`, `translate_plural(locale, key, count, args = {})`, `translator(locale = null)`, `for_request(request, explicit_locale = null)`. |
| `Translator` | `locale`, `t(key)`, `format(key, args)`, `n(key, count, args = {})`, `format_integer(value)`, `format_decimal(value, decimals = 2)`, `format_date(dt)`, `format_datetime(dt)`. |
| `I18n`, `PluralForm`, `I18nError` | `normalize_locale(raw)`, `base_language(locale)`, `negotiate(accept_language, supported, fallback, explicit_locale = null)`, `default_plural_form(locale, count)`, `format_integer(...)`, `format_decimal(...)`, `format_date(...)`, `format_datetime(...)`, `locale_middleware(catalog, query_param = "lang", cookie_name = "vr_lang")`. |

## Observabilité, corrélation et métriques

| Type | Membres |
| --- | --- |
| `Observability` | `REQUEST_ID_HEADER`, `is_valid_correlation_id(value)`, `generate_correlation_id()`, `resolve_correlation_id(message, accept_incoming = true)`, `correlation_id_for(message)`, `current_correlation_id()`, `set_current_correlation_id(correlation_id)`, `correlation_middleware(accept_incoming = true)`. |
| `StructuredLogger`, `LogLevel`, `LogSink` | `StructuredLogger(min_level = INFO, sink = null)`, `StructuredLogger.to_file(path, min_level = INFO)`, `min_level`, `log(level, component, event_name, fields = {}, correlation_id = null)`, `debug(...)`, `info(...)`, `warn(...)`, `error(...)`. Niveaux : `DEBUG`, `INFO`, `WARN`, `ERROR`. |
| `MetricsRegistry` | `MetricsRegistry(app)`, `set_executor(executor)`, `set_job_queue(queue, db = null)`, `add_rate_limiter(name, limiter)`, `format_prometheus() → string`. Réunit les métriques HTTP, circuits, circuits privés, `RateLimiter`, `DatabaseExecutor` et `JobQueue`. |
| `DatabaseExecutor` | `DatabaseExecutor(workers = DEFAULT_WORKERS, queue_capacity = DEFAULT_QUEUE_CAPACITY)`, `logger`, `close()`, `format_metrics()`. |

## Sécurité HTTP et limitation de débit

`TrustedProxies.parse(configuration)` accepte `loopback` ou une liste d’IP/CIDR
séparées par des virgules. Une valeur vide ou absente renvoie `null`.

Avant le démarrage, appelez `registry.add_rate_limiter ("login", limiter)`.
Les propriétés `limiter.allowed_total` et `limiter.rejected_total` comptent
chaque décision depuis la création du limiteur, même après `clear()` ou
`reset()`. Les séries `vr_rate_limit_decisions_total` portent les étiquettes
`scope` (ici `login`) et `decision` (`allowed` ou `rejected`). Les compteurs
restent locaux au processus même avec Redis. Réutiliser un nom remplace
l’inscription précédente.

| Type | Membres |
| --- | --- |
| `SecurityHeaders` | `SecurityHeaders()`, `SecurityHeaders.strict(allow_wasm = false, hsts_max_age_seconds = 31536000, trust_forwarded_proto = true)`, `SecurityHeaders.default_csp(allow_wasm = false)`, `content_type_options`, `frame_options`, `referrer_policy`, `permissions_policy`, `content_security_policy`, `hsts_max_age_seconds`, `hsts_include_subdomains`, `trust_forwarded_proto`, `trusted_proxies`, `apply(message)`, `middleware() → HttpMiddleware`. HSTS : HTTPS direct ou transmis. Sans liste explicite, `strict` accepte par défaut `X-Forwarded-Proto` de tout pair ; désactivez cette option en accès direct. Configurez la même liste sur les en-têtes, `Application` (cookie Secure) et `RateLimiter` (IP). Elle prime sur les options historiques, dont `trust_forwarded_for` désactivé par défaut. Réécrivez les en-têtes à la frontière de confiance. |
| `TrustedProxies` | `TrustedProxies(entries = {})`, `TrustedProxies.loopback()`, `add(cidr_or_ip)`, `is_trusted(remote_host) → bool`, `resolve_client_ip(message) → string`, `is_https(message) → bool`. Liste explicite d’adresses IP et préfixes CIDR IPv4/IPv6 de proxys inverses de confiance (opt-in sur `Application`, `RateLimiter` et `SecurityHeaders`) : remonte `X-Forwarded-For` de droite à gauche et ignore tout `X-Forwarded-*` forgé par un pair non fiable. |
| `CorsPolicy` | `CorsPolicy(allowed_origins, allowed_methods = ..., allowed_headers = ...)`, `allow_credentials`, `max_age_seconds`, `set_exposed_headers(header_names)`, `is_origin_allowed(origin)`, `middleware() → HttpMiddleware`. Gère les pré-vérifications `OPTIONS`, `Vary: Origin` et refuse le joker `*` avec `allow_credentials = true`. |
| `RateLimiter` | `RateLimiter(max_requests, window_seconds, redis = null, key_prefix = "vr:ratelimit:")`, `max_requests`, `window_seconds`, `key_prefix`, `max_entries`, `fail_open`, `trust_forwarded_for`, `trusted_proxies`, `logger`, `check(key) → RateLimitDecision`, `reset(key)`, `clear()`, `default_client_key(request)`, `middleware(scope = null, key_func = null) → HttpMiddleware`. Fonctionne en mémoire bornée (mono-instance) ou via compteurs atomiques Redis (multi-instance). |
| `RateLimitDecision` | `allowed`, `limit`, `remaining`, `retry_after_seconds`, `reset_after_seconds`. |
| `RateLimitKeyFunc` | Délégué `(HttpRequest request) → string` permettant de définir une clé de quota personnalisée. |

## Tests d’application (`ValaReborn.Testing`)

| Type | Membres |
| --- | --- |
| `TestServer` | `TestServer(app, public_origin = null)`, `app`, `port`, `url`, `running`, `client() → TestClient`, `stop()`. Démarre `Application` sur `127.0.0.1` avec un port éphémère et libère proprement ses ressources à l’arrêt. |
| `TestClient` | `TestClient(base_url)`, `TestClient.for_server(server)`, `base_url`, `follow_redirects`, `timeout_seconds`, `send_origin_header`, `set_header`, `remove_header`, `set_bearer_token`, `clear_headers`, `set_cookie`, `get_cookie`, `clear_cookies`, `request(...)`, `get`, `head`, `delete`, `post_raw`, `post_text`, `post_json`, `post_form`, `post_multipart`, `put_json`, `patch_json`, `connect_websocket(path, headers = {})`, `encode_form(fields)`, `build_multipart(...)`. Pilote le `MainContext` courant sans blocage avec `Soup.Server` ni `DatabaseExecutor`. |
| `TestMultipartFile` | `TestMultipartFile(field_name, filename, content_type, data)`, `TestMultipartFile.from_string(...)`. Pièce jointe pour les envois `multipart/form-data` (`TestClient.post_multipart`). |
| `TestWebSocket` | `closed`, `timeout_seconds`, `send_text(text)`, `receive_text(timeout_override = 0)`, `close(code = 1000, reason = null)`. Client WebSocket léger pour tester les circuits serveur interactifs et `ChannelGroup` en pur Vala. |
| `TestResponse` | `status`, `reason`, `raw_body`, `body`, `header(name)`, `header_values(name)`, `content_type()`, `location()`, `cookie(name)`, `is_success()`, `is_redirect()`, `contains(text)`, `is_valid_json()`, `json_string(member)`, `json_int(member)`, `json_bool(member)`, `json_is_null(member)`, `json_array_length(member = null)`, `json_array_string(index, member = null)`, `json_array_int(index, member = null)`, `json_array_bool(index, member = null)`. |
| `TempSqliteDatabase` | `TempSqliteDatabase(prefix = "vr-test-db")`, `database`, `path`, `directory`, `migrate(changes)`, `cleanup()`. Crée puis supprime automatiquement une base SQLite temporaire isolée. |
| `TestPostgresDatabase` | `TestPostgresDatabase.is_configured(env_var = "VR_TEST_POSTGRES")`, `from_environment(...)`, `TestPostgresDatabase(dsn, allow_remote = false)`, `database`, `schema_name`, `connection_string`, `migrate(changes)`, `cleanup()`. Refuse par défaut les hôtes distants ou noms de base de production et isole chaque test dans son propre schéma `vr_test_*`. |
| `TestError` | `INVALID_ARGUMENT`, `UNSAFE_DATABASE`, `TIMEOUT`, `INVALID_JSON`, `WEBSOCKET_CLOSED`. |

## Stabilité des API et politique de dépréciation (v1.0.0)

Dans **ValaReborn 1.0.0** et la série `1.x`, l’ensemble des signatures générées dans `valareborn.vapi` est gelé sous **SemVer 2.0.0** (y compris les circuits privés SQL, promus au statut stable en `1.7.0`). En série `1.x`, les évolutions sont rétrocompatibles et les migrations de tables système restent additives ; toute API remplacée est marquée `[Version (deprecated = true)]`, documentée dans les notes de version et maintenue jusqu’à `2.0.0` (au moins deux versions mineures et six mois). Les constructeurs sans paramètre non initialisés sur `Database`, `AccessPrincipal` et `SchemaColumn` ont été retirés avant le gel 1.0.0.
