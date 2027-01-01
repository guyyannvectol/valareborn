## Choisir le type d’hébergement

Si l’application ne contient que des routes exportables (SSR et WebAssembly), utilisez [l’export statique](/docs/export-pwa/). Publiez son dossier avec un serveur HTTP qui sert les `index.html` des dossiers, le bon MIME pour WebAssembly et HTTPS. Aucun processus Vala n’a besoin de tourner pour ces pages.

Si vous utilisez le rendu serveur interactif, Auto, une API, une base, des Channels ou l’administration, déployez le binaire et son environnement d’exécution. Gardez la base sur un volume persistant.

## Compiler et lancer sa propre application

Avec le paquet Debian installé, placez-vous dans le projet créé avec
[`valareborn new`](/docs/application/) et compilez-le :

```sh
meson setup build-release --buildtype=release --wrap-mode=nodownload
meson compile -C build-release
PORT=8080 ./build-release/vr-app
```

Le binaire démarre sans le superviseur de développement. Pour utiliser
PostgreSQL, ouvrez la base avec `Database.postgres (dsn)` dans votre
application et utilisez la même configuration pour les migrations,
l’administration et le serveur. Dans une application derrière Nginx,
transmettez l’origine publique exacte à `Application.listen` via
`public_origin`, son troisième argument. Quand Nginx tourne sur le même hôte,
gardez le deuxième argument (`public_bind`) à `false` pour n’écouter que sur
la boucle locale.

## Lancer la démonstration en mono-instance

Ce parcours déploie la démo fournie par ValaReborn. Pour installer la CLI et
créer votre propre application, suivez le [guide du premier projet](/docs/application/).
Depuis le dossier source contenant `compose.yaml` et `Dockerfile`, créez un fichier `.env` privé contenant une valeur forte pour `POSTGRES_PASSWORD`, puis :

```sh
docker compose up -d --build
docker compose ps
docker compose logs app
```

La pile démarre une instance de l’application (`app`), PostgreSQL 17 et
Redis 7. `compose.yaml` monte `deploy/nginx.conf` dans Nginx. Ouvrez
<http://localhost:8080/> et cliquez sur **Incrémenter** : Nginx relaie la
page et son WebSocket vers `app`. `VR_HTTP_PORT` modifie le port publié sur
la boucle locale ; PostgreSQL et Redis restent sur le réseau des conteneurs.
Le volume `pgdata` contient les données. Les migrations s’appliquent au
démarrage.

Créez un compte admin avec la configuration Compose :

```bash
IFS= read -r -s -p 'Mot de passe admin (12 caractères minimum) : ' password
printf '\n'
printf '%s\n' "$password" | docker compose run --rm -T app account bootstrap admin
unset password
```

## Lancer la démonstration en multi-instance

Utilisez le même `.env` et ajoutez `compose.multi.yaml` aux commandes Compose :

```sh
docker compose -f compose.yaml -f compose.multi.yaml up -d --build
docker compose -f compose.yaml -f compose.multi.yaml ps
docker compose -f compose.yaml -f compose.multi.yaml exec nginx nginx -t
```

La surcharge `compose.multi.yaml` monte `deploy/nginx.multi.conf` à la place
de `deploy/nginx.conf`. `app` et `app2` utilisent une seule base PostgreSQL,
persistée dans `pgdata`, et un seul Redis. Seul Nginx publie un port, sur la
boucle locale. Les visites sans cookie sont réparties à tour de rôle.
Le cookie de session `vr_instance` sert ensuite à orienter HTTP et
`/ws/annonces` sans dépendre de l’IP du visiteur. Une page interactive ordinaire
contient un ticket à usage unique dont le préfixe identifie son instance ;
Nginx envoie `/_vr/socket` à cette instance,
même si un autre onglet a entre-temps changé le cookie. Pour une application
propre, configurez l’équivalent avec `Application.set_circuit_instance` et
les mêmes identifiants dans le proxy. La configuration fournie utilise Nginx
Open Source 1.28 et le DNS interne de Docker ; les noms sont résolus de
nouveau quand des conteneurs sont recréés.

