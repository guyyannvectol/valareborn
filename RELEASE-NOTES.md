# ValaReborn 0.18.0

## ORM composable

`Model.query()` crée un constructeur de requêtes immuable (`Query`) permettant
de composer filtres, jointures de clés étrangères, relations plusieurs-à-plusieurs
(`with_membership`), projections (`select`), déduplication (`distinct`), tri
multi-colonnes (`SortOrder`, `order`, `order_by` avec contrôle explicite de
`NULLS FIRST`/`NULLS LAST`), pagination (`page`, `limit`, `offset`), comptage
(`count`), existence (`exists`), premier résultat (`first`) et agrégats avec
`HavingFilter`.

`Filter` s’enrichit des expressions contrôlées et paramétrées `Filter.not`,
`Filter.compare_columns` (y compris sur colonnes liées par clé étrangère),
`Filter.between`, `Filter.ilike`, ainsi que des sous-requêtes `Filter.in_subquery`
et `Filter.exists_subquery` avec vérification de compatibilité de types et
isolation des alias SQL sur SQLite et PostgreSQL.

## Plans de migration contrôlables, retour arrière et sauvegarde/restauration

`Migration` prend en charge `with_name`, `depends_on`, `with_rollback`,
`with_rollback_schema`, `with_rollback_data` et `Migration.order_by_dependencies`
(tri topologique et rejet des cycles ou dépendances manquantes).

`Database.plan_migrations` et `Database.plan_rollback` retournent un
`MigrationPlan` en lecture seule (`format_sql()`, `format_summary()`,
`pending_steps()`) sans modifier la base. `Database.rollback_to` exécute les
retours arrière réversibles de façon atomique dans une transaction. Pour les
migrations destructives ou les reprises complètes, `DatabaseBackup.capture` /
`restore` assurent une sauvegarde logique portable (SQLite et PostgreSQL avec
resynchronisation des séquences d’identité) et `Database.backup_sqlite` fournit
une sauvegarde binaire cohérente via `VACUUM INTO`.

La CLI `valareborn makemigrations` ajoute `--plan` (prévisualisation sans
écriture), `--reversible` (génération automatique de `.with_rollback_schema`
pour les migrations non destructives) et `--depends-on N`.

## Autorisation applicative transversale et actions groupées admin

`AccessPolicy` et `AccessPrincipal` unifient les règles d’autorisation (refus
par défaut) entre :

- les routes HTTP (`AccessPolicy.guard_route` comme middleware sur `HttpRoute`,
  avec `HttpRequest.principal` et `AccessPolicy.can_access_record`),
- les circuits privés interactifs (`Application.add_authorized_private_circuit`,
  vérifiant les droits à la connexion et à chaque événement),
- l’administration (`AccessPolicy.for_admin`, `mount_admin_with_relation_and_policy`).

`AdminBulkAction` (`AdminModelPolicy.add_bulk_action`, `AdminBulkAction.delete`)
permet d’exécuter des actions groupées atomiques dans l’administration avec
verrouillage et contrôle individuel de périmètre sur chaque enregistrement,
rejet global `403` en cas d’identifiant hors périmètre, et journalisation
individuelle dans `AdminAudit` (`AdminAudit.list`). La démo expose cette
intégration sur `/admin/taches-politique/` et `/api/politique/taches/`.

## Mise à niveau depuis 0.17.0

Aucune nouvelle migration système n’est requise (`vr_admin_audit` reste inchangée).
Toutes les API ajoutées sont rétrocompatibles avec la 0.17.0.

| Fichier | Usage |
| --- | --- |
| `valareborn_0.18.0_amd64.deb` | Installation sur Debian 13 amd64 |
| `valareborn-0.18.0.tar.gz` | Compilation depuis les sources |
| `valareborn-pages-0.1.9.vsix` | Extension `.vr` pour VSCodium et VS Code, version inchangée |
