# ValaReborn 0.20.0

Version de **durcissement pré-1.0** : observabilité corrélée bout en bout,
export Prometheus unifié, tests de défaillance multi-instance, banc de charge
reproductible SQLite/PostgreSQL, audit de la VAPI publique et gouvernance de
stabilité en vue du gel **v1.0.0**.

## Corrélation d’observabilité, journaux structurés et métriques unifiées

- **Propagation de `X-Request-ID`** (`src/observability.vala`, `src/http_router.vala`,
  `src/application.vala`, `src/database_executor.vala`, `src/private_circuits.vala`,
  `src/circuits.vala`) :
  - `Observability.resolve_correlation_id` valide un `X-Request-ID` entrant sûr
    (1 à 128 caractères ASCII alphanumériques / `-_.:`) ou génère un UUID, le
    renvoie dans l’en-tête de réponse `X-Request-ID` et le propage sur
    `HttpRequest.correlation_id` ainsi que dans le contexte du thread courant
    (`Observability.current_correlation_id` / `set_current_correlation_id`).
  - `DatabaseExecutor` transfère automatiquement cet identifiant vers le thread
    travailleur SQL et le restaure dans le callback de réponse.
  - Les circuits interactifs publics, résumables et privés dérivent un
    identifiant par événement (`<request_id>:e<n>`) propagé jusque dans les
    transactions SQL.
- **Corrélation SQL dans `AdminAudit` et `JobQueue`** :
  - `AdminAudit.migration` et `JobQueue.migration` ajoutent la colonne indexée
    `correlation_id` ; les migrations additives `AdminAudit.correlation_migration`
    et `JobQueue.correlation_migration` assurent la mise à niveau sans perte des
    bases existantes.
  - `AdminAudit.record` permet de journaliser une action métier corrélée ;
    `AdminAudit.list(..., correlation_id)` et `JobQueue.find_by_correlation`
    retrouvent toutes les mutations et tâches déclenchées par une requête.
  - `JobQueue.process_next` rétablit `job.correlation_id` dans le gestionnaire
    afin que les tâches enchaînées conservent la trace d’origine.
- **Journalisation structurée JSON et point Prometheus unifié** :
  - `StructuredLogger` (`StructuredLogger`, `StructuredLogger.to_file`,
    `LogLevel`) émet des lignes JSON thread-safe incluant automatiquement
    `correlation_id` pour HTTP (`Application.enable_observability`),
    `DatabaseExecutor.logger`, les circuits et `JobQueue.logger`.
  - `MetricsRegistry` et `Application.format_metrics` réunissent dans un seul
    export Prometheus (`/_demo/metrics`) les compteurs/histogrammes HTTP
    (`vr_http_requests_total`, `vr_http_request_duration_microseconds`), les
    jauges de circuits (`vr_circuits_active`, `vr_circuits_pending`), les
    circuits privés (`vr_private_*`), le pool SQL (`vr_db_*`) et la file
    `JobQueue` (`vr_jobs_*`).

## Durcissement multi-instance et banc de charge reproductible

- **Tests de défaillance et concurrence (`tests/multi_instance_hardening.py`)** :
  - Perte brutale (`SIGKILL`) d’une instance `valareborn-accounts` et reprise
    sans perte sur une seconde instance via SQL + saturation `1011`.
  - Exécution concurrente multi-workers `JobQueue` (`FOR UPDATE SKIP LOCKED`
    sur PostgreSQL 17, `BEGIN IMMEDIATE` sur SQLite), reprise de bail expiré
    après crash de travailleur et passage en `dead` des baux épuisés.
  - Perte brutale (`SIGKILL`) d’une instance sur circuit public résumable
    `/reprise/` avec reprise Redis sur la seconde instance, perte Redis (`503`)
    et saturation HTTP `503` + `Retry-After: 1` sur `DatabaseExecutor`.
- **Banc de charge reproductible (`tests/load_benchmark.py`)** :
  - Mesure reproductible (texte et `--json`) sur SQLite et PostgreSQL 17 :
    débit et latence p50/p95 HTTP, coût de transaction SQL et part de rendu sous
    verrou sur les circuits privés, débit d’enfilage et de vidage `JobQueue`.

## Audit VAPI pré-1.0, matrice de compatibilité et documentation opérationnelle

- **Nettoyage de `valareborn.vapi` avant gel v1.0.0** :
  - Suppression des constructeurs publics sans paramètre non initialisés sur
    `Database`, `AccessPrincipal` et `SchemaColumn`.
  - Exposition en lecture seule de `Model.table_name` et `ManyToMany.table_name`.
- **Gouvernance et guides de production** :
  - Ajout de `COMPATIBILITY.md` (matrice Debian 13, dépendances facultatives,
    garanties de reprise et politique SemVer / dépréciation v1.0.0).
  - Mise à jour de `site/content/deploiement.md` (dépendances facultatives,
    observabilité, sauvegardes SQLite/PostgreSQL/`DatabaseBackup`/`MediaStore`),
    `site/content/depannage.md` (diagnostic par `X-Request-ID`, saturation,
    `JobQueue`, `MediaStore`, migrations), `site/content/validation.md`,
    `site/content/api.md` et `site/content/configuration.md`.

## Mise à niveau depuis 0.19.0

- Si votre base contient déjà `vr_admin_audit` ou `vr_jobs`, ajoutez
  `AdminAudit.correlation_migration (n)` et/ou `JobQueue.correlation_migration (n)`
  à votre historique de migrations.
- Les appels utilisant `new Database ()`, `new AccessPrincipal ()` ou
  `new SchemaColumn ()` (qui produisaient des objets non initialisés) ne sont
  plus exposés : utilisez les constructeurs nommés (`Database.sqlite`,
  `Database.postgres`, `AccessPrincipal.anonymous`, `SchemaColumn.text`, etc.).

| Fichier | Usage |
| --- | --- |
| `valareborn_0.20.0_amd64.deb` | Installation sur Debian 13 amd64 |
| `valareborn-0.20.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |
