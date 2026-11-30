# ValaReborn

Premier socle d’un framework web en Vala : composants avec modes de rendu,
navigation côté navigateur, export statique, PWA, modèles SQL, administration
et groupes WebSocket. La démonstration n’a pas de JavaScript applicatif ; le
framework embarque le pont JavaScript pour le DOM, WebAssembly et les WebSockets.

## Démarrer

Sous Debian 13 :

```sh
sudo apt install build-essential valac meson ninja-build pkg-config clang lld wasi-libc \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev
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

## Développer avec rechargement automatique

Depuis le dossier du projet sous Linux, après avoir installé les dépendances
ci-dessus et `python3` :

```sh
meson setup build  # à faire une fois
meson compile -C build
./build/valareborn-demo dev
```

Ouvrir <http://localhost:8082/mix/>. `PORT=9000 ./build/valareborn-demo dev`
change le port. Le serveur de développement écoute uniquement en boucle locale.
`Ctrl+C` l’arrête, ainsi que la compilation éventuellement en cours. Lancer
une seule session dev par dossier de build et laisser cette session piloter
Meson pendant les modifications.

Chaque onglet dev reçoit les changements sur un WebSocket dédié. Au repos,
le navigateur n’interroge pas le serveur. Si la connexion est coupée pendant
un redémarrage, elle se rétablit automatiquement.

- **CSS (`web/style.css`) :** la feuille est remplacée dans l’onglet après
  son chargement, sans compilation ni navigation. L’état des composants et
  les connexions restent en place.
- **Vala et autres assets embarqués :** les sauvegardes dans `src/`, `examples/`
  et `web/` ainsi que les changements de configuration Meson à la racine
  déclenchent une compilation incrémentale. Meson ne refait que les cibles
  requises. Si une sauvegarde arrive pendant la compilation, le résultat
  intermédiaire est écarté ; Meson repart alors de sorties propres avant la
  prochaine publication. Un binaire modifié est démarré automatiquement,
  puis les onglets rechargent la page dès qu’il répond. Le compteur
  WebAssembly partage son code Vala avec le serveur : une édition de ce code
  suit aussi ce parcours.
- **État lors d’un redémarrage :** le rechargement complet recrée les
  WebSockets de rendu et remet à zéro les circuits serveur, y compris
  Auto monté côté serveur, ainsi que l’état DOM non sauvegardé (p. ex.
  les saisies). Les données persistées en base sont conservées. Le compteur
  WebAssembly (y compris Auto monté côté navigateur) retrouve son entier
  si son identité et son schéma restent compatibles. Pour un composant
  WebAssembly, définir `Mount.dev_state_key` avec une valeur unique et
  stable dans la page, p. ex. `"panier:v1"`, et changer le suffixe si l’état
  change de sens ou de format. La restauration utilise `sessionStorage`
  dans le même onglet. Il s’agit d’un redémarrage avec restauration
  d’état, sans remplacement du code natif à chaud. Les WebSockets ouverts
  par un client de Channels, p. ex. `/ws/annonces`, sont à rouvrir par ce client.
- **Erreur de compilation :** la version en service continue de répondre
  et le diagnostic apparaît dans le terminal et dans la page, même en SSR
  statique. Corriger et sauvegarder suffit ; aucune commande à relancer.

En développement, la PWA n’est pas installée et un service worker de cette
démo déjà présent sur cette origine est désinscrit. Les modules WebAssembly
sont versionnés et chargés depuis le réseau, sans le cache persistant de
production. Une première visite Auto utilise le serveur si aucun module
n’est prêt ; un nouveau montage dans le même document peut choisir le
module déjà préparé. Un composant monté conserve son hôte tant qu’il reste
monté. `serve` et `export` utilisent les règles et caches de production.

Pour vérifier le parcours sur `/mix/`, incrémenter les compteurs et modifier
`web/style.css` : ils doivent garder leur valeur sans navigation. Modifier
ensuite la vue ou l’incrément de `examples/counter_logic.vala`, introduire
une erreur Vala, puis la corriger. La version valide doit fonctionner
pendant l’erreur. Les routes `/a-propos/`, `/sans-prerendu/`, `/offline/`
et `/auto/` permettent de vérifier les mêmes transitions par mode.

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

Créer le premier administrateur depuis un shell Bash, puis démarrer la démo :

```bash
IFS= read -r -s -p 'Mot de passe admin (12 caractères minimum) : ' password; printf '\n'
printf '%s\n' "$password" | ./build/valareborn-demo account bootstrap admin
unset password
./build/valareborn-demo serve
```

Ouvrir <http://localhost:8080/admin/> et se connecter avec le compte `admin`.
Créer un projet sur <http://localhost:8080/admin/projects/>, puis lui associer
une tâche. Les formulaires sont générés à partir des modèles :
la tâche affiche un choix Oui/Non pour son statut et suggère des projets. Les
listes se filtrent sur une valeur exacte (par exemple `Terminée` vaut `1` ou `0`).
Un projet référencé par une tâche ne peut pas être supprimé.

`account bootstrap` crée l’unique superutilisateur, avec toutes les permissions.
Pour un autre compte, utiliser `account create IDENTIFIANT`, avec le même mode
de saisie du mot de passe sur l’entrée standard. Le compte démarre sans
permissions. Par exemple, pour donner à `lecteur` un accès en lecture aux tâches :

```sh
./build/valareborn-demo account grant lecteur tasks.view
./build/valareborn-demo account revoke lecteur tasks.view
```

Les permissions sont `tasks.view`, `tasks.create`, `tasks.update`, `tasks.delete`
et leurs équivalents `projects.*`. Pour utiliser les formulaires d’un modèle,
octroyer `view` et les droits d’écriture voulus. Une modification de permission
s’applique à la requête suivante, même si le compte est déjà connecté. Les
suggestions de projets nécessitent `projects.view`. Le bouton « Se déconnecter »
révoque la session en base.

Les mots de passe sont salés et hachés par PBKDF2-HMAC-SHA-256 (600 000
itérations via OpenSSL). Les sessions ont une durée de huit heures et utilisent un
cookie `HttpOnly`, `SameSite=Lax` et `Secure` en HTTPS. Les formulaires de
connexion, de déconnexion et de modification exigent un jeton CSRF et une
requête de la même origine.

Par défaut, les données sont stockées dans `valareborn.db` ; `VR_SQLITE` permet
de changer le chemin. Pour PostgreSQL, fournir `VR_DATABASE_URL` (DSN libpq).
Utiliser la même configuration pour les commandes `account`, `migrate` et `serve`.
Les migrations sont appliquées au démarrage ou séparément avec
`./build/valareborn-demo migrate`. Elles sont transactionnelles et enregistrées
dans `vr_migrations`. La migration 4 ajoute les tables de comptes, permissions
et sessions sans modifier les tâches, les projets ni leurs liens. Pour une base
antérieure aux relations, les anciennes tâches reçoivent le statut « non
terminée » et restent sans projet. Si l’admin utilisait `VR_ADMIN_PASSWORD`,
créer le compte persistant avec `account bootstrap` après la mise à niveau.

Dans une application, ajouter `AuthStore.migration(n)` après les migrations
existantes, créer un `AuthStore` avec la base migrée, puis partager un `AdminAuth`
entre les appels à `mount_admin` sous un même préfixe. Monter la page d’accueil
de l’administration à ce préfixe : c’est la destination après connexion.

L’ORM accepte `TextField`, `IntegerField` (entier signé 64 bits), `BooleanField`
et `ForeignKey` (relation facultative si déclarée nullable). Exemple en Vala :

```vala
var projects = new Model ("projects", "Projets", { new TextField ("name", "Nom") });
var tasks = new Model.with_fields ("tasks", "Tâches", {
    new TextField ("title", "Titre"),
    new BooleanField ("done", "Terminée"),
    new ForeignKey ("project_id", "Projet", projects, true)
});
// Sur une base neuve, créer la table parent avant la table qui la référence.
db.migrate ({ projects.create_table (1), tasks.create_table (2) });