Gardez les deux `-f` pour les commandes d’administration et d’arrêt de cette
pile. Pour revenir à une instance avec la même base, utilisez
`docker compose up -d --build --remove-orphans`.

### Vérifier les deux instances

Le test automatisé démarre des piles Compose isolées. Il vérifie d’abord
le déploiement mono-instance, puis Chromium vérifie l’affinité des pages et
des WebSockets sur `app` et `app2`, en HTTP direct et derrière un terminateur
TLS local. Il vérifie aussi la diffusion Redis entre instances, le rejet
des origines non autorisées, la reprise de `/reprise/` après bascule et
l’ouverture d’un nouveau circuit ordinaire après l’arrêt d’une instance.
Le test couvre aussi l’arrêt de Redis et l’expiration d’un instantané :

```sh
python3 tools/validate-release.py --compose-only
```

Le test requiert Node.js/npm et OpenSSL. Si les dépendances système de
Chromium manquent, ajoutez `--install-browser-deps`.

Pour vérifier manuellement :

1. Ouvrez `http://localhost:8080/` dans deux profils Chromium indépendants,
   avec l’onglet Réseau déjà ouvert. Cherchez deux documents dont les
   en-têtes `X-VR-Upstream` diffèrent ; utilisez un autre profil vierge si
   nécessaire. Dans chaque profil, vérifiez que le `101` de `/_vr/socket`
   indique la même instance que le document. Cliquez sur le compteur du
   premier : le second garde sa valeur. Dans le premier profil, suivez le
   lien **Modes mixtes**, vérifiez le nouveau document et le nouvel upgrade,
   puis cliquez sur le compteur **Serveur interactif**.
2. Dans un profil vierge, bloquez `*/_vr/counter.wasm*` dans l’onglet Réseau
   (pour empêcher son préchargement), puis ouvrez `/auto/`. Vérifiez que le
   compteur répond après le `101` de `/_vr/socket` et que l’en-tête du
   WebSocket correspond à celui du document.
3. Dans les deux profils routés vers des instances différentes, ouvrez le
   salon depuis les consoles :

   ```js
   const channel = new WebSocket(new URL("/ws/annonces", location.href));
   channel.onmessage = event => console.log(event.data);
   ```

   Dans l’onglet Réseau, comparez les `X-VR-Upstream` des deux handshakes
   `101`. Quand les deux connexions sont ouvertes, exécutez
   `channel.send("Bonjour de l’autre instance")` dans une console et vérifiez
   sa réception dans l’autre : la diffusion traverse Redis.
4. Après avoir incrémenté le compteur sur le profil routé vers `app2`,
   exécutez `docker compose -f compose.yaml -f compose.multi.yaml stop app2`.
   Le WebSocket de ce profil se ferme. Rechargez `/` sans effacer le cookie :
   le document et son `101` doivent maintenant indiquer `app`, et le compteur
   repart de son état initial. Nginx remplace le cookie par `app` lors de la
   réponse HTTP. Ce circuit ordinaire ne conserve pas son état. Avec
   `/reprise/`, le navigateur retrouve sur l’autre instance la dernière
   valeur sauvegardée dans Redis sans recharger la page. Pour rétablir `app2`,
   utilisez `docker compose -f compose.yaml -f compose.multi.yaml start app2`.
5. Pour vérifier aussi le parcours HTTPS, configurez le proxy TLS ci-dessous,
   puis reprenez la première vérification depuis l’origine HTTPS dans deux
   profils vierges. Comparez chaque document à son upgrade `wss://` et
   vérifiez que le cookie `vr_instance` porte l’attribut `Secure`.

## Relayer HTTPS et WebSocket avec Nginx

