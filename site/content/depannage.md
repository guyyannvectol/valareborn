## Le build ne trouve pas un outil ou une bibliothèque

Vérifiez `valac --version`, `meson --version` et `pkg-config --modversion gio-2.0 libsoup-3.0 sqlite3 libpq libcrypto json-glib-1.0`. Une bibliothèque d’exécution seule ne fournit pas ses en-têtes de développement. Si Clang ne trouve pas les en-têtes WASI ou si le linker ne trouve pas `libc`, vérifiez `wasi-libc` et `wasi_sysroot`. Voir [les dépendances](/docs/installation/).

## La page répond mais le bouton ne fonctionne pas

- Vérifiez le mode du `Mount`, `data-vr-event` et le retour de `dispatch` ou `dispatch_payload`. `STATIC` ne traite pas les événements.
- En mode serveur, inspectez l’upgrade `/_vr/socket` dans le navigateur. Il doit répondre `101`. Un `403` peut indiquer une mauvaise origine, et un rechargement recrée le ticket de montage.
- Si le composant WebAssembly ne se monte pas, vérifiez son chemin, le MIME `application/wasm`, les exports et l’absence d’imports. Pour la variante texte, l’état initial doit passer `vr_text_validate`.

## L’export est refusé ou incomplet

Vérifiez que la route est marquée exportable, que son chemin se termine par `/` et qu’elle ne contient ni serveur interactif ni Auto. Un export réussi peut ne pas inclure les autres routes : servez uniquement les chemins générés et n’ajoutez pas de redirection générale vers une page inexistante.

## L’admin refuse la connexion ou une action

Vérifiez que `account bootstrap` et `serve` utilisent la même base. Derrière un proxy, comparez `VR_ORIGIN` à l’URL exacte affichée dans le navigateur et vérifiez le `Host` transmis. En cas de refus sur un formulaire, rechargez pour obtenir un jeton valide, puis vérifiez les droits `.view` et ceux de l’action. Vérifiez également `.view` sur le modèle cible si une liste de suggestions reste vide.

## Les compteurs HTTP semblent incohérents

La 1.11.0 corrige la valeur numérique de `vr_http_requests_total`.
Excluez les anciennes séries erronées des calculs de débit et des alertes.
Réservez les routes de collecte au réseau de supervision.

## La connexion de groupe se ferme

Une fermeture `1013` peut signaler un groupe indisponible ou occupé. Vérifiez que Redis répond et que les processus utilisent le même serveur et le même nom de groupe. En cas de rupture, le client doit rouvrir sa connexion ; Pub/Sub ne rejoue pas les messages manqués.

## Le mode hors connexion ne démarre pas

Testez en `serve` ou sur l’export, sur localhost ou en HTTPS. Vérifiez dans l’onglet Application du navigateur que `/sw.js` est actif et que `/offline/` et les URL de modules versionnées sont en cache. Si nécessaire, réinstallez le service worker sur votre origine de test.

## Diagnostiquer un incident avec `X-Request-ID`

Chaque réponse porte un en-tête `X-Request-ID`. Pour suivre une requête ou un événement sur toute la chaîne :

1. Filtrez le journal structuré (`StructuredLogger`, `VR_LOG_FILE`) sur `"correlation_id":"<id>"` pour retrouver la requête HTTP, les exécutions `DatabaseExecutor`, les événements de circuit (`<id>:e1`, `<id>:e2`, …) et les tâches `JobQueue`.
2. Interrogez `AdminAudit.list(db, null, null, 100, 0, "<id>")` (ou `/api/politique/audit/?correlation_id=<id>` avec `vr_admin_audit.view` dans la démo) pour lister les mutations d’administration déclenchées par cette requête.
3. Interrogez `JobQueue.find_by_correlation(db, "<id>")` pour inspecter l’état et `last_error` des tâches différées associées.

## Le serveur répond `503 Serveur occupé` ou ferme un circuit en `1011`

- **Saturation du pool SQL (`DatabaseExecutor`)** : inspectez `vr_db_workers_active`, `vr_db_queue_depth`, `vr_db_queue_peak` et `vr_db_rejected_total` sur le point Prometheus. Vérifiez l’absence de requête lente ou de verrou SQL long, puis ajustez `VR_DB_WORKERS` (en respectant `max_connections` de PostgreSQL) et `VR_DB_QUEUE`.
- **Saturation des circuits** : vérifiez `vr_circuits_active` et `vr_circuits_pending` (plafond de 256 par instance). En multi-instance, répartissez la charge via Nginx.
- **Reprise Redis indisponible** : un `503` sur une page résumable ou des fermetures `1011` répétées signalent un Redis inaccessible. Un `1008` indique un instantané expiré : rechargez la page.

## Une tâche `JobQueue` reste bloquée ou passe en `dead`

- Consultez `vr_jobs_queue_size{status="pending|running|dead"}` et listez les tâches en échec avec `JobQueue.list(db, JobStatus.DEAD)` pour lire `last_error`, `attempts` et `correlation_id`.
- Si un travailleur s’est arrêté brutalement, ses tâches `running` sont reprises automatiquement dès l’expiration du bail (`lease_seconds`) par `claim_next` / `reap_expired`.
- Après correction de la cause racine, réinjectez une tâche morte avec `JobQueue.retry_dead(db, id)` ; vérifiez aussi que son gestionnaire est bien idempotent.

## Un téléversement ou téléchargement `MediaStore` échoue

- **`413`** : taille supérieure à `max_bytes` ou à la limite `FormData.read_with_limit` / `client_max_body_size` Nginx.
- **`415`** : la signature binaire réelle (`MediaStore.detect_mime`) ne correspond pas au type MIME déclaré ou à la liste blanche autorisée.
- **`401` / `403`** : vérifiez le principal résolu sur `HttpRequest.principal` et la règle `AccessPolicy` sur la ressource `MediaStore.RESOURCE_NAME` (`"media"`).
- **Erreur d’E/S ou fichiers résiduels** : vérifiez les droits d’écriture sur `root_directory`, l’absence de liens symboliques (refusés par `LocalMediaBackend`), puis lancez `media_store.cleanup_orphans(db)`.

## Une migration échoue ou doit être annulée

- Prévisualisez toujours le SQL avant exécution avec `valareborn makemigrations --plan` ou `db.plan_migrations(changes).format_sql()`.
- En cas de conflit de dépendances, vérifiez les versions déclarées dans `depends_on(...)` et l’ordre calculé par `Migration.order_by_dependencies`.
- Pour revenir à une version antérieure, inspectez `db.plan_rollback(changes, cible)` puis exécutez `db.rollback_to(changes, cible)` sur une sauvegarde validée. Les migrations destructives ou non réversibles exigent une restauration depuis sauvegarde (`Database.backup_sqlite`, `pg_restore` ou `DatabaseBackup.restore`).