int64 project_id = projects.insert (db, { "Refonte" });
tasks.insert (db, { "Maquette", "0", project_id.to_string () });
var open_tasks = tasks.list (db, 20, 0, {
    new EqualFilter ("project_id", project_id.to_string ()),
    new EqualFilter ("done", "0")
});
```

Les valeurs CRUD sont fournies dans l’ordre des champs. Les paramètres utilisent
`null` pour SQL `NULL` et `"0"`/`"1"` pour les booléens sur les deux bases.
À la lecture, `Row.get_integer()` et `Row.get_boolean()` accèdent aux valeurs
typées. `EqualFilter` lie les paramètres et combine les filtres par `AND` ;
une valeur `null` recherche les lignes dont la colonne est `NULL`. Les
migrations déjà publiées doivent conserver leur SQL, même lorsque les modèles
évoluent.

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

Créer un fichier `.env` avec `POSTGRES_PASSWORD`, puis démarrer les services :

```sh
docker compose up --build
```

Dans un second terminal, créer le compte sur la base PostgreSQL de Compose :

```bash
IFS= read -r -s -p 'Mot de passe admin : ' password; printf '\n'
printf '%s\n' "$password" | docker compose run --rm -T app account bootstrap admin
unset password
```

Nginx écoute sur <http://localhost:8080> et relaie HTTP et WebSocket.
PostgreSQL et Redis restent sur le réseau Compose. Pour une terminaison TLS
externe, transmettre le `Host` public et configurer `VR_ORIGIN` avec l’origine
HTTPS exacte dans `.env` afin que les formulaires valident cette origine et que
les cookies portent l’attribut `Secure`. Utiliser HTTPS hors du poste local.

## Périmètre de cette version

Le moteur serveur garde les circuits en mémoire ; Redis diffuse les messages
des groupes, pas l’état de rendu des circuits. Les jointures, les relations
plusieurs-à-plusieurs et les évolutions de schéma avancées passent encore par
SQL. Les accès SQL et la vérification des mots de passe sont synchrones.
Il reste notamment à généraliser le runtime WebAssembly et à étendre les
requêtes relationnelles.