Le proxy public termine TLS et transmet le `Host` du visiteur. Définissez `VR_ORIGIN=https://app.example.com` (sans barre finale) dans `.env` et redémarrez le conteneur applicatif avec cette configuration. C’est l’origine utilisée pour les WebSockets et les formulaires ainsi que pour marquer les cookies d’administration `Secure`.

Sur Nginx 1.25.1+ avec le module HTTP/2, ajoutez `http2 on;` dans le
`server` qui écoute en TLS. Cette négociation concerne le client et Nginx ;
l’exemple conserve HTTP/1.1 vers l’application pour les requêtes relayées
et l’upgrade WebSocket.

Ajoutez une `map` au niveau `http` du Nginx public (réutilisez une variable d’upgrade existante si elle a le même comportement) :

```nginx
map $http_upgrade $vr_connection {
    default upgrade;
    '' close;
}
```

Dans le `server` HTTPS du domaine, transmettez l’upgrade et conservez le chemin d’origine :

```nginx
proxy_http_version 1.1;
proxy_set_header Host $http_host;
proxy_set_header X-Forwarded-Proto $scheme;
proxy_set_header Upgrade $http_upgrade;
proxy_set_header Connection $vr_connection;

location = /_vr/socket {
    access_log off;
    error_log stderr crit;
    proxy_read_timeout 75s;
    proxy_pass http://127.0.0.1:8080;
}
location /ws/ {
    proxy_read_timeout 75s;
    proxy_pass http://127.0.0.1:8080;
}
location / {
    proxy_pass http://127.0.0.1:8080;
}
```

Le ticket de rendu apparaît dans l’URL de `/_vr/socket`, d’où la désactivation
du journal d’accès et la limitation du journal d’erreurs à cet emplacement.
Validez avec `nginx -t`, rechargez la configuration, puis vérifiez la page,
un clic interactif, l’admin et les groupes que vous utilisez.

Conservez l’en-tête `Origin` envoyé par le navigateur : une origine
différente de `VR_ORIGIN` doit recevoir `403` sur l’upgrade. Le proxy TLS fixe
`X-Forwarded-Proto` à `https`, ce qui ajoute `Secure` au cookie d’affinité
de `compose.multi.yaml`. Si `VR_HTTP_PORT` a changé, adaptez les
`proxy_pass` de l’exemple en conséquence.

### Déclarer explicitement les proxys de confiance (`TrustedProxies`)

Dans la démo, `VR_TRUSTED_PROXIES=loopback` convient si seul un proxy local
peut joindre l’application. Sinon, indiquez les pairs TCP réels, par exemple
`VR_TRUSTED_PROXIES=192.0.2.10,2001:db8:42::/64`. Transmettez la variable au
processus ou au conteneur. La démo partage cette politique entre `Application`
et `SecurityHeaders`. Le proxy frontal doit écraser les en-têtes transmis par
le visiteur (`X-Forwarded-For` et `X-Forwarded-Proto`).

Pour empêcher un client non fiable de forger `X-Forwarded-For` (contournement
de `RateLimiter`) ou `X-Forwarded-Proto: https` (forçage de HSTS / `Secure`),
déclarez explicitement vos proxys inverses avec `TrustedProxies` (adresses IP
et préfixes CIDR IPv4/IPv6, avec le raccourci `TrustedProxies.loopback ()` pour
`127.0.0.0/8` et `::1/128`) :

```vala
var proxies = TrustedProxies.loopback ();
proxies.add ("10.0.0.0/8"); // réseau privé de votre répartiteur si nécessaire

app.trusted_proxies = proxies;
var headers = new SecurityHeaders.strict (false);
headers.trusted_proxies = proxies;
app.security_headers = headers;

var limiter = new RateLimiter (60, 60);
limiter.trusted_proxies = proxies;
```

Lorsque `trusted_proxies` est défini, `X-Forwarded-For` est parcouru **de droite
à gauche** jusqu’au premier saut non fiable et tout en-tête `X-Forwarded-*`
provenant d’un pair TCP hors liste est ignoré. Sans `trusted_proxies` (`null`),
le comportement historique (`trust_forwarded_for` / `trust_forwarded_proto`)
reste inchangé.

