# Audit technique — version 0.19.0, décembre 2026

Comparaison des usages de [Django](https://docs.djangoproject.com/en/stable/)
et de [Blazor](https://learn.microsoft.com/aspnet/core/blazor/). Le statut
porte sur le cas indiqué : **testé** signifie disponible avec une régression
automatisée ; **partiel**, une partie du besoin ; **expérimental**, un contrat
susceptible de changer ; **absent**, aucune API intégrée identifiée.
Les tests fonctionnels ne mesurent ni la capacité en production ni la sécurité
globale. Cet audit ne vaut pas revue de sécurité indépendante.

| Référence et besoin | État | Périmètre vérifiable ou manque |
|---|---|---|
| Django : modèles, CRUD et relations | testé | SQLite/PostgreSQL, clés étrangères, projections et many-to-many (`tests/core.vala`). |
| Django : requêtes composables | testé | `Query` composable, `Filter.not`, `compare_columns`, `between`, `ilike`, sous-requêtes contrôlées (`in_subquery`, `exists_subquery`), tri composé `SortOrder`, pagination et `HavingFilter` sur SQLite et PostgreSQL (`tests/core.vala`). |
| Django : historique et génération de migrations | testé | Plans SQL en lecture seule (`plan_migrations`, `plan_rollback`, `valareborn makemigrations --plan`), dépendances vérifiées (`depends_on`, `order_by_dependencies`), retour arrière transactionnel (`rollback_to`, `--reversible`) et sauvegarde/restauration (`DatabaseBackup`, `backup_sqlite`) sur base peuplée SQLite/PostgreSQL (`tests/core.vala`, `tests/migration_proposals.py`). |
| Django : administration CRUD | testé | Modèles, formulaires, sessions, journal et périmètre par enregistrement (`tests/admin.py`, `tests/async_admin.py`). |
| Django : personnalisation de l’admin | partiel | Actions groupées atomiques avec contrôle individuel par enregistrement et journal d’audit (`AdminBulkAction`, `AdminAudit.list`, `tests/authz_bulk.py`), filtres et relations many-to-many ; édition de sous-formulaires en ligne à compléter. |
| Django : comptes et sessions | testé | Vérification, réinitialisation, révocation, isolation admin/public et CSRF (`tests/public_accounts.py`). |
| Django : autorisations applicatives | testé | Politique transversale `AccessPolicy` (`AccessPrincipal`, `guard_route`, `for_admin`, `add_authorized_private_circuit`, `can_access_record`) partagée entre HTTP, circuits privés et administration (`tests/core.vala`, `tests/authz_bulk.py`). |
| Django : formulaires | partiel | HTML, JSON et multipart (`tests/forms.py`) ; construction de formulaires imbriqués à partir des modèles à compléter. |
| Django : cache et diffusion | testé | Cache Redis et groupes Channels entre processus (`tools/validate-release.py`). |
| Django : tâches différées | testé | File SQL durable (`JobQueue`, `vr_jobs`) : planification transactionnelle après commit, idempotence par clé, verrouillage `FOR UPDATE SKIP LOCKED` (PostgreSQL) / `BEGIN IMMEDIATE` (SQLite), reprises à backoff borné, dead-letter (`retry_dead`), exécution non bloquante et métriques Prometheus (`tests/core.vala`, `tests/jobs_media_i18n.py`). |
| Django : médias | testé | Stockage local sûr (`MediaStore`, `LocalMediaBackend`, `vr_media`) : noms opaques shardés, vérification taille/signatures MIME, zéro traversée de chemin, politique d’accès partagée `AccessPolicy` (`serve_download`, `remove_authorized`), suppression atomique et nettoyage des orphelins (`tests/core.vala`, `tests/jobs_media_i18n.py`). |
| Django : internationalisation | testé | Catalogues JSON/Vala (`MessageCatalog`, `Translator`, `I18n`), pluriels français/anglais et règles personnalisables, négociation `Accept-Language` et choix explicite (`locale_middleware`), formatage de nombres/dates dans les routes et composants `.vr` (`examples/localized_notice.vr`, `tests/core.vala`, `tests/jobs_media_i18n.py`). |
| Blazor : modes et navigation | testé | Static, Server, WebAssembly, Auto, héritage, prérendu, navigation, export et PWA (`tests/core.vala`, `tests/browser.cjs`). |
| Blazor : paramètres et événements | partiel | Constructeurs typés, signaux Vala, `request_render` et `Mount.keyed` avec mise à jour ciblée sans remontage (`tests/core.vala`, `tests/keyed_lines.py`). |
| Blazor : liaison bidirectionnelle | testé | `@bind`, `@bind:input` et `@bind:after` sur `<input>`, `<textarea>` et `<select>` avec validation `FormSchema` (`validate_field`, `FormData.memory`), préservation du focus/curseur (`tests/core.vala`, `tests/async_binding.py`, `tests/browser.cjs`). |
| Blazor : composition et cycle de vie | testé | Slots statiques, cycle de vie serveur synchrone (`on_mount`, `on_unmount`) et asynchrone (`on_mount_async` avec `Cancellable`), enfants dynamiques via `get_children()` et `request_render()` asynchrone (`tests/core.vala`, `tests/async_binding.py`). |
| Blazor : conditions et listes | testé | Blocs `@if`/`@else`/`@endif` (Server et WebAssembly booléen), `@foreach` général et `@state`, réconciliation de sous-arbres par clés stables (`Mount.key` / `Mount.keyed`, `tests/core.vala`, `tests/keyed_lines.py`, `tests/async_binding.py`, `tests/browser.cjs`). |
| Blazor : parité WebAssembly | partiel | Sous-ensemble Vala portable, ABI texte et entier, parité HTML vérifiée octet pour octet sur `/preparation-parite/` (`tests/keyed_lines.py`, `tests/standalone_app.py`). |
| Blazor : reprise publique | testé | Instantanés Redis, expiration et perte d’instance (`tests/multi-instance.cjs`), gestionnaires sans effet externe. |
| Blazor : reprise authentifiée | expérimental | Session vérifiée, transaction et révision SQL, reconnexion entre processus (`tests/public_accounts.py`, `tests/accounts.cjs`). Métriques de verrou, rendu et saturation vérifiées (`tests/pilot_metrics.py`). |
| Exploitation : sécurité | partiel | Origine, CSRF, requêtes paramétrées, cookies et contrôle à l’écriture. Limitation de débit déléguée ; revue indépendante à prévoir. |
| Exploitation : observabilité | partiel | Métriques Prometheus de file SQL, circuits privés (`format_private_circuit_metrics`) et journal admin ; manque une corrélation HTTP, événement et transaction. |
| Exploitation : charge | partiel | Pool borné, contre-pression, routage Nginx et mesure reproductible du pilote (`tests/pilot_metrics.py` : latence, verrou SQL, coût de rendu sous verrou et saturation). |
| Développement et distribution | partiel | CLI, rechargement, VSCodium, site, archive et Debian 13. Étendre les tests de compatibilité interversions et les exemples métier. |

## Jalons proposés, conditionnés aux résultats

1. **0.15** : pilote à deux lignes. Vérifier conflit, absence de rejeu, révocation,
   erreur SQL, changement de processus et formulaire de secours sur les deux bases.
2. **0.16 – 0.17** :
   - **0.16.0** : métriques Prometheus des circuits privés (`format_private_circuit_metrics`) et mesure reproductible du pilote sur SQLite et PostgreSQL (`tests/pilot_metrics.py` : latence p50/p95, durée de transaction SQL, coût de rendu sous verrou ~8–12 % et rejet `1011` en saturation) ; clés stables (`Mount.key`, `Mount.keyed`), réconciliation de sous-arbres dynamiques (`Component.get_children`, `children\n` dans `runtime.js`), cycle de vie serveur (`on_mount`, `on_unmount`) et parité HTML Server/WebAssembly vérifiée (`/lignes/`, `/preparation-parite/`).
   - **0.17.0** : initialisation asynchrone (`on_mount_async` avec `Cancellable`, `request_render()` asynchrone), liaison bidirectionnelle `@bind` / `@bind:input` / `@bind:after` avec validation `FormSchema` (`validate_field`, `FormData.memory`), blocs `@if`/`@else`/`@endif` (y compris booléens en WebAssembly) et `@foreach` général (`/formulaire-interactif/`, `tests/core.vala`, `tests/async_binding.py`, `tests/browser.cjs`).
3. **0.18.0** : ORM composable (`Query`, `SortOrder`, `HavingFilter`, comparaisons entre colonnes, `NOT`, `BETWEEN`, `ILIKE`, sous-requêtes `IN`/`EXISTS`), plans de migration contrôlables (`plan_migrations`, `plan_rollback`, `rollback_to`, `depends_on`, `DatabaseBackup`, `backup_sqlite`, CLI `--plan` / `--reversible` / `--depends-on`) éprouvés sur base peuplée SQLite et PostgreSQL, et politique d’autorisation transversale `AccessPolicy` partagée entre routes HTTP, circuits privés et administration avec actions groupées atomiques et journal `AdminAudit` (`tests/core.vala`, `tests/migration_proposals.py`, `tests/authz_bulk.py`).
4. **0.19.0** : tâches différées durables après commit (`JobQueue`, idempotence, `FOR UPDATE SKIP LOCKED` / SQLite atomique, backoff borné, dead-letter, métriques Prometheus), stockage de médias privés (`MediaStore`, `LocalMediaBackend`, vérification MIME/taille, `AccessPolicy`, suppression atomique et orphelins) et internationalisation (`MessageCatalog`, `Translator`, `I18n`, pluriels FR/EN, négociation et composant `.vr` interactif `/i18n/`) vérifiés sur SQLite et PostgreSQL (`tests/core.vala`, `tests/jobs_media_i18n.py`).
5. **0.20.0 / Avant 1.0** : corrélation observabilité HTTP/événement/SQL, documentation des dépendances facultatives, des sauvegardes et du diagnostic des pannes, matrice de compatibilité, mesures reproductibles de charge et garanties de reprise, tests de défaillance multi-instance, politique de dépréciation et gel des API v1.0.0 après installation depuis zéro et mise à niveau sans perte.
