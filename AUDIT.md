# Audit technique — version 1.0.0, décembre 2026

Comparaison des usages de [Django](https://docs.djangoproject.com/en/stable/)
et de [Blazor](https://learn.microsoft.com/aspnet/core/blazor/). Le statut
porte sur le cas indiqué : **testé** signifie disponible avec une régression
automatisée ; **partiel**, une partie du besoin ; **expérimental**, un contrat
susceptible de changer ; **absent**, aucune API intégrée identifiée.
Les tests fonctionnels ne valent pas revue de sécurité indépendante.
Voir [COMPATIBILITY.md](COMPATIBILITY.md) pour la matrice Debian 13, les
garanties explicites de reprise et la politique de stabilité SemVer 2.0.0.

| Référence et besoin | État | Périmètre vérifiable ou manque |
|---|---|---|
| Django : modèles, CRUD et relations | testé | SQLite/PostgreSQL, clés étrangères, projections et many-to-many (`tests/core.vala`). |
| Django : requêtes composables | testé | `Query` composable, `Filter.not`, `compare_columns`, `between`, `ilike`, sous-requêtes contrôlées (`in_subquery`, `exists_subquery`), tri composé `SortOrder`, pagination et `HavingFilter` sur SQLite et PostgreSQL (`tests/core.vala`). |
| Django : historique et génération de migrations | testé | Plans SQL en lecture seule (`plan_migrations`, `plan_rollback`, `valareborn makemigrations --plan`), dépendances vérifiées (`depends_on`, `order_by_dependencies`), retour arrière transactionnel (`rollback_to`, `--reversible`) et sauvegarde/restauration (`DatabaseBackup`, `backup_sqlite`) sur base peuplée SQLite/PostgreSQL (`tests/core.vala`, `tests/migration_proposals.py`). |
| Django : administration CRUD | testé | Modèles, formulaires, sessions, journal corrélé (`AdminAudit`) et périmètre par enregistrement (`tests/admin.py`, `tests/async_admin.py`, `tests/observability.vala`). |
| Django : personnalisation de l’admin | partiel | Actions groupées atomiques avec contrôle individuel par enregistrement et journal d’audit (`AdminBulkAction`, `AdminAudit.list`/`record`, `tests/authz_bulk.vala`), filtres et relations many-to-many ; édition de sous-formulaires en ligne hors périmètre 1.0. |
| Django : comptes et sessions | testé | Vérification, réinitialisation, révocation, isolation admin/public et CSRF (`tests/public_accounts.py`). |
| Django : autorisations applicatives | testé | Politique transversale `AccessPolicy` (`AccessPrincipal`, `guard_route`, `for_admin`, `add_authorized_private_circuit`, `can_access_record`) partagée entre HTTP, circuits privés, médias et administration (`tests/core.vala`, `tests/authz_bulk.vala`). |
| Django : formulaires | partiel | HTML, JSON et multipart (`tests/forms_http.vala`, `FormData.read_with_limit`) ; construction automatique de sous-formulaires imbriqués hors périmètre 1.0. |
| Django : cache et diffusion | testé | Cache Redis et groupes Channels entre processus (`tools/validate-release.py`). |
| Django : tâches différées | testé | File SQL durable (`JobQueue`, `vr_jobs`) : planification transactionnelle après commit, idempotence par clé, corrélation `X-Request-ID`, verrouillage concurrent `FOR UPDATE SKIP LOCKED` (PostgreSQL) / `BEGIN IMMEDIATE` (SQLite), reprise de baux expirés, backoff borné, dead-letter et métriques Prometheus (`tests/core.vala`, `tests/jobs_media_i18n.vala`, `tests/multi_instance_hardening.py`). |
| Django : médias | testé | Stockage local sûr (`MediaStore`, `LocalMediaBackend`, `vr_media`) : noms opaques shardés, vérification taille/signatures MIME, zéro traversée de chemin, politique d’accès partagée `AccessPolicy` (`serve_download`, `remove_authorized`), suppression atomique et nettoyage des orphelins (`tests/core.vala`, `tests/jobs_media_i18n.vala`). |
| Django : internationalisation | testé | Catalogues JSON/Vala (`MessageCatalog`, `Translator`, `I18n`), pluriels français/anglais et règles personnalisables, négociation `Accept-Language` et choix explicite (`locale_middleware`), formatage de nombres/dates dans les routes et composants `.vr` (`examples/localized_notice.vr`, `tests/core.vala`, `tests/jobs_media_i18n.vala`). |
| Blazor : modes et navigation | testé | Static, Server, WebAssembly, Auto, héritage, prérendu, navigation, export et PWA (`tests/core.vala`, `tests/browser.cjs`). |
| Blazor : paramètres et événements | testé | Constructeurs typés, signaux Vala, `request_render` et `Mount.keyed` avec mise à jour ciblée sans remontage (`tests/core.vala`, `tests/keyed_lines.vala`). |
| Blazor : liaison bidirectionnelle | testé | `@bind`, `@bind:input` et `@bind:after` sur `<input>`, `<textarea>` et `<select>` avec validation `FormSchema` (`validate_field`, `FormData.memory`), préservation du focus/curseur (`tests/core.vala`, `tests/async_binding.vala`, `tests/browser.cjs`). |
| Blazor : composition et cycle de vie | testé | Slots statiques, cycle de vie serveur synchrone (`on_mount`, `on_unmount`) et asynchrone (`on_mount_async` avec `Cancellable`), enfants dynamiques via `get_children()` et `request_render()` asynchrone (`tests/core.vala`, `tests/async_binding.vala`). |
| Blazor : conditions et listes | testé | Blocs `@if`/`@else`/`@endif` (Server et WebAssembly booléen), `@foreach` général et `@state`, réconciliation de sous-arbres par clés stables (`Mount.key` / `Mount.keyed`, `tests/core.vala`, `tests/keyed_lines.vala`, `tests/async_binding.vala`, `tests/browser.cjs`). |
| Blazor : parité WebAssembly | partiel | Sous-ensemble Vala portable, ABI texte et entier, parité HTML vérifiée octet pour octet sur `/preparation-parite/` (`tests/keyed_lines.vala`, `tests/standalone_app.py`). |
| Blazor : reprise publique | testé | Instantanés Redis, expiration, perte Redis (`503`) et perte brutale d’instance `SIGKILL` (`tests/multi-instance.cjs`, `tests/multi_instance_hardening.py`). |
| Blazor : reprise authentifiée | expérimental | Session vérifiée, transaction et révision SQL, bascule après `SIGKILL` entre processus (`tests/public_accounts.py`, `tests/accounts.cjs`, `tests/multi_instance_hardening.py`). Métriques de verrou, rendu et saturation vérifiées (`tests/pilot_metrics.py`, `tests/load_benchmark.py`). |
| Exploitation : sécurité | partiel | Origine, CSRF, requêtes paramétrées, cookies, contrôle à l’écriture, `AccessPolicy` transversale et limitation de débit applicative `RateLimiter` (mémoire bornée locale ou Redis atomique, `429` + `X-RateLimit-*`/`Retry-After`, `tests/core.vala`). Revue indépendante recommandée avant mise en production critique. |
| Exploitation : observabilité | testé | Corrélation `X-Request-ID` propagée de bout en bout (HTTP, circuits, `DatabaseExecutor`, `AdminAudit`, `JobQueue`), journaux JSON structurés (`StructuredLogger`) et export Prometheus unifié (`MetricsRegistry`, `Application.format_metrics`, `tests/core.vala`, `tests/observability.vala`). |
| Exploitation : charge et résilience | testé | Pool borné, contre-pression `503`/`1011`, routage Nginx, tests de défaillance multi-instance (`tests/multi_instance_hardening.py`) et banc de charge reproductible SQLite et PostgreSQL 17 (`tests/load_benchmark.py`). |
| Développement et distribution | testé | CLI, rechargement, extension VSCodium `1.0.0`, site, archive source, paquet Debian 13, matrice de compatibilité et politique SemVer 2.0.0 (`COMPATIBILITY.md`, `tools/validate-release.py`). |

## Jalons réalisés jusqu’à la 1.0.0

1. **0.15.0** : pilote à deux lignes (conflit, absence de rejeu, révocation, erreur SQL, changement de processus et formulaire de secours sur SQLite et PostgreSQL).
2. **0.16.0** : métriques Prometheus des circuits privés, clés stables (`Mount.key`, `Mount.keyed`), réconciliation dynamique (`get_children`), cycle de vie serveur (`on_mount`, `on_unmount`) et parité HTML Server/WebAssembly (`/lignes/`, `/preparation-parite/`).
3. **0.17.0** : initialisation asynchrone (`on_mount_async` avec `Cancellable`, `request_render()` asynchrone), liaison `@bind` validée par `FormSchema`, blocs `@if`/`@else`/`@endif` et `@foreach` général (`/formulaire-interactif/`).
4. **0.18.0** : ORM composable (`Query`, `SortOrder`, `HavingFilter`, sous-requêtes `IN`/`EXISTS`), plans de migration contrôlables (`plan_migrations`, `plan_rollback`, `rollback_to`, `depends_on`, `DatabaseBackup`, `backup_sqlite`), autorisation transversale `AccessPolicy` et actions groupées atomiques `AdminBulkAction` / `AdminAudit`.
5. **0.19.0** : tâches différées durables après commit (`JobQueue`), stockage de médias privés sûr (`MediaStore`, `LocalMediaBackend`) et internationalisation (`MessageCatalog`, `Translator`, `I18n`, `/i18n/`).
6. **0.20.0 (durcissement pré-1.0)** : corrélation observabilité HTTP / circuits / `DatabaseExecutor` / `AdminAudit` / `JobQueue`, journalisation structurée `StructuredLogger`, export Prometheus unifié `MetricsRegistry`, tests de défaillance multi-instance (`SIGKILL`, `FOR UPDATE SKIP LOCKED`, reprise de baux expirés, saturation `503`/`1011`), banc de charge reproductible SQLite/PostgreSQL 17, audit et nettoyage de `valareborn.vapi`, matrice de compatibilité et politique SemVer (`COMPATIBILITY.md`).
7. **1.0.0 (gel stable)** : gel officiel des API `valareborn.vapi` sous SemVer 2.0.0, continuité de mise à niveau de la démo depuis 0.4/0.15 (`AdminAudit.correlation_migration`), mise à jour de l’extension `ValaReborn Pages 1.0.0` (`@if`/`@else`/`@endif`, `@foreach`, `@bind`), notes consolidées et validation complète ; dégel et mise à jour du cours vidéo planifiés après publication du tag `v1.0.0`.