`client_header_buffer_size` et `large_client_header_buffers` contrôlent
la lecture des en-têtes côté Nginx ; en HTTP/1.1, un champ doit tenir dans
un seul grand tampon. `client_max_body_size` contrôle le corps de la requête.
libsoup n’expose pas de propriété publique `Soup.Server` pour régler une
limite d’en-têtes. Validez vos limites avec les versions et les paramètres
déployés sur le trajet entier (HTTP/1.1 et HTTP/2 côté client si activés).

## Redémarrages et plusieurs instances

Pour une installation native, lancez le binaire avec un superviseur de services et un compte de service. Configurez la base, le port et l’origine via [l’environnement](/docs/configuration/). Sauvegardez la base avant une mise à niveau, et n’utilisez pas l’effacement des volumes Compose comme méthode de redémarrage.

Par défaut, une instance conserve en mémoire ses tickets et ses circuits de rendu.
Elle peut garder jusqu’à **256 circuits actifs et tickets en attente au
total**. Un ticket est valable 30 secondes et ne sert qu’une fois. À la
limite, un nouveau rendu interactif évince le ticket inutilisé le plus
ancien ; si les 256 places sont prises par des circuits actifs, l’instance
répond `503 Serveur occupé`.

Derrière un répartiteur, la requête HTTP et son upgrade WebSocket doivent
atteindre la même instance. Un redémarrage coupe les circuits actifs de cette
instance. Le rechargement ouvre un nouveau circuit avec son état initial ;
Redis sert à la diffusion de groupes et au cache.

### Reprendre un circuit privé depuis SQL

L’exemple des comptes inscrit un circuit `packing-v1` avec
`add_private_circuit`. Toutes les instances doivent connaître le même arbre
de composants et accéder aux mêmes sessions et commandes. Utilisez une base
PostgreSQL commune en environnement distribué. Déployez le runtime et la
règle Nginx pour les tickets `p.v1` sur chaque instance. Ne journalisez
jamais les paramètres de l’URL WebSocket.

Après contrôle de l’origine et du ticket lié au cookie, le serveur vérifie
le compte en base à la connexion et à chaque opération. Le chargeur Vala
applique les permissions métier et construit les vues dans `DatabaseExecutor`.
Si la révision SQL a changé, le navigateur affiche l’état courant et invite
à réessayer. Une modification réussie apparaît après validation de la transaction.

En cas de coupure, le navigateur relit la commande sans renvoyer le clic.
Vérifiez les valeurs avant toute nouvelle action. Une panne Redis est sans
effet sur ce parcours. En cas d’indisponibilité SQL ou de saturation du pool,
le serveur ferme la connexion avec `1011` et le navigateur retente la lecture.
Une session invalide entraîne `1008` à la prochaine opération et arrête les
tentatives. Un onglet inactif conserve son dernier affichage.

### Activer la reprise d’une page publique

Appelez `app.enable_circuit_recovery (redis, "mon-app-v1")` et enregistrez
la page avec `app.add_resumable_page`. Les instances doivent partager Redis
et le même identifiant de déploiement. Changez cet identifiant si l’arbre
de composants ou leurs instantanés deviennent incompatibles.

Chaque composant serveur de la page implémente `save_circuit_state()` et
`restore_circuit_state()`. Chaque état est une chaîne UTF-8 ; l’instantané
complet, métadonnées comprises, est limité à 64 Kio. La fabrique reconstruit
le même arbre à partir de zéro. Un gestionnaire d’événement ne doit modifier
que l’état du circuit (aucune écriture en base, aucun envoi d’e-mail ou autre
effet externe) et doit le laisser intact s’il renvoie `false`. Réservez ce parcours aux
pages publiques, sans données personnelles ni secrets : le ticket du
WebSocket donne accès à l’état. Le proxy doit acheminer les tickets
`r.v1.…` vers n’importe quelle instance compatible et ne pas les journaliser.
La démo expose un compteur sur `/reprise/` quand Redis est configuré.

