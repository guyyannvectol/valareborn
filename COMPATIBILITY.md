# Compatibilité, garanties de reprise et politique de stabilité (v1.0.0)

Ce document fixe la matrice de compatibilité vérifiée, les garanties explicites
de reprise et de mise à niveau ainsi que la politique de versionnement
sémantique et de dépréciation en vigueur pour **ValaReborn 1.0.0** et la série
`1.x`.

## Matrice de compatibilité (Debian 13 / Trixie)

Architectures ciblées :

- **Debian 13 (trixie) `amd64`** : plateforme de référence publiée en `1.0.0` et testée nativement en continu.
- **Debian 13 (trixie) `arm64` (`aarch64`)** : validé nativement sur ARM Neoverse-N1 (Debian 13 trixie `arm64` en conteneur natif bridé à 1 CPU / 900 Mio RAM, `-j1`) : paquet `valareborn_1.0.0_arm64.deb` construit et vérifié sans accès aux sources (`validate-release.py --deb`, `valareborn new`, `meson test` en Vala et `migration_proposals.py --installed`), suite complète (16/16 sans Node, Vim 9.1 réel) et banc de charge mixte SQLite réussis. Intégré dans la CI GitHub (`ubuntu-24.04-arm`). Les binaires `arm64` seront publiés avec la prochaine version mineure (`1.1.0`) ; en attendant, le `.deb` se construit nativement sur toute machine Debian 13 `arm64`.
- **Émulation QEMU (`linux/arm64`)** : disponible uniquement comme vérification fonctionnelle de secours (`workflow_dispatch` explicite) et jamais comptabilisée comme mesure native.
- **32 bits (`armhf`)** : hors périmètre.

### Matériel modeste

ValaReborn reste utilisable sur des machines à CPU/RAM limités (`x86_64` ou `arm64`) :

- SQLite par défaut (aucun Docker, PostgreSQL ou Redis requis pour démarrer) ;
- aucune chaîne WebAssembly/Clang requise pour les projets SSR ;
- build de développement sobre sans LTO, avec parallélisme borné (`meson compile -C build -j 1` ou `-j 2`, `VR_BUILD_JOBS=1 bash tools/package-deb.sh dist`) ;
- éditeur terminal léger (`editors/vim/`) avec LSP `vala-language-server` facultatif et désactivable, et tests ciblés (`meson test -C build <nom>`).

| Composant | Exigence minimale | Version vérifiée (1.0.0) | Statut |
| --- | --- | --- | --- |
| Vala (`valac`) | `>= 0.56` | `0.56.18` | Requis (compilation) |
| Meson / Ninja | `>= 1.2.0` | `1.7.0` / `1.12.1` | Requis (compilation) |
| GLib / GIO (`gio-2.0`) | `>= 2.70` | `2.84.4` | Requis (exécution) |
| libsoup (`libsoup-3.0`) | `>= 3.0` | `3.6.5` | Requis (exécution) |
| SQLite (`sqlite3`) | `>= 3.35` | `3.46.1` | Requis (exécution) |
| libpq / PostgreSQL | `>= 15` | `17.12` | Facultatif en mono-instance, recommandé en multi-instance |
| OpenSSL (`libcrypto`) | `>= 3.0` | `3.5.10` | Requis (exécution) |
| JSON-GLib (`json-glib-1.0`) | `>= 1.8` | `1.10.6` | Requis (exécution) |
| Redis | `>= 7.0` | `8.0.2` (CI : `7` / local : `8`) | Facultatif (cache, Channels multi-instance, reprise publique) |
| Clang / `wasm-ld` / `wasi-libc` | `>= 17` | `19.1.7` | Facultatif (uniquement pour les composants WebAssembly / Auto) |
| Relais e-mail (`sendmail`) | binaire `-i -t` | compatible `PublicAccountMailer` | Facultatif (vérification/réinitialisation comptes publics) |
| Node.js / Playwright Chromium | `>= 20` | `20.19.2` | Développement / validation CI et site uniquement |

## Dépendances facultatives et modes dégradés

- **PostgreSQL** : non requis pour un projet mono-instance SQLite. Indispensable dès que plusieurs processus écrivent dans la même base (admin, comptes publics, circuits privés, file `JobQueue` multi-workers avec `FOR UPDATE SKIP LOCKED`).
- **Redis** : non requis pour un déploiement mono-instance. Sans Redis, `ChannelGroup` diffuse localement dans le processus courant et `enable_circuit_recovery` n’est pas activé. En cas de perte temporaire de Redis avec reprise activée, la création d’un circuit résumable répond `503` et les sockets actives se ferment en `1011` avec reconnexion exponentielle.
- **Relais e-mail** : `PublicAccountMailer` n’est requis que si l’application délègue la remise de codes par e-mail ; l’application peut aussi brancher un autre canal applicatif.
- **Chaîne WebAssembly / WASI** : non requise pour installer le paquet Debian, compiler une application SSR ou exécuter des circuits serveur interactifs.

## Garanties explicites de reprise et de mise à niveau

