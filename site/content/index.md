## Qu’est-ce que ValaReborn ?

ValaReborn est un framework web complet écrit en Vala (API publique stable **SemVer 2.0.0** à partir de la **1.0.0**). Une application enregistre des routes et produit des arbres de composants `.vr` ou Vala. Pour chaque arbre, le framework sert du HTML, garde l’état interactif sur le serveur ou exécute un module WebAssembly dans le navigateur.

Vala est compilé en C par `valac`. Le serveur utilise GLib et libsoup. Le navigateur charge le runtime JavaScript fourni par le framework pour gérer le DOM, les WebSockets et WebAssembly. Le compteur de démonstration n’a pas de JavaScript applicatif à écrire.

## Par où commencer ?

1. [Créer votre premier projet](/docs/application/) sur Debian 13.
2. [Adapter l’installation à votre système](/docs/installation/), [configurer votre éditeur](/docs/editeurs/) et [écrire un premier composant](/docs/premier-composant/).
3. [Comparer les modes de rendu](/docs/rendu/), [tester l’application](/docs/validation/) et [préparer le déploiement](/docs/deploiement/).

Pour une application avec des données, continuer avec [les modèles SQL et les migrations](/docs/donnees/), puis [l’administration](/docs/administration/). Pour des messages entre clients, voir [Channels et Redis](/docs/channels/).

## Périmètre du framework

- **Vues et composants `.vr` :** HTML déclaratif, `@if`/`@else`/`@endif`, `@foreach`, liaison bidirectionnelle `@bind` validée par `FormSchema`, layouts à slots, clés stables (`Mount.keyed`), cycle de vie synchrone et asynchrone (`on_mount`, `on_mount_async`, `on_unmount`), prérendu, navigation assistée, export statique et PWA.
- **Interactivité :** circuits serveur (avec reprise Redis optionnelle pour les pages publiques), ou modules WebAssembly compilés pour une interface d’exécution dédiée. Les objets GObject du serveur ne sont pas compilés automatiquement vers le navigateur.
- **Données et migrations :** ORM composable (`Query`, filtres `OR`/`NOT`/`IN`/`BETWEEN`/`ILIKE`/sous-requêtes, tri multi-colonnes `SortOrder`, agrégats avec `HavingFilter`), relations multi-niveaux et `ManyToMany`, migrations planifiables et réversibles (`plan_migrations`, `rollback_to`, `DatabaseBackup`) sur SQLite ou PostgreSQL.
- **Administration, comptes et autorisation :** back-office généré, actions groupées atomiques (`AdminBulkAction`), journal corrélé (`AdminAudit`), comptes admin et publics séparés, politique transversale `AccessPolicy` partagée entre HTTP, circuits privés, médias et administration, exécuteur SQL hors boucle (`DatabaseExecutor`).
- **Tâches, médias, i18n et observabilité :** file durable `JobQueue`, stockage de médias privés `MediaStore`, internationalisation `MessageCatalog`/`I18n`, corrélation `X-Request-ID`, journaux JSON `StructuredLogger` et export Prometheus unifié `MetricsRegistry`.
- **Temps réel :** groupes WebSocket locaux ou reliés par Redis Pub/Sub (`ChannelGroup`), cache Redis (`RedisClient`) et reprise Redis des circuits publics (`enable_circuit_recovery`).

Ce site utilise ValaReborn : ses composants Vala, disponibles dans le [code source du site](https://github.com/guyyannvectol/valareborn/tree/feat/release-candidate/site), sont exportés en pages statiques. Le projet fournit une bibliothèque statique Meson, un générateur de projet et une démonstration. La [référence API](/docs/api/) expose les signatures de la révision utilisée pour construire ce site.