Après la perte d’une instance, l’onglet reconnecte son WebSocket et retrouve
le dernier état écrit dans Redis, sans rechargement. Les événements non
confirmés peuvent être perdus et le navigateur ne les rejoue pas. Chaque
connexion et écriture acceptée renouvelle l’expiration (30 minutes par défaut) ;
une connexion inactive ne renouvelle pas ce délai.

Si Redis est indisponible, la création d’un circuit répond HTTP `503`.
Lors d’une reconnexion ou d’une écriture en cours de circuit, le WebSocket
se ferme avec le code `1011` et l’onglet réessaie avec un délai croissant.
Si la clé expire pendant une connexion, la prochaine écriture ferme d’abord
le WebSocket avec `1011`. Quand une reconnexion ne trouve plus l’état (clé
expirée ou données Redis perdues), le WebSocket se ferme avec `1008` et
l’onglet cesse de réessayer : rechargez la page pour créer un nouveau circuit.

Pour plusieurs processus qui écrivent dans une base commune, privilégiez
PostgreSQL. Le pool ne coordonne pas les écritures SQLite entre processus.
Budgétez les connexions de chaque processus : jusqu’à `VR_DB_WORKERS` pour
la démo, plus sa connexion synchrone et les tâches de maintenance.

## Dépendances facultatives

ValaReborn distingue son socle serveur minimal des services optionnels activés selon l’architecture visée :

| Dépendance facultative | Quand l’activer | Comportement si absente |
| --- | --- | --- |
| **PostgreSQL (`libpq`, ≥ 15, testé 17.12)** | Multi-instance, concurrence d’écriture SQL, `JobQueue` multi-workers (`FOR UPDATE SKIP LOCKED`), gros volumes. | SQLite intégré (`sqlite3`) assure le stockage local mono-instance. |
| **Redis (≥ 7.0, testé 7 et 8.0.2)** | Cache partagé (`RedisClient`), diffusion `ChannelGroup` entre processus, reprise des circuits publics (`enable_circuit_recovery`). | `ChannelGroup` reste local au processus ; pas de reprise Redis inter-instances. |
| **Relais e-mail (`PublicAccountMailer`)** | Envoi des codes de vérification et réinitialisation de mot de passe des comptes publics via un binaire compatible `sendmail -i -t`. | L’application choisit un autre canal de remise (file `JobQueue`, API tierce ou sortie locale en test). |
| **WebAssembly / WASI (`clang`, `wasm-ld`, `wasi-libc`)** | Pages ou composants `InteractiveWebAssembly` / `InteractiveAuto`. | Non requis pour installer le `.deb`, compiler une application SSR ou exécuter des circuits serveur interactifs. |

## Observabilité, corrélation et supervision

Chaque requête HTTP reçue par `Application` résout un identifiant de corrélation `X-Request-ID` (repris s’il est valide sur 1 à 128 caractères sûrs, sinon généré par UUID) et le renvoie en en-tête de réponse. Cet identifiant se propage automatiquement :

- sur `HttpRequest.correlation_id` et dans le contexte du thread courant (`Observability.current_correlation_id()`) ;
- sur les travaux asynchrones `DatabaseExecutor` exécutés dans les threads SQL ;
- dans les entrées `AdminAudit` (`vr_admin_audit.correlation_id`, filtrables via `AdminAudit.list(..., correlation_id)`) ;
- dans les tâches `JobQueue` (`vr_jobs.correlation_id`, filtrables via `JobQueue.find_by_correlation`) et jusqu’aux tâches enchaînées exécutées par les travailleurs ;
- sur les événements des circuits interactifs publics, résumables et privés sous la forme `<id>:e<n>`.

