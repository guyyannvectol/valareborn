# ValaReborn

Premier socle d’un framework web en Vala : composants avec modes de rendu,
navigation côté navigateur, export statique, PWA, modèles SQL, administration
et groupes WebSocket. La démonstration n’a pas de JavaScript applicatif ; le
framework embarque le pont JavaScript pour le DOM, WebAssembly et les WebSockets.

## Démarrer

Sous Debian 13 :

```sh
sudo apt install build-essential valac meson ninja-build pkg-config clang lld wasi-libc \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev
meson setup build
meson compile -C build
meson test -C build --print-errorlogs
./build/valareborn-demo serve
```

Ouvrir <http://localhost:8080/mix/>. Les dépendances sont trouvées via
`pkg-config`. Sur une autre distribution, on peut préciser le sysroot WASI
avec `meson setup build -Dwasi_sysroot=/chemin/vers/le/sysroot`.

| URL | Démonstration |
| --- | --- |
| `/` | Compteur qui hérite du mode serveur interactif global. |
| `/mix/` | Quatre modes sur une même page. Le lien depuis l’accueil utilise la navigation côté client. |
| `/auto/` | Sur un profil neuf, le compteur tourne côté serveur. Après la mise en cache du module, recharger pour le voir fonctionner sans WebSocket. |
| `/sans-prerendu/` | Composant serveur interactif dont le HTML est rendu à l’ouverture du WebSocket. |
| `/a-propos/` | SSR statique, avec navigation HTTP complète. |
| `/offline/` | Compteur WebAssembly utilisable hors connexion après activation du service worker sur localhost ou HTTPS. |

```sh
./build/valareborn-demo export dist
python3 -m http.server 8081 --bind 127.0.0.1 --directory dist
```

L’export sert `/a-propos/` et `/offline/` depuis un hébergement statique.
Les routes exportables peuvent contenir du SSR statique et du WebAssembly ;
un composant serveur ou Auto dans une telle route provoque une erreur à l’export.

## Choisir le mode de rendu

Extrait de [`examples/demo.vala`](examples/demo.vala) :

```vala
var app = new ValaReborn.Application ();
app.render_mode = RenderMode.INTERACTIVE_SERVER;

app.add_page ("/auto/", "Auto", () =>
    new ValaReborn.Mount (new Counter ()), RenderMode.INTERACTIVE_AUTO);

app.add_page ("/local/", "WebAssembly", () =>
    new ValaReborn.Mount (new Counter (), RenderMode.INTERACTIVE_WEBASSEMBLY),
    RenderMode.STATIC);
```

Le mode par défaut est `STATIC`. La route peut remplacer ce défaut global.
Un composant peut déclarer son mode via `get_render_mode ()` ; le deuxième
argument de `Mount` permet de le remplacer pour une instance. Sans déclaration,
le composant racine utilise le mode de la route, et chaque enfant hérite de
son parent. Une route explicitement statique force une navigation HTTP complète,
même si sa page contient des composants interactifs autonomes.

Comme dans Blazor, des frères peuvent utiliser des modes distincts sous un
parent statique. Un enfant sous un parent interactif doit rester dans le même
mode. Le prérendu est activé par défaut et peut être désactivé à la racine d’un
sous-arbre interactif (`new Mount (component, mode, false)`). Auto choisit son
hôte au montage : il ne migre pas un composant déjà monté. Dans cette version,
il choisit WebAssembly si le module correspondant est en cache et utilisable ;
sinon il choisit le serveur et télécharge le module en arrière-plan.

Le prototype navigateur compile la vue et la logique du compteur en Vala,
[`examples/counter_logic.vala`](examples/counter_logic.vala), vers C puis
WebAssembly sans GLib côté client. L’interface actuelle expose une vue HTML
UTF‑8 (`vr_view`) et une transition d’état entier (`vr_dispatch`). Elle ne
compile pas encore des composants GObject arbitraires vers le navigateur.

## Administration, base de données et Channels

```sh
VR_ADMIN_PASSWORD='un-mot-de-passe-local' ./build/valareborn-demo serve
```

Ouvrir <http://localhost:8080/admin/> avec l’utilisateur `admin`. L’interface
génère les formulaires CRUD à partir du modèle. Par défaut, les tâches sont
stockées dans `valareborn.db` ; `VR_SQLITE` permet de changer le chemin. Pour
PostgreSQL, fournir `VR_DATABASE_URL` (DSN libpq). Les migrations sont exécutées
dans une transaction et enregistrées dans `vr_migrations`.

`ChannelGroup` relie les WebSockets d’un groupe. Sans Redis, les messages sont
diffusés dans le processus. Avec `VR_REDIS_HOST` et éventuellement `VR_REDIS_PORT`,
le point de terminaison de démonstration `/ws/annonces` diffuse entre instances
via Pub/Sub. Les clients envoient et reçoivent du texte UTF‑8. Pour le voir sur
deux onglets de la démo, exécuter dans leurs consoles :

```js
const channel = new WebSocket(new URL("/ws/annonces", location.href));
channel.onmessage = event => console.log(event.data);
// Une fois les deux connexions ouvertes :
channel.send("Bonjour depuis ValaReborn");
```

Le salon de démo est public et éphémère. Le protocole Redis est utilisé sur
un réseau privé ; `RedisClient` expose aussi un cache UTF‑8 avec expiration.

## Docker Compose et Nginx

Créer un fichier `.env` avec `POSTGRES_PASSWORD` et, pour activer l’administration,
`VR_ADMIN_PASSWORD`. Puis :

```sh
docker compose up --build
```

Nginx écoute sur <http://localhost:8080> et relaie HTTP et WebSocket.
PostgreSQL et Redis restent sur le réseau Compose. Pour une terminaison TLS
externe, transmettre le `Host` public et configurer `VR_ORIGIN` avec l’origine
HTTPS exacte dans `.env`. L’administration utilise HTTP Basic et
doit passer par HTTPS hors du poste local.

## Périmètre de cette version

Le moteur serveur garde les circuits en mémoire ; Redis diffuse les messages
des groupes, pas l’état de rendu des circuits. Le modèle relationnel couvre
les identifiants entiers et les champs texte ; les requêtes, les relations et
les évolutions de schéma avancées passent encore par SQL. L’administration est
mono-compte. Les accès SQL de la démo sont synchrones. Il reste notamment à
généraliser le runtime WebAssembly, ajouter les comptes et permissions
applicatifs, et étendre l’ORM.
