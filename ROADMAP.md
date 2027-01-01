# Feuille de route ValaReborn

## Décisions proposées au 1er janvier 2027

Dernière version vérifiée : **[1.10.0](https://github.com/guyyannvectol/valareborn/releases/tag/v1.10.0)**,
`aba191f`, Pages 1.5.0. Les résultats et leurs limites sont dans
[AUDIT.md](AUDIT.md) ; les écarts et l’arbitrage par domaine dans
[la comparaison](AUDIT-DJANGO-BLAZOR.md). Les numéros suivants sont
conditionnels. Aucun calendrier de publication n’est engagé.

### 1.10.x — Fiabiliser avant extension (P0/P1, faible à moyenne)

1. Corriger la valeur du compteur HTTP (`src/observability.vala`), vérifier
   les deltas exacts dans `tests/observability.vala` et `tests/core.vala`.
   Exiger zéro diagnostic de format sur ce chemin en compilation propre.
2. Documenter les options de confiance des proxys et la configuration TLS
   (`site/content/api.md`, `site/content/deploiement.md`), tester les
   configurations avec et sans liste explicite. Clarifier dans `README.md`
   le statut des circuits privés et les capacités Wasm de la 1.10.
3. Selon résultats, isoler les corrections de durée de vie ou de blocage
   démontrées par les [tests proposés](TECHNICAL-DEBT.md). Séparer les
   réorganisations internes des corrections urgentes.

Régression sur les deux moteurs, métriques concurrentes et deux architectures
natives ; comparer la VAPI avant/après, aucune différence de signature.
Aucun ajout de syntaxe, commande, dépendance publique ni migration. Mise à
niveau par recompilation et redéploiement ; réinitialiser les alertes et
repères historiques du compteur. Ne pas modifier implicitement les valeurs
par défaut des applications existantes.

### 1.11.0 — Droits d’équipe dans l’administration (P1, élevée)

Regrouper gestion des groupes, droits effectifs explicables, révocation,
interface protégée et audit atomique. Condition : pilote nécessitant plusieurs
utilisateurs par fonction et correction P0 validée. [Plan détaillé](NEXT-MILESTONE.md)
pour API, fichiers, limites, migration et seuils. Une seule mineure pour le
parcours complet. Aucun couplage aux identités publiques.

### 1.12.0 éventuelle — Saisie de plusieurs lignes (P1, élevée)

Valider d’abord un bon de commande accessible avec les outils actuels. Si le
besoin se répète, proposer une collection bornée de `FormSchema` avec clés
stables, erreurs par ligne et règles globales, puis un seul niveau d’édition
en ligne facultative dans l’admin. L’ancienne exclusion des inlines de toute
la série 1.x devient une hypothèse à réexaminer avec ce pilote.

- `src/forms.vala`, `src/admin.vala`, `src/admin_policy.vala`,
  `src/authorization.vala`, `examples/interactive_form.vr` ; API candidates
  `FormSet`, `FormSetResult`, montage dédié. Dépend des règles de portée et
  du contrôle de concurrence ; aucun besoin d’imposer les groupes.
- `tests/forms_http.vala`, `tests/authz_bulk.vala`, `tests/browser.cjs` :
  0, 1, 50 lignes et rejet avant écriture de la 51e pour une limite de 50 ;
  clés dupliquées, parent incorrect, retrait de droit, ligne invalide,
  conflit 409, échec en milieu de lot : zéro écriture partielle sur les deux
  moteurs. Même résultat au clavier et sans JS ; garder valeurs et erreurs.
- Opt-in sur relations existantes, aucun schéma système imposé. Risques :
  requêtes par ligne, coût HTML, mauvais rattachement. Mesurer requêtes,
  p95 et RSS à 1 et 50 lignes. Exclure récursion, éditeur générique de graphe,
  synchronisation hors ligne et génération Wasm automatique des formsets.

### Après ces pilotes — Composition et portabilité (P2, élevée)

Sans réserver de 1.13, choisir une seule tranche après retour d’usage :
layouts `.vr` imbriqués et capture locale d’erreurs, ou extension portable
bornée d’un type de donnée. D’abord partager la représentation interne des
expressions (`tools/pages.py`, `tools/vr-lsp.py`), ensuite mesurer sur
`src/render.vala`, `web/runtime.js`, `tests/keyed_lines.vala`,
`tests/browser.cjs` et les tests des deux éditeurs. API éventuelle de
composition ou directive additive seulement après prototype. Exiger zéro
import Wasm, relecture des anciens états, parité octet par octet sur les
parcours communs, rejet documenté des cas incompatibles, pas de changement
d’hôte en cours de montage ni d’outil Wasm en SSR. Risque : dérive entre
éditeurs et hôtes. Conserver les anciens chemins ; exclure portage GLib,
conteneur de services complet et streaming généralisé.

**2.0.0 : aucun besoin établi.** Suppression d’un symbole, changement de
résolution des modes, format d’état illisible ou nouvelle sémantique des
permissions existantes exigeraient une analyse de rupture et la procédure
de [dépréciation](COMPATIBILITY.md). Préférer un lecteur compatible et des
options explicites. Le cours vidéo est un chantier éditorial à réévaluer
sur la version publiée au moment du tournage.

## Archives — lire chaque section à la date du jalon

Les limites ci-dessous décrivent les versions citées. Le pilote 0.15 a été
réalisé ; la reprise privée est stable depuis 1.7. Les restrictions de
requêtes de 0.11 ont évolué dès 0.18.

## État dans la 0.14.0

- Socle disponible : rendu statique, serveur interactif, WebAssembly et Auto ;
  pages `.vr`, routage HTTP, formulaires serveur, export statique et PWA.
- Données : SQLite et PostgreSQL, CRUD, clés étrangères, relations imbriquées,
  many-to-many, filtres combinés par `AND` et migrations versionnées,
  dont les suppressions explicites de tables, colonnes et index.
- Administration : comptes, sessions, permissions par modèle, CSRF et travail
  SQL hors de la boucle serveur.
- Comptes publics : inscription, vérification d’adresse, sessions séparées
  de l’administration et réinitialisation du mot de passe. L’application
  choisit comment remettre les codes.
- Temps réel : Channels, Redis Pub/Sub, cache Redis et routage multi-instance.
- Distribution : paquet Debian, archive source, extension VSCodium et CI de
  validation.

### Ajouts de la 0.14.0

- Filtres `OR` et `IN`, agrégations et transactions.
- Layouts statiques à slots, permissions par enregistrement et journal des
  mutations de l’admin.
- Reprise Redis des circuits serveur pour les pages publiques qui l’activent.
- Formulaires JSON et multipart, relais e-mail optionnel, migrations de
  données, changements explicites de colonnes et d’unicité, champs `bool`
  dans les composants WebAssembly.

## Pilote proposé pour la 0.15.0 : préparation de commande

Avec la CLI de cette branche et les dépendances WebAssembly, remplacez
`pages/home.vr` d’un projet neuf par [preparation.vr](examples/preparation.vr).
Lancez `valareborn run`. Sur l’accueil, emballez quatre fois : le total
reste à trois et la commande est prête. Retirez un carnet : elle repasse
en cours. L’état est local au composant et disparaît au rechargement.
Le libellé utilise `{{ ready ? "Prête" : "En cours" }}` : un champ `bool`
et deux textes littéraux sans séquences d’échappement. Le rendu échappe
les caractères HTML sur les deux hôtes.

| Besoin du pilote | Base disponible | Critère pour la suite |
| --- | --- | --- |
| Composants comme dans Blazor | `Mount`, slots de `Layout` statique, modes serveur, WebAssembly et Auto | Réutiliser la ligne pour deux articles de quantités différentes et remonter le total au parent. |
| Données et droits comme dans Django | ORM, transactions, comptes publics et permissions de l’admin | Enregistrer une commande côté serveur, contrôler son propriétaire et refuser une mise à jour concurrente obsolète sur SQLite et PostgreSQL. |
| Reprise en production | Reconnexion Redis des pages publiques sans effets externes | Après coupure, relire la commande enregistrée avec une session valide ; vérifier aussi la déconnexion et l’absence de double écriture. |

### Essais sur la branche de développement

- Dans la démo, `/preparation/` monte deux instances de
  [PackingLine](examples/packing_line.vr). Leur constructeur reçoit le nom
  et la quantité. Le signal `quantity_changed` appelle `update_total` dans
  [PackingOrder](examples/packing_order.vr). Pendant un événement serveur,
  `request_render()` ajoute la vue du parent aux réponses si l’événement
  est accepté. Les demandes répétées sont regroupées. Hors de ce traitement
  synchrone, l’appel est sans effet. La commande de démonstration est en mémoire.
- L’[espace privé](examples/accounts/README.md) réutilise ces composants,
  recharge la commande dans une transaction et confirme la vue après commit.
  La reprise privée expérimentale dépend de SQL. La session est contrôlée à
  chaque action et reconnexion. Un conflit exige un nouveau clic ou, pour
  le formulaire de secours, une nouvelle soumission après HTTP 409.

Voir l’[audit Django et Blazor](AUDIT.md) pour les écarts et critères
proposés jusqu’à la 1.0.

## Ajouts de la 0.16.0 : clés stables, cycle de vie et mesures du pilote

- **Mesure du pilote privé** : `Application.format_private_circuit_metrics()`
  expose en format Prometheus les compteurs (`connects`, `events`, `conflicts`,
  `rejected`) et histogrammes (transaction SQL, rendu sous verrou et durée
  totale). `tests/pilot_metrics.py` valide la latence séquentielle, la part du
  rendu sous verrou SQL (~12 % sur SQLite, ~8 % sur PostgreSQL) et le rejet
  propre (`1011`) en saturation de l’exécuteur sur les deux bases.
- **Clés stables et réconciliation dynamique** : `Mount.key`, `Mount.keyed`
  (création paresseuse et mise à jour de paramètres sans remontage) et
  `Component.get_children()` permettent d’insérer, permuter et retirer des
  lignes serveur sans transférer l’état ni détruire les nœuds DOM existants
  (`/lignes/`, `tests/core.vala`, `tests/keyed_lines.py`, `tests/browser.cjs`).
- **Cycle de vie serveur** : `Component.on_mount()` et `Component.on_unmount()`
  sont appelés de façon symétrique au montage, à la suppression lors d’une
  réconciliation et à la fermeture ou expiration d’un circuit.
- **Parité Server / WebAssembly / Auto** : `/preparation-parite/` monte le même
  composant `.vr` (`examples/preparation_parity.vr`) sur les trois hôtes et
  vérifie une sortie HTML identique à chaque transition (`tests/keyed_lines.py`,
  `tests/browser.cjs`).

## Ajouts de la 0.17.0 : initialisation asynchrone, `@bind` validé et syntaxe `.vr`

- **Initialisation asynchrone** : `Component.on_mount_async(Cancellable)` et
  `Component.request_render()` asynchrone permettent de charger des données
  après attachement du circuit WebSocket et d’annuler proprement les tâches
  en cours à la fermeture ou au démontage (`tests/core.vala`,
  `tests/async_binding.py`).
- **Liaison bidirectionnelle avec validation** : `@bind`, `@bind:input` et
  `@bind:after` sur `<input>`, `<textarea>` et `<select>`, adossés à
  `FormData.memory()` et `FormSchema.validate_field()` avec préservation du
  focus et du curseur (`/formulaire-interactif/`, `tests/async_binding.py`,
  `tests/browser.cjs`).
- **Extension maîtrisée de `.vr`** : blocs `@if`/`@else`/`@endif` (Server et
  WebAssembly booléen sur `/preparation-parite/`) et `@foreach` général hors
  `@state`, avec diagnostics stricts et reprise en complétion dans l’éditeur
  (`editors/vscodium/test/test_pages.py`).

## Ajouts de la 0.18.0 : ORM composable, plans de migration et autorisation transversale

- **ORM composable** : constructeur immuable `Query` (`Model.query()`), filtres
  avancés (`Filter.not`, `Filter.compare_columns`, `Filter.between`,
  `Filter.ilike`), sous-requêtes contrôlées (`Filter.in_subquery`,
  `Filter.exists_subquery`), tri composé multi-colonnes (`SortOrder`),
  pagination (`page`, `count`, `first`, `exists`, `distinct`) et agrégats avec
  `HavingFilter` sur SQLite et PostgreSQL (`tests/core.vala`).
- **Plans de migration contrôlables et sauvegarde/restauration** :
  prévisualisation SQL en lecture seule (`Database.plan_migrations`,
  `Database.plan_rollback`, `MigrationPlan.format_sql()` / `format_summary()`),
  dépendances explicites vérifiées (`Migration.depends_on`,
  `Migration.order_by_dependencies`), retour arrière atomique
  (`Database.rollback_to`), sauvegarde/restauration (`DatabaseBackup.capture` /
  `restore` avec synchronisation des séquences PostgreSQL, `Database.backup_sqlite`),
  et options CLI `valareborn makemigrations --plan`, `--reversible` et
  `--depends-on` (`tests/core.vala`, `tests/migration_proposals.py`).
- **Autorisation transversale et actions groupées** : `AccessPolicy` et
  `AccessPrincipal` partagent les règles d’accès entre routes HTTP
  (`guard_route`), circuits privés (`Application.add_authorized_private_circuit`)
  et administration (`for_admin`). `AdminBulkAction` ajoute des actions groupées
  atomiques avec contrôle individuel par enregistrement et journalisation dans
  `AdminAudit` (`tests/core.vala`, `tests/authz_bulk.vala`).

## Ajouts de la 0.19.0 : tâches différées durables, stockage de médias et internationalisation

- **Tâches différées durables après commit** : `JobQueue` (`vr_jobs`,
  `JobQueue.migration`) planifie dans la même transaction que la donnée métier,
  déduplique par clé d’idempotence (`(kind, idempotency_key)`), verrouille les
  tâches entre travailleurs (`FOR UPDATE SKIP LOCKED` sur PostgreSQL,
  `BEGIN IMMEDIATE` sur SQLite), applique un backoff exponentiel borné, suit
  les échecs en dead-letter (`retry_dead`, `reap_expired`, `purge_completed`)
  et expose des métriques Prometheus (`format_metrics`, `format_queue_metrics`).
- **Stockage de médias sûr et politique d’accès partagée** : `MediaStore`
  (`vr_media`, `MediaStore.migration`) et `LocalMediaBackend` stockent les
  fichiers sous clés opaques shardées avec écriture atomique, vérification de
  taille et de signatures MIME (`detect_mime`), zéro traversée de chemin,
  téléchargement et suppression gouvernés par `AccessPolicy`
  (`serve_download`, `list_authorized`, `remove_authorized`) et nettoyage des
  orphelins (`cleanup_orphans`).
- **Internationalisation (i18n)** : `MessageCatalog`, `Translator` et `I18n`
  prennent en charge les catalogues JSON/Vala, les pluriels français/anglais
  et règles personnalisées, la négociation (`Accept-Language` et choix
  explicite via `I18n.locale_middleware`) et le formatage des nombres et dates
  dans les routes HTTP et les composants `.vr` (`examples/localized_notice.vr`,
  `/i18n/`, `tests/core.vala`, `tests/jobs_media_i18n.vala`).

## Ajouts de la 0.20.0 : durcissement pré-1.0

- **Corrélation observabilité, journaux structurés et métriques unifiées** :
  `Observability` propage `X-Request-ID` sur HTTP (`HttpRequest.correlation_id`),
  les circuits interactifs (`<id>:e<n>`), `DatabaseExecutor`, `AdminAudit`
  (`record`, `list(..., correlation_id)`, `correlation_migration`) et `JobQueue`
  (`JobOptions.correlation_id`, `find_by_correlation`, `correlation_migration`).
  `StructuredLogger` produit des journaux JSON corrélés et `MetricsRegistry` /
  `Application.format_metrics` unifient l’export Prometheus (HTTP, circuits,
  circuits privés, pool SQL et `JobQueue`, `tests/observability.vala`).
- **Tests de défaillance multi-instance et banc de charge reproductible** :
  `tests/multi_instance_hardening.py` vérifie sur SQLite, PostgreSQL 17 et
  Redis 8 la perte brutale d’instance (`SIGKILL`) sur circuits privés et publics
  résumables, la concurrence multi-workers `JobQueue` (`FOR UPDATE SKIP LOCKED`),
  la reprise des baux expirés et la saturation propre (`503`/`1011`).
  `tests/load_benchmark.py` mesure de façon reproductible latence p50/p95,
  débit HTTP, coût de verrou SQL et débit `JobQueue`.
- **Audit VAPI et gouvernance pré-1.0** : nettoyage de `valareborn.vapi`
  (suppression des constructeurs vides sur `Database`, `AccessPrincipal` et
  `SchemaColumn`, exposition de `table_name` sur `Model` et `ManyToMany`),
  matrice de compatibilité Debian 13, garanties de reprise, sauvegardes et
  politique SemVer / dépréciation dans [COMPATIBILITY.md](COMPATIBILITY.md) et
  les guides du site (`deploiement.md`, `depannage.md`, `validation.md`,
  `api.md`, `configuration.md`).

## Gel de la 1.0.0 (version stable)

- **Gel officiel de `valareborn.vapi`** sous **SemVer 2.0.0** (voir
  [COMPATIBILITY.md](COMPATIBILITY.md)) et notes consolidées dans
  [RELEASE-NOTES.md](RELEASE-NOTES.md).
- **Continuité de mise à niveau** : la démo fige sa migration 8 publiée en
  0.14/0.15 et applique `AdminAudit.correlation_migration (11)` afin qu’une
  base migrée depuis 0.4 ou 0.15 obtienne exactement le même schéma qu’une base
  neuve.
- **Extension `ValaReborn Pages 1.0.0`** : coloration, complétion et
  diagnostics alignés sur la syntaxe `.vr` 1.0.0 (`@if`/`@else`/`@endif`,
  `@foreach`, `@bind`/`@bind:input`/`@bind:after`).

## Évolutions de la série stable `1.x`

### 1.1.0 — ARM64 natif, `ValaReborn.Testing` et Vim/Neovim
- Support **Debian 13 `arm64` (`aarch64`)** natif (CI `ubuntu-24.04-arm`, paquet `.deb` `arm64`, `tools/measure-platform.py`, mesures natives sur ARM Neoverse-N1).
- Espace public **`ValaReborn.Testing`** (`TestServer`, `TestClient`, `TestResponse`, `TempSqliteDatabase`, `TestPostgresDatabase`) et génération de `tests/app_test.vala` par `valareborn new`.
- Intégration légère **Vim et Neovim** dans `editors/vim/` sans Node.js ni CoC.

### 1.2.0 — `valareborn test`, LSP `.vr` partagé et ARM64 PostgreSQL 17
- Commande **`valareborn test [nom] [-j N]`**, **`valareborn vim-path`** et installation du plugin Vim/Neovim dans `/usr/share/valareborn/vim` par le `.deb`.
- Serveur LSP léger partagé **`tools/vr-lsp.py`** (`/usr/share/valareborn/vr-lsp.py`) pour Vim (`vim-lsp`) et Neovim (`vim.lsp.start`) : complétion directives/HTML/attributs/`@code`/`{{ … }}` même incomplet, définition, survol et diagnostics stricts `pages.py` + `valac`.
- Guide francophone complet (`/docs/vim-neovim/`) et tutoriels reproductibles (`editors/vim/tutorials/`).
- Extensions `ValaReborn.Testing` (`TestMultipartFile`, `TestWebSocket`) et migration en pur Vala de `forms-http`, `authz-bulk`, `jobs-media-i18n` et `observability`.
- Zéro avertissement `valac` dans `src/` et mesures natives **ARM64 Debian 13 (ARM Neoverse-V3, SQLite 3.46.1 vs PostgreSQL 17.12)**.

### 1.3.0 — `valareborn check` / `add-page`, LSP multi-fichiers et tests Vala étendus
- Nouvelles commandes CLI **`valareborn check [fichiers ...]`** (validation rapide des `.vr` sans build) et **`valareborn add-page <nom>`** (génération de page déclarative et mise à jour de `meson.build`).
- Résolution automatique multi-fichiers du projet dans **`tools/vr-lsp.py`** (`*.vala` et autres `pages/*.vr` du projet, désactivable avec `--no-project-sources`).
- Migration en pur Vala de **`async-binding`** et **`keyed-lines`** (`tests/async_binding.vala`, `tests/keyed_lines.vala`).

### 1.4.0 — Limitation de débit (`RateLimiter`) et complétion/`gd` multi-fichiers dans `vr-lsp`
- Limitation de débit applicative **`RateLimiter`** (`RateLimitDecision`, `RateLimitKeyFunc`) avec stockage en mémoire borné (mono-instance) ou compteurs atomiques **Redis** (multi-instance), middleware HTTP (`X-RateLimit-*`, `429` + `Retry-After`) et journalisation structurée (`tests/core.vala`, `tools/validate-release.py`).
- Projection multi-fichiers dans **`tools/vr-lsp.py`** vers `vala-language-server` : la complétion (y compris pendant la saisie incomplète), le survol (`K`) et l’aller à la définition (`gd`) résolvent les symboles définis dans `main.vala`, les fichiers `.vala` compagnons et les autres pages `pages/*.vr` (`tests/vr_lsp.py`).

### 1.5.0 — Sécurité HTTP (`SecurityHeaders`, `CorsPolicy`, `AdminAuth.login_limiter`), `valareborn doctor` et parité VSCodium `1.1.0`
- En-têtes de sécurité HTTP **`SecurityHeaders`** (global via `Application.security_headers` ou par route, preset `SecurityHeaders.strict`, CSP compatible ValaReborn/Wasm, HSTS conditionnel HTTPS), politique **`CorsPolicy`** opt-in (preflight `OPTIONS`, `Vary: Origin`, refus de `*` + credentials) et protection brute-force **`AdminAuth.login_limiter`** (`tests/core.vala`).
- Commande CLI **`valareborn doctor [--json]`** diagnostiquant l’environnement local (socle SSR requis, Vim/Neovim/LSP, chaîne WebAssembly et services PostgreSQL/Redis facultatifs, `tests/standalone_app.py`, `tools/validate-release.py`).
- Parité multi-fichiers VLS dans l’extension **`ValaReborn Pages 1.1.0`** (`editors/vscodium`, `diagnosticSources` pour diagnostics et complétion VLS avec `-D VR_TEST_BUILD`, validé dans VSCodium avec et sans `VR_TEST_VLS=1`).
- Règles SemVer 2.0.0 et regroupement des versions mineures formalisées dans `AGENTS.md`.

### 1.6.0 — Recherche plein texte SQL portable, export CSV admin sécurisé et WebAssembly `.vr` enrichi
- Recherche plein texte SQL portable **`FullTextIndex`** + **`Query.search`** sur **SQLite** (table virtuelle `FTS5` maintenue par déclencheurs + fallback sûr, classement `rank`/`bm25`, `sanitize_query` sans erreur de syntaxe ni injection SQL) et **PostgreSQL** (`to_tsvector('simple', ...)` / `plainto_tsquery('simple', ...)` + index `GIN` via migration additive réversible `FullTextIndex.migration`), composable avec `Filter` et `AccessPolicy` (`tests/core.vala`).
- Export CSV sécurisé opt-in dans l’administration (**`AdminModelPolicy.enable_csv_export`**, **`AdminModelPolicy.escape_csv_cell`**, routes `export.csv` et `?export=csv`) : contrôle session/permission `<table_name>.view`, filtres actifs et périmètre par enregistrement (`AdminModelPolicy` / `AccessPolicy`), encodage UTF-8 RFC 4180, neutralisation anti-injection de formules tableur (`=`, `+`, `-`, `@`, `\t`, `\r`), en-têtes `Content-Disposition: attachment` et `X-Content-Type-Options: nosniff`, et journalisation `AdminAudit` corrélée par `X-Request-ID` (`tests/core.vala`, `tests/authz_bulk.vala`).
- Build 100 % propre (0 avertissement `valac` dans `src/`, `examples/` et `tests/`).
- Enrichissement du sous-ensemble WebAssembly `.vr` automatique (`tools/pages.py`) : prise en charge des champs **`string`** (état canonique préfixé par longueur `valareborn-fields:...`), des interpolations `{{ texte }}`, des conditions `@if champ != ""` / `@if champ == ""`, ainsi que de **`@bind` / `@bind:input` / `@bind:after`** et **`@onsubmit`** avec parité HTML octet pour octet entre `InteractiveServer`, `InteractiveWebAssembly` et `InteractiveAuto` (`/preparation-parite/`, `tests/keyed_lines.vala`, `tests/standalone_app.py`, `tests/browser.cjs`, `tests/vr_lsp.py`, `editors/vscodium`).

### 1.7.0 — Recherche plein texte admin, validation croisée `FormSchema`, `@state` + scalaires WebAssembly et stabilisation des circuits privés SQL
- Recherche plein texte `FullTextIndex` intégrée dans l’administration (**`AdminModelPolicy.enable_search`**, `search_index`) : champ de recherche `q`, tri par pertinence par défaut (ou tri explicite `order`/`direction`), combinaison avec `column`/`value`, `related_id`, périmètre par enregistrement, pagination et export CSV (`export.csv?q=...` et `?export=csv&q=...`), protection FTS5/SQLi et contrôle `<table_name>.view` ; activée sur `/admin/taches-politique/` (migration additive `12`, `tests/core.vala`, `tests/authz_bulk.vala`).
- Validation croisée multi-champs dans **`FormSchema`** (**`FormRule`**, **`FormSchema.add_rule`**, **`FormResult.add_form_error`**, **`FormResult.get_form_errors`**) : règles composables évaluées après normalisation par champ, erreurs ciblées ou globales multiples, comportement identique sur `URL_ENCODED`, `JSON`, `MULTIPART` et `FormData.memory()` (`@bind`), utilisées dans `examples/form_demo.vala` et `examples/interactive_form.vr` (`tests/core.vala`, `tests/forms_http.vala`, `tests/async_binding.vala`).
- Combinaison **`@state <collection> <version>` + champs scalaires (`int`, `bool`, `string`)** en WebAssembly `.vr` automatique (`tools/pages.py`, **`ValaReborn Pages 1.2.0`**) : `@bind`/`@bind:input`/`@bind:after`, `@onclick`, `@onsubmit`, prédicats `@if` et `{{ collection.length.to_string () }}` sur ABI texte `vr_text_*` sans import WASI, format canonique versionné `valareborn-state:<version>:<champs>:...` préservant le format `valareborn-list:<version>\n` des composants `@state` purs, parité HTML octet pour octet sur `/liste-parite/` (`examples/filtered_list_parity.vr`, `tests/keyed_lines.vala`, `tests/standalone_app.py`, `tests/vr_lsp.py`, `editors/vscodium`).
- Durcissement et **promotion au statut stable** des **circuits privés SQL** (`add_private_circuit`, `add_authorized_private_circuit`, `respond_private_page`) : comparaison en temps constant du défi, gestion propre de la course optimiste pendant `save` (`conflict` + vue SQL rafraîchie au lieu de `1011`), comptage des rejets de saturation dans `vr_private_rejected_total`, journalisation des événements périmés, propagation `X-Request-ID` et couverture complète SQLite + PostgreSQL (`tests/core.vala`, `tests/public_accounts.py`, `tests/pilot_metrics.py`, `tests/multi_instance_hardening.py`, `tests/accounts.cjs`).

### 1.8.0 — Sessions actives sélectives, vue back-office `AdminAudit`, WebAssembly `<select>`/`<textarea>`/`@if` entiers et fiabilité CI
- Gestion et révocation sélective des sessions actives sans jamais exposer de jeton ni de hash (**`SessionInfo`**, **`list_sessions`**, **`revoke_session`**, **`revoke_other_sessions`** sur `AuthStore` et `PublicAccountStore`, strictement compatibles avec les tables `vr_sessions` et `vr_public_sessions` sans migration obligatoire) et limitation de débit opt-in **`PublicAccountHttp.check_rate_limit`** pour les actions sensibles des comptes publics (`examples/accounts/main.vala`, `tests/core.vala`, `tests/public_accounts.py` sur SQLite et PostgreSQL).
- Consultation back-office en lecture seule du journal **`AdminAudit`** via **`mount_admin_audit`** (`src/admin.vala`) : protection par session admin + permission dédiée (`vr_admin_audit.view` par défaut), compatibilité `AdminAuth.with_executor`, pagination `offset`, filtres `model`/`actor`/`correlation_id`, en-têtes `Cache-Control: no-store` / `X-Frame-Options: DENY`, échappement HTML complet et export CSV sécurisé opt-in (`AdminModelPolicy.escape_csv_cell`, RFC 4180) ; monté sur `/admin/audit/` dans `examples/demo.vala` (`tests/core.vala`, `tests/authz_bulk.vala`).
- Enrichissement du sous-ensemble WebAssembly `.vr` automatique (`tools/pages.py`, **`ValaReborn Pages 1.3.0`**) : prise en charge vérifiée de `<select @bind>` et `<textarea @bind>` (y compris saisies multilignes UTF-8) vers un champ `string`, comparaisons entières simples dans `@if` (`==`, `!=`, `<`, `<=`, `>`, `>=` entre un champ `int` ou `<state>.length` et une constante entière littérale), support complet de `{{ <state>.length.to_string () }}` et `@if <state>.length` même sur les composants `@state` purs, zéro import WASI et parité HTML octet pour octet sur `/preparation-parite/` et `/liste-parite/` (`tests/keyed_lines.vala`, `tests/standalone_app.py`, `tests/browser.cjs`, `tests/vr_lsp.py`, `editors/vscodium`).
- Durcissement CI et tests : `VR_VAPIDIR` câblé sur la VAPI fraîchement compilée dans `meson.build` et `site/build.sh`, et isolation de la session `Soup.Session` WebSocket dans `TestClient.connect_websocket` / `TestWebSocket.close` (`src/testing.vala`) pour éliminer la rare course `libsoup` sur ARM64.

### 1.9.0 — Gestion back-office des sessions admin, `TrustedProxies`, `@if` WebAssembly enrichi et fiabilité CI Ubuntu 24.04
- Interface back-office de gestion des sessions administrateur **`mount_admin_sessions`** (`src/admin.vala`, `/admin/sessions/` dans `examples/demo.vala`) : tout compte authentifié consulte et révoque ses propres sessions (isolation stricte inter-comptes, jamais de jeton ni de hash, compatibilité `AdminAuth.with_executor` et synchrone, protection `same_origin` + CSRF, effacement du cookie et redirection login lors de la révocation de la session courante, révocation des autres sessions et journalisation `AdminAudit` opt-in ; `tests/core.vala`, `tests/authz_bulk.vala` sur SQLite et PostgreSQL).
- Proxys inverses de confiance explicites **`TrustedProxies`** (`src/trusted_proxies.vala`, CIDR IPv4 et IPv6 dont `::ffff:...`, preset `TrustedProxies.loopback ()`, `is_trusted`, parcours droite-à-gauche `resolve_client_ip`, `is_https`) branchés de façon strictement opt-in sur `Application.trusted_proxies`, `RateLimiter.trusted_proxies` et `SecurityHeaders.trusted_proxies` pour ignorer tout en-tête `X-Forwarded-For` / `X-Forwarded-Proto` forgé par un pair non fiable (`tests/core.vala`).
- Enrichissement du sous-ensemble WebAssembly `.vr` automatique (`tools/pages.py`, **`ValaReborn Pages 1.4.0`**) : comparaisons de chaînes contre un littéral simple sûr (`@if priority == "express"`, `@if status != "brouillon"`), comparaisons entières entre deux opérandes (`int` / `<state>.length` / constante 32 bits : `@if packed < target`, `@if edits > items.length`) et combinaisons logiques plates `&&` ou `||` (refus explicite du mélange ambigu `&&` + `||`), sans import WASI, avec parité HTML octet pour octet sur `/preparation-parite/` et `/liste-parite/` (`tests/keyed_lines.vala`, `tests/browser.cjs`, `tests/standalone_app.py`, `tests/vr_lsp.py`, `editors/vscodium`).
- Fiabilité CI sous Ubuntu 24.04 : diagnostic HTTP enrichi et nettoyage de session/contexte dans `TestClient.connect_websocket` / `TestWebSocket.close` (`src/testing.vala`), et attente active de disponibilité des deux upstreams `app`/`app2` derrière Nginx/TLS dans `tests/multi-instance.cjs`.

### 1.10.0 — Observabilité, audit et liaison entière

- `RateLimiter.allowed_total` et `rejected_total`, export Prometheus par portée
  dans `MetricsRegistry`, `TrustedProxies.parse` et `VR_TRUSTED_PROXIES` dans la démo.
- `AdminAudit.list` et `/admin/audit/` : action exacte, bornes UTC inclusives,
  pagination et CSV sur SQLite et PostgreSQL sans migration.
- Liaison `int` sur `<input>` et conditions groupées en WebAssembly automatique.
  Pages 1.5.0 embarque le compilateur et gère la fermeture ou l’absence de VLS.

## Limites connues en 1.10.0

- Les conversions de colonnes qui ne peuvent pas être effectuées sans perte
  nécessitent une reprise de données préalable. La reconstruction SQLite
  est réservée aux tables qui correspondent au schéma de modèle déclaré.
- WebAssembly automatique reste un sous-ensemble portable, sans accès
  direct à GObject, au réseau ou au DOM.
- La production s’appuie sur Nginx pour TLS (en complément de `RateLimiter` côté application pour les quotas par route, utilisateur ou IP). Les métriques SQL exposées sont celles de la démonstration.
- Le rechargement automatique est prévu pour Linux et WSL 2 ; le code natif
  n’est pas remplacé à chaud.
- Absents du périmètre actuel : conteneur d’injection de dépendances et rendu
  en streaming.

## Historique

### 0.11.0 — Filtres ORM (implémenté en 0.11.0)

- Ajouter `Filter` et `FilterOperator` : égalité, différence, comparaisons,
  `LIKE` et `NOT LIKE`.
- Ajouter `list_where`, `list_related_where` et
  `list_with_memberships_where`, sans modifier les signatures existantes.
- Conserver la normalisation des champs, les chemins de clés étrangères et le
  traitement de `NULL` (`IS NULL` / `IS NOT NULL`).
- Documenter les limites : combinaison par `AND`, pas de `OR`, d’agrégation
  ni de sous-requête dans l’API.

### 0.12.0 — Migrations destructives explicites (implémenté en 0.12.0)

- Ajouter `SchemaOperation.drop_column`, `drop_table` et `drop_index`.
- Étendre `makemigrations` avec des options explicites
  (`--drop-column`, `--drop-table`, `--drop-index`) ; sans option, conserver
  le diagnostic actuel et ne jamais générer une suppression silencieuse.
- Valider les dépendances : ordre des tables, index et colonnes référencés,
  refus de `id` et de `vr_migrations`.
- Tester SQLite et PostgreSQL sur une base peuplée.

### 0.13.0 — Comptes utilisateurs (implémenté en 0.13.0)

- Séparer les comptes publics des comptes d’administration.
- Ajouter inscription, connexion, déconnexion et réinitialisation par jeton.
- Prévoir la vérification d’adresse et l’envoi d’e-mail comme dépendance
  optionnelle, sans imposer un fournisseur.
- Le [projet de référence](examples/accounts/README.md) exerce ces parcours
  avec un affichage local des codes à la place du fournisseur d’e-mail.

### 0.14.0 — Circuits serveur distribués (implémenté en 0.14.0)

- Persister ou transférer l’état d’un circuit pour permettre la reconnexion.
- Partager les notifications entre instances sans déplacer les objets GObject.
- Définir le comportement en cas de panne d’instance et documenter les
  garanties réelles.

## Transversal

- Ajouter un test pour chaque nouveau comportement public et vérifier le
  parcours SQLite puis PostgreSQL.
- Mettre à jour `site/content/api.md`, les guides concernés et les notes de
  version au moment de la publication.
- Ne pas promettre une fonctionnalité avant qu’elle soit validée par la CI et
  réellement téléchargeable.