Activez la journalisation JSON structurée avec `StructuredLogger` (`app.enable_observability(logger)`, `executor.logger = logger`, `job_queue.logger = logger`) et exposez un point Prometheus unique avec `MetricsRegistry` ou `app.format_metrics(executor, job_queue, database)`. Réservez ce point à un réseau privé ou protégez-le par `AccessPolicy` (ou par le proxy Nginx).

## Sauvegarde et restauration

Effectuez une sauvegarde vérifiée **avant toute mise à niveau de schéma ou de version** :

1. **Base SQLite** : utilisez la sauvegarde en ligne cohérente `db.backup_sqlite("/chemin/sauvegarde.sqlite")` (qui s’appuie sur `VACUUM INTO` et évite les copies partielles en cours d’écriture). Restaurez après arrêt du processus applicatif en remplaçant le fichier SQLite, puis vérifiez l’intégrité avec `sqlite3 base.sqlite "PRAGMA integrity_check;"`.
2. **Base PostgreSQL** : utilisez `pg_dump --format=custom --no-owner --file=app-$(date +%F).dump "$VR_DATABASE_URL"`. Restaurez sur une base vierge avec `pg_restore --clean --if-exists --no-owner --dbname="$VR_DATABASE_URL" app.dump`, puis contrôlez `SELECT version FROM vr_migrations ORDER BY version;`.
3. **Sauvegarde logique portable (`DatabaseBackup`)** : `DatabaseBackup.capture(db, models, relations)` produit un instantané JSON portable entre SQLite et PostgreSQL. `DatabaseBackup.restore(db, models, relations, json)` restaure les tables dans une transaction et resynchronise automatiquement les séquences d’identité PostgreSQL (`setval`).
4. **Stockage de médias (`MediaStore` / `LocalMediaBackend`)** : sauvegardez le répertoire `root_directory` (clés shardées `<2 hex>/<64 hex>`) conjointement avec la base contenant `vr_media` (`rsync -a --delete` ou snapshot de volume). Après restauration, exécutez `media_store.cleanup_orphans(db)` pour éliminer d’éventuels fichiers `.tmp-*` ou orphelins non référencés en base.

Testez régulièrement la procédure de restauration sur un environnement isolé avant de la considérer valide.

## Matrice de compatibilité et garanties de reprise

Plateformes de référence vérifiées en 1.10.0 : **Debian 13 (trixie) `amd64` et `arm64` (`aarch64`)** avec Vala `0.56.18`, Meson `1.7.0`, GLib `2.84.4`, libsoup `3.6.5`, SQLite `3.46.1`, PostgreSQL `17.12`, OpenSSL `3.5.10`, JSON-GLib `1.10.6`, Redis `7` / `8.0.2` et Clang/LLD `19.1.7` (facultatif). `armhf` 32 bits reste hors périmètre.

- **Circuit serveur ordinaire** : état en mémoire uniquement ; perte d’instance → nouvel état au rechargement ; saturation (256 circuits actifs) → HTTP `503`.
- **Circuit public résumable Redis (`r.v1.*`)** : instantané ≤ 64 Kio, TTL 30 min renouvelé à chaque mutation ; perte d’instance (`SIGKILL`) → reconnexion transparente sur une autre instance sans rechargement ; perte Redis → `503`/`1011` ; expiration → `1008`.
- **Circuit privé SQL (`p.v1.*`, stable)** : session vérifiée et révision optimiste SQL ; perte d’instance → relecture SQL sur une autre instance ; conflit concurrent (avant ou pendant `save`) → notification `conflict` sans écrasement silencieux ; révocation de session ou de politique → `1008` ; saturation → `1011`.
- **File `JobQueue` (`vr_jobs`)** : durabilité transactionnelle après commit, idempotence par clé, verrouillage `FOR UPDATE SKIP LOCKED` (PostgreSQL) / `BEGIN IMMEDIATE` (SQLite), reprise automatique des baux expirés et passage en `dead` après épuisement des tentatives.

Pour les détails complets de versionnement SemVer 2.0.0 et de dépréciation en série `1.x`, consultez `COMPATIBILITY.md` à la racine du dépôt.