| Mécanisme | Comportement garanti en cas de panne ou saturation | Limite explicite |
| --- | --- | --- |
| Circuit serveur ordinaire | État en mémoire locale (max 256 circuits + tickets en attente, ticket valable 30 s). Au-delà : éviction du ticket inutilisé le plus ancien puis HTTP `503`. | Une perte d’instance coupe le circuit ; le rechargement crée un état initial neuf. |
| Circuit public résumable (`r.v1.*`, Redis) | Instantané UTF-8 ≤ 64 Kio persisté dans Redis (TTL 30 min renouvelé à chaque écriture). Après `SIGKILL` d’une instance, la reconnexion sur une autre instance restaure le dernier état confirmé sans recharger la page. | Réservé aux pages publiques sans données personnelles ni effets externes. Les événements non confirmés avant la coupure ne sont pas rejoués. Clé expirée → `1008`. |
| Circuit privé SQL (`p.v1.*`, expérimental) | Session vérifiée et révision optimiste dans une transaction SQL (`DatabaseExecutor`). Après perte d’instance, la reconnexion relit la vérité SQL sur une autre instance. Conflit concurrent → signal `conflict` sans écrasement silencieux. Saturation → fermeture `1011`. | Pas de rejeu automatique d’une mutation en conflit ; formulaire HTML de secours HTTP `409` recommandé. |
| File durable `JobQueue` (`vr_jobs`) | Planification atomique dans la transaction métier, déduplication `(kind, idempotency_key)`, verrouillage `FOR UPDATE SKIP LOCKED` (PostgreSQL) ou `BEGIN IMMEDIATE` (SQLite), reprise automatique des baux expirés (`lease_seconds`), passage en `dead` après `max_attempts`. | Sémantique *au moins une fois* (*at-least-once*) : les gestionnaires doivent rester idempotents. |
| Exécuteur SQL (`DatabaseExecutor`) | Pool borné de travailleurs dédiés hors de la boucle événementielle. Saturation → HTTP `503` + `Retry-After: 1` (et conservation de la saisie dans l’admin). | Aucun partage d’écriture SQLite multi-processus ; utiliser PostgreSQL en multi-instance. |
| Migrations SQL (`vr_migrations`) | Historique versionné transactionnel, prévisualisation lecture seule (`plan_migrations`, `plan_rollback`), dépendances vérifiées (`depends_on`), retour arrière atomique (`rollback_to`), migrations d’évolution additives (`AdminAudit.correlation_migration`, `JobQueue.correlation_migration`). | Les migrations destructives ne sont jamais générées silencieusement ; une sauvegarde préalable reste obligatoire avant toute mise à niveau en production. |

## Politique de versionnement sémantique et gel des API v1.0.0

ValaReborn adopte **SemVer 2.0.0** (`MAJOR.MINOR.PATCH`) à partir de la **1.0.0** :

1. **Surface publique gelée en 1.0.0** :
   - Tous les types, méthodes, propriétés, signaux, énumérations, domaines d’erreur et délégués publics déclarés dans `valareborn.vapi`, à l’exception des API explicitement marquées **expérimentales** dans `AUDIT.md` et `site/content/api.md` (actuellement : reprise privée `add_private_circuit` / `respond_private_page` jusqu’à validation finale en production).
   - Le format de suivi `vr_migrations` et le schéma des tables système (`vr_auth_*`, `vr_public_accounts_*`, `vr_admin_audit`, `vr_jobs`, `vr_media`) : toute évolution en `1.x` est strictement additive et fournie avec une migration dédiée.
   - La syntaxe documentée des pages `.vr` et les sous-commandes de la CLI `valareborn`.
2. **Règles de compatibilité en `1.x`** :
   - `PATCH` (`1.x.y`) : corrections de bogues et de sécurité uniquement, sans changement d’API ni de schéma obligatoire.
   - `MINOR` (`1.y.0`) : ajouts rétrocompatibles d’API, d’options facultatives ou de migrations additives.
   - `MAJOR` (`2.0.0`) : seule version autorisant la suppression d’API dépréciées ou un changement de contrat incompatible.
3. **Politique de dépréciation** :
   - Toute API destinée à être remplacée reçoit l’attribut Vala `[Version (deprecated = true, deprecated_since = "1.y", replacement = "...")]` et une entrée dans `RELEASE-NOTES.md` et `site/content/api.md`.
   - Une API dépréciée reste compilable et fonctionnelle pendant toute la série `1.x` (au minimum deux versions mineures et six mois avant une éventuelle suppression en `2.0.0`).
4. **Audit VAPI finalisé pour le gel 1.0.0** :
   - Suppression des constructeurs publics sans paramètre qui produisaient des instances non initialisées sur `Database`, `AccessPrincipal` et `SchemaColumn`.
   - Exposition en lecture seule de `Model.table_name` et `ManyToMany.table_name` pour l’alignement avec `AccessPolicy` et `AdminAudit`.
   - Gel de `Observability`, `StructuredLogger`, `LogLevel`, `MetricsRegistry`, `AdminAudit.record` et des migrations additives `AdminAudit.correlation_migration` / `JobQueue.correlation_migration`.
