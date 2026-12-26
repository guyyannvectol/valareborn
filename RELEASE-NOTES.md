# ValaReborn 0.19.0

## Tâches différées durables après commit

`JobQueue` ajoute une file SQL persistante (`JobQueue.migration(version)`, table
`vr_jobs`) fonctionnant sur SQLite et PostgreSQL :

- **Planification transactionnelle après commit** : `JobQueue.enqueue(db, kind,
  payload, options)` s’appelle dans la même transaction `db.transaction(...)`
  que les écritures métier. Une annulation SQL annule aussi la tâche ; une
  validation la rend visible aux travailleurs.
- **Idempotence par clé** : un index unique partiel `(kind, idempotency_key)`
  déduplique les planifications répétées (`enqueue` retourne `null`, et
  `find_by_key` retrouve la tâche existante).
- **Verrouillage atomique multi-workers** : `claim_next` utilise
  `FOR UPDATE SKIP LOCKED` sur PostgreSQL et une transaction `BEGIN IMMEDIATE`
  sur SQLite, avec bail limité (`lease_seconds`) et récupération des baux
  expirés (`reap_expired`).
- **Reprises bornées, dead-letter et métriques** : backoff exponentiel borné
  (`compute_backoff`), limite de tentatives (`max_attempts`), passage en état
  `DEAD` avec conservation de `last_error`, rejeu manuel (`retry_dead`),
  nettoyage (`purge_completed`), exécution non bloquante via `DatabaseExecutor`
  (`start` / `stop`), et métriques Prometheus (`format_metrics`,
  `format_queue_metrics`).

## Stockage de médias sûr avec politique d’accès partagée

`MediaStore` (`MediaStore.migration(version)`, table `vr_media`) et
`LocalMediaBackend` (implémentant `MediaBackend`) fournissent un stockage de
fichiers sécurisé :

- **Noms opaques et zéro traversée de chemin** : clés shardées
  `<2 hex>/<64 hex>` générées aléatoirement, écritures atomiques par fichier
  temporaire et renommage, refus des liens symboliques et assainissement des
  noms affichés (`sanitize_filename`).
- **Vérification de taille et type MIME** : `detect_mime` contrôle les
  signatures magiques (PDF, PNG, JPEG, WebP, GIF) ou la validité UTF-8 / JSON
  face au type déclaré et à la liste blanche configurée ; `FormData.read_with_limit`
  permet d’ajuster la limite d’envoi multipart par route.
- **Autorisation partagée avec `AccessPolicy`** : `MediaStore.model()` expose
  `vr_media` au filtrage par ligne de `AccessPolicy`. `list_authorized`,
  `serve_download` (avec `Cache-Control: private, no-store`,
  `X-Content-Type-Options: nosniff`, `Content-Security-Policy: default-src 'none'; sandbox`
  et `Content-Disposition`) et `remove_authorized` appliquent les mêmes règles
  que le reste de l’application.
- **Nettoyage atomique et orphelins** : `remove` supprime la ligne SQL puis le
  fichier physique ; `cleanup_orphans` supprime les fichiers non référencés et
  les fichiers `.tmp-*` résiduels.

## Internationalisation (i18n)

`MessageCatalog`, `Translator` et `I18n` apportent l’internationalisation pour
les routes HTTP et les composants `.vr` :

- **Catalogues et pluriels** : chargement JSON (`load_json`, `load_json_file`)
  ou déclaratif (`add`, `add_plural`, `add_plural_form`), règles cardinales
  intégrées français (`0` et `1` au singulier) et anglais (`1` au singulier),
  règles personnalisables (`set_plural_rule`), chaîne de repli vers la langue
  de base puis la locale par défaut, et interpolation nommée (`{name}`,
  `{count}`, `{count_formatted}`).
- **Négociation de langue et formatage** : `I18n.negotiate` et
  `I18n.locale_middleware` négocient la locale depuis le choix explicite
  (`?lang=`, cookie) et `Accept-Language`, renseignent `HttpRequest.locale`,
  `Content-Language`, `Vary: Accept-Language` et l’attribut `<html lang="...">`
  (`Application.default_language`, `respond_page(..., language)`). Formatage
  localisé des entiers, décimaux et dates (`format_integer`, `format_decimal`,
  `format_date`, `format_datetime`).
- La démonstration illustre les trois briques sur `/api/politique/taches/{id}/confirmer/`,
  `/api/politique/justificatifs/`, `/_demo/job-metrics`, `/i18n/` (`examples/localized_notice.vr`)
  et `/api/i18n/resume/`.

## Mise à niveau depuis 0.18.0

Les tables `vr_jobs` et `vr_media` sont optionnelles : ajoutez
`JobQueue.migration(n)` et/ou `MediaStore.migration(n)` à votre historique
uniquement si votre application active ces modules. Toutes les API existantes
restent rétrocompatibles avec la 0.18.0.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.19.0_amd64.deb` | Installation sur Debian 13 amd64 |
| `valareborn-0.19.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |
