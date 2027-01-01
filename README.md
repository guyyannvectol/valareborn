# ValaReborn

Framework web en Vala réunissant des composants déclaratifs `.vr` avec quatre
modes de rendu (`Static`, `InteractiveServer`, `InteractiveWebAssembly`,
`InteractiveAuto`), un routeur HTTP, des formulaires validés, l’export statique
et PWA, un ORM relationnel SQLite/PostgreSQL avec migrations planifiables, une
administration et des comptes avec autorisation transversale `AccessPolicy`,
une file de tâches durables (`JobQueue`), le stockage de médias (`MediaStore`),
l’internationalisation (`I18n`), des groupes WebSocket (Channels) et une
observabilité corrélée (`X-Request-ID`, journaux JSON structurés et Prometheus).
La démonstration n’a pas de JavaScript applicatif ; le framework embarque le
pont JavaScript pour le DOM, WebAssembly et les WebSockets.
Voir [COMPATIBILITY.md](COMPATIBILITY.md) pour la matrice Debian 13 et la
politique de stabilité **SemVer 2.0.0** de la version **1.0.0**.

## Premier projet sur Debian 13 (`amd64` et `arm64`)

Dans les [versions GitHub](https://github.com/guyyannvectol/valareborn/releases),
téléchargez le paquet `.deb` correspondant à votre architecture (`amd64` ou
`arm64`). Dans un dossier qui ne contient que ce paquet ValaReborn,
installez-le ainsi :

```sh
sudo apt update
sudo apt install "./valareborn_*_$(dpkg --print-architecture).deb"
```

Dans votre dossier de travail :

```sh
valareborn new mon-app
cd mon-app
valareborn run
```

Pour lancer les tests d’intégration en Vala générés dans `tests/app_test.vala`
(`ValaReborn.Testing`), vérifier les pages `.vr` ou ajouter une nouvelle page :

```sh
valareborn test
# ou un test ciblé / parallélisme borné sur matériel modeste :
valareborn test app -j 1
valareborn check
valareborn add-page a_propos --title "À propos"
```

Le paquet Debian embarque également le plugin Vim/Neovim et le serveur LSP
léger `.vr` (`/usr/share/valareborn/vim`, chemin affiché par
`valareborn vim-path`).

Ouvrez l’adresse affichée (par défaut <http://127.0.0.1:8080/>), puis essayez
le formulaire. L’application utilise la bibliothèque installée et ne requiert
ni Clang, ni `wasm-ld`, ni sysroot WASI.

Si le port est occupé, utilisez `PORT=9000 valareborn run`.

### Pages `.vr` et rechargement automatique

Avec ce paquet, `valareborn new` place les pages dans `pages/`.
Par exemple, `pages/counter.vr` associe des directives
`@page`, `@title` et `@rendermode`, du HTML et un bloc `@code` en Vala.
Le bouton `@onclick="incrementer"` appelle directement la méthode Vala
`incrementer ()` du composant.
`main.vala` raccorde les pages et les traitements HTTP. Meson transforme
les pages `.vr` en composants Vala pendant la compilation.

Pour exécuter ce même compteur dans le navigateur, remplacez seulement
`@rendermode InteractiveServer` par `@rendermode InteractiveWebAssembly`.
Sur Debian, installez au préalable `clang`, `lld` et `wasi-libc`. Le build
compile et sert le module automatiquement. Le [sous-ensemble portable](site/content/webassembly.md)
accepte notamment `int`, `bool`, `string`, `@state`, `@onclick`, `@onsubmit`,
les liaisons texte et entier signé 32 bits et les conditions `@if` avec
parenthèses (obligatoires pour mélanger `&&` et `||`). Les composants qui fournissent
leur propre `wasm_module` peuvent toujours utiliser le contrat manuel.

Laissez `valareborn run` ouvert et modifiez `pages/home.vr` ou un fichier
Vala. La CLI recompile, redémarre le serveur et recharge les onglets
par WebSocket. En cas d’erreur, la dernière version valide reste active.
Le redémarrage réinitialise l’état des composants serveur ;
`valareborn run --no-reload` lance l’application sans surveillance.
Si le superviseur est interrompu brutalement (terminal fermé, processus tué),
le serveur enfant s’arrête avec lui ; au lancement suivant, les sessions
orphelines sont arrêtées et supprimées automatiquement, même si le projet
a été recréé au même chemin. Une seconde commande `valareborn run`, même
avec `--no-reload`, est refusée avant Meson si le build est déjà utilisé.
Les projets générés par l’ancien modèle continuent à démarrer sans cette
surveillance et leurs sources ne sont jamais réécrites par la CLI.

Voir le [guide du premier projet](site/content/application.md) et
[l’exemple de page avec une dépendance](#fournir-une-dépendance-à-une-page-vr).
Si vous n’avez pas de paquet local, consultez
[les instructions pour le construire](#construire-le-paquet-debian)
et [les parcours depuis les sources](#installer-depuis-larchive-source).

## Exemple : comptes utilisateurs

L’[application de référence](examples/accounts/README.md) montre comment
utiliser les comptes publics dans cette révision : inscription, connexion,
vérification d’adresse, page privée et réinitialisation du mot de passe.
Dans `/member/`, deux lignes de préparation réutilisent les composants de
`/preparation/`. Chaque clic attend la confirmation SQL. La reconnexion
relit les quantités avec la session courante, sans répéter le clic.

## Construire le paquet Debian

Depuis un checkout de cette révision sur Debian 13 :

```sh
sudo apt install build-essential valac meson ninja-build pkg-config \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev libjson-glib-dev
bash tools/package-deb.sh dist
```

Le `.deb` est écrit dans `dist/`. La validation CI le construit sur Debian 13
et l’installe dans un second conteneur Debian 13 sans accès au dépôt avant de
le conserver comme artefact du job.

## Installer depuis l’archive source

Vous pouvez installer la CLI et la bibliothèque dans un préfixe local.
Utilisez une archive créée depuis une révision qui contient `valareborn run`
et installez les dépendances suivantes sur Debian 13 :

```sh
sudo apt install build-essential valac meson ninja-build pkg-config python3 curl \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev libjson-glib-dev
```

Avec l’archive et son fichier `.sha256` dans le dossier courant (ajustez le
nom du fichier au besoin) :

```sh
archive=valareborn-1.11.0.tar.gz
sha256sum -c "$archive.sha256"
work=$(mktemp -d)
tar -xzf "$archive" -C "$work"
cd "$work"
VR_SOURCE="$PWD/${archive%.tar.gz}"
prefix="$PWD/prefix"
meson setup build-server "$VR_SOURCE" --wrap-mode=nodownload \
  --prefix "$prefix" --bindir bin --libdir lib -Ddemo=disabled -Dtests=disabled
meson compile -C build-server
meson install -C build-server
export PATH="$prefix/bin:$PATH"
export PKG_CONFIG_PATH="$prefix/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
valareborn new mon-app
cd mon-app
valareborn run
```

Dans un second terminal, vérifier l’accueil SSR et le formulaire :

```sh
curl -fsS http://127.0.0.1:8080/
curl -fsS http://127.0.0.1:8080/formulaire/
curl -fsS --data-urlencode 'nom=Camille' http://127.0.0.1:8080/formulaire/
```

Ce parcours n’utilise ni Git, ni Clang, ni `wasm-ld`, ni sysroot WASI.
Meson installe la CLI et la bibliothèque dans le préfixe choisi. Le [checkout de développement](#créer-une-application-serveur-depuis-un-checkout)
et le [déploiement Compose de la démo](#docker-compose-et-nginx) sont des
parcours distincts.

## Préparer et vérifier l’archive

Depuis le checkout du commit à distribuer, avec Bash, Git, gzip et
`sha256sum` :

```sh
archive="valareborn-$(git show HEAD:VERSION).tar.gz"
bash tools/package-release.sh dist
(cd dist && sha256sum -c "$archive.sha256")
python3 tools/validate-release.py --archive "dist/$archive"
```

L’empaquetage utilise uniquement les fichiers suivis de `HEAD`, avec les
horodatages du commit et un en-tête gzip sans nom ni date. À commit et
outillage identiques, les deux fichiers sont reproductibles. Les builds,
caches et fichiers locaux non suivis restent hors de l’archive.
`--archive` extrait, compile, installe et vérifie le projet généré par HTTP
(accueil SSR, formulaire valide et erreurs). Ce mode se limite à l’artefact
et peut être lancé avec le script livré dans l’archive.

## Valider une version depuis un checkout propre

Depuis la racine du dépôt, sous Linux avec un compte non root :

```sh
python3 tools/validate-release.py
```

La commande valide les fichiers suivis de `HEAD`, sans réutiliser `build/`,
`node_modules`, `.env` ou les bases locales. Commitez les modifications à
valider avant de la lancer. Contrairement au mode `--archive`, cette suite
utilise l’historique Git. Il doit contenir `67852a1`,
la version de référence de la migration v4 (prévoir un clone non superficiel
en CI). Les builds, bases et exports de test sont temporaires.

Sous Debian 13, installer :

```sh
sudo apt install build-essential valac meson ninja-build pkg-config git python3 \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev libjson-glib-dev \
  clang lld wasi-libc postgresql postgresql-client redis-server nodejs npm
```

Meson 1.2+ et Node.js 20+ sont requis. Le parcours SSR utilise GCC et ne voit
ni Clang, ni `wasm-ld`, ni sysroot WASI. Pour la démo, `WASI_SYSROOT` permet
de modifier le sysroot (`/usr` par défaut). Le PostgreSQL de test est démarré
sur un socket Unix privé ; aucun serveur ni identifiant préexistant n’est
nécessaire. Prévoir l’accès au registre npm et au téléchargement Chromium
pour Playwright (`1.65.1`), ainsi que les bibliothèques système de Chromium
([dépendances Playwright](https://playwright.dev/docs/browsers#install-system-dependencies)).
Pour le déploiement, prévoir un moteur Docker ou Podman opérationnel avec
Compose et l’accès aux images utilisées par `compose.yaml` et `Dockerfile`.

La validation réutilise les tests du projet généré (SSR et formulaire), les
tests Meson et HTTP sur SQLite et PostgreSQL, le scénario de migration v4,
le cache et la diffusion WebSocket entre deux instances via Redis, ainsi que
les tests Chromium (rendu interactif, export et hors-ligne). Elle construit
et vérifie aussi le site, puis teste HTTP,
la connexion et une écriture PostgreSQL via l’admin, et un clic transmis
par WebSocket derrière Nginx. La pile Compose utilise un projet, un volume
et un port temporaires.

Le bilan affiche `RÉUSSI`, `ÉCHOUÉ` ou `IGNORÉ` pour chaque vérification.
Le code de sortie est non nul si la validation est incomplète. Pour une
exécution locale sans moteur de conteneurs,
`python3 tools/validate-release.py --allow-missing-compose` tolère uniquement
ce motif d’omission et affiche toujours le déploiement comme `IGNORÉ`. Ne
pas utiliser cette option pour valider une version à distribuer.

**Dernière vérification (clone neuf, Debian 13) :** application externe,
framework avec SQLite et PostgreSQL, Redis, Chromium et site réussis.
Compose/Nginx ignoré faute de moteur de conteneurs disponible.

## Créer une application serveur depuis un checkout

Sous Debian 13, installer les outils natifs et les bibliothèques du framework :

```sh
sudo apt install build-essential valac meson ninja-build pkg-config git python3 \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev libjson-glib-dev
```

Depuis un checkout de ValaReborn qui contient le générateur :

```sh
VR_SOURCE="$(pwd)"
export PATH="$VR_SOURCE/tools:$PATH"
valareborn new ../mon-app
cd ../mon-app
mkdir -p subprojects
ln -s "$VR_SOURCE" subprojects/valareborn
valareborn run
```

Ouvrir <http://127.0.0.1:8080/> puis suivre le lien vers le formulaire. On
peut aussi essayer directement le GET et le POST :

```sh
curl http://127.0.0.1:8080/formulaire/
curl --data-urlencode 'nom=Camille' http://127.0.0.1:8080/formulaire/
```

`valareborn new` accepte un nouveau dossier ou un dossier vide et ne récupère
aucune dépendance. Lorsqu’il existe, le sous-projet local est prioritaire sur
la bibliothèque installée. Pour partager cette dépendance, vous pouvez
utiliser un sous-module Git épinglé à un commit au même emplacement et le
récupérer explicitement avec `git submodule update --init`.

Pour intégrer le framework dans un projet existant, fournir ses sources
dans `subprojects/valareborn`, puis utiliser la dépendance Meson exportée :

```meson
vr = subproject('valareborn', default_options: ['demo=disabled', 'tests=disabled'])
executable('mon-app', 'main.vala', dependencies: vr.get_variable('valareborn_dep'))
```

En mode sous-projet, `demo` et `tests` sont désactivés par défaut. Une
application serveur n’a besoin ni de Clang, ni de `wasm-ld`, ni de sysroot
WASI. Depuis le dépôt du framework, `meson setup build-server -Ddemo=disabled`
permet de lancer `meson test -C build-server --print-errorlogs` pour vérifier
le noyau et le projet généré sans la démo. Ajouter `-Dtests=disabled` pour
compiler seulement la bibliothèque. `meson install -C build-server` installe
la CLI et la bibliothèque avec ses fichiers de développement dans le préfixe choisi.

## Démarrer la démonstration

Sous Debian 13 :

```sh
sudo apt install build-essential valac meson ninja-build pkg-config clang lld wasi-libc \
  libglib2.0-dev libsoup-3.0-dev libsqlite3-dev libpq-dev libssl-dev libjson-glib-dev python3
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
| `/listes/` | La même liste locale montée en Serveur, WebAssembly et Auto. Saisir du texte puis appuyer sur Entrée ou cliquer sur « Ajouter ». |
| `/lignes/` | Lignes serveur dynamiques réconciliées par clés stables (`Mount.keyed`, `get_children()`, `on_mount()` / `on_unmount()`). |
| `/formulaire-interactif/` | Initialisation asynchrone (`on_mount_async`), liaison bidirectionnelle `@bind` / `@bind:input` avec validation `FormSchema` et blocs `@if` / `@foreach`. |
| `/preparation-parite/` | Même page `.vr` montée en Serveur, WebAssembly et Auto avec parité HTML vérifiée. |
| `/sans-prerendu/` | Composant serveur interactif dont le HTML est rendu à l’ouverture du WebSocket. |
| `/reprise/` | Compteur serveur qui retrouve son état après bascule si Redis est configuré. |
| `/demo/projets/atlas/` | Page SSR avec paramètre de chemin, accessible aussi par navigation améliorée. |
| `/api/demo/projets/atlas/` | Les mêmes données publiques de démonstration en JSON. |
| `/demo/formulaire/` | Formulaire HTML sans JavaScript : erreurs à la saisie ou aperçu sans enregistrement. |
| `/i18n/` | Page `.vr` localisée (négociation `Accept-Language`, `?lang=`, pluriels FR/EN, formatage nombres et dates). |
| `/a-propos/` | SSR statique, avec navigation HTTP complète. |
| `/offline/` | Compteur et deux listes WebAssembly indépendantes, utilisables hors connexion après activation du service worker sur localhost ou HTTPS. |
| `/_demo/metrics` | Export Prometheus unifié (HTTP, circuits, pool SQL et `JobQueue`), activé avec `VR_DB_METRICS=1`. |

```sh
./build/valareborn-demo export dist
python3 -m http.server 8081 --bind 127.0.0.1 --directory dist
```

L’export sert `/a-propos/` et `/offline/` depuis un hébergement statique.
Les routes exportables peuvent contenir du SSR statique et du WebAssembly ;
un composant serveur ou Auto dans une telle route provoque une erreur à l’export.

## Déclarer des routes HTTP

`Application.add_route()` enregistre un callback HTTP ; `add_page_route()`
enregistre une fabrique SSR (`GET`, `HEAD`) qui reçoit le même `HttpRequest`.
`request.param("id")` donne la valeur validée du paramètre (ou `null` pour un nom
absent) et `request.message` donne accès au `Soup.ServerMessage`. Une fabrique
SSR peut retourner `null` pour signaler que la ressource demandée n’existe pas.

```vala
var route = app.add_route ("/echo/{id}/", { "GET", "HEAD" }, request => {
    request.respond (200, "text/plain; charset=utf-8", request.param ("id"));
});
route.use (request => {
    request.message.get_response_headers ().replace ("X-Request-ID", Uuid.string_random ());
    return true;
});
```

- Les motifs commencent par `/`. Chaque `{nom}` occupe un segment entier ;
  les noms sont uniques dans le motif et suivent `[A-Za-z_][A-Za-z0-9_]*`.
  Les segments littéraux utilisent `[A-Za-z0-9_.~-]+`, hors `.` et `..`.
  La résolution porte sur le chemin normalisé et décodé par libsoup (un `%2F` devient
  un séparateur), sans second décodage. Chaque paramètre capturé doit respecter
  `[A-Za-z0-9_-]+`. Le chemin est sensible à la casse et au `/` final ;
  les paramètres de requête après `?` n’interviennent pas.
- Un chemin exact l’emporte sur un motif paramétré, avant de vérifier la
  méthode. Les doublons exacts et les motifs paramétrés qui peuvent reconnaître
  un même chemin sont rejetés par `RouteError.CONFLICT`, même si leurs méthodes
  diffèrent. `add_route()` prend une liste non vide de méthodes en majuscules
  sans doublon, sans `HEAD` ni `OPTIONS` implicites. Un chemin non reconnu
  donne `404` ; un chemin reconnu avec une méthode non déclarée donne `405`
  avec `Allow`.
- `route.use()` ajoute un middleware synchrone à cette seule route. Les étapes
  s’exécutent dans l’ordre d’ajout, après validation du chemin et de la méthode,
  avant le callback HTTP ou la fabrique SSR. `true` poursuit la chaîne ;
  pour l’interrompre, renseigner la réponse et retourner `false`. Les étapes
  restantes et le callback ne sont alors pas appelés.
- Les handlers libsoup (`add_handler`, admin, hot reload, WebSockets) gardent
  leur dispatch. Les assets et les pages `add_page` gardent leur priorité ;
  un chemin exact du nouveau routeur ne peut pas être partagé avec eux.
  Aucun de ces points d’entrée ne traverse le middleware du routeur. L’export
  statique ne traite que les pages `add_page` marquées exportables et les assets.

Dans [`examples/demo.vala`](examples/demo.vala), les deux routes de projets
partagent un jeu de données public (`atlas`, `boreal`), indépendant de
l’administration, et ajoutent l’en-tête `X-Request-ID`.

## Fournir une dépendance à une page `.vr`

Cet exemple utilise `@factory`, introduite dans la rc.8. Pour l’essayer
depuis cette révision, [construisez le paquet Debian](#construire-le-paquet-debian)
ou [créez le projet depuis un checkout](#créer-une-application-serveur-depuis-un-checkout).
Dans un projet créé avec `valareborn new`, ajoutez `pages/board.vr` :

```html
@component BoardPage
@page "/tableau/"
@factory
@title "Suivi des projets"
@rendermode InteractiveServer
@prerender true

<h1>{{ store.titre () }}</h1>
<button type="button" @onclick="incrementer">Compter</button>
<output>{{ clics.to_string () }}</output>

@code {
    private ProjectStore store;
    private int clics;

    public BoardPage (ProjectStore store) {
        this.store = store;
    }

    private void incrementer () {
        clics++;
    }
}
```

Ajoutez `'board'` à la liste `pages` de `meson.build`. Dans `main.vala`,
déclarez le service en dehors de `main` :

```vala
class ProjectStore : GLib.Object {
    public string titre () {
        return "Suivi des projets";
    }
}
```

Dans le bloc de démarrage, après la création d’`app` et avant `app.listen`,
créez le service et enregistrez la fabrique :

```vala
var store = new ProjectStore ();
BoardPage.register (app, request => new BoardPage (store));
```

Lancez `valareborn run`, ouvrez <http://127.0.0.1:8080/tableau/>,
puis cliquez sur « Compter ». Avec `@factory`, `register` exige une fabrique
typée qui reçoit le `HttpRequest` et renvoie une `BoardPage` ou `null`
pour une réponse `404`. Créez une page neuve à chaque appel : la fabrique
est appelée pour chaque `GET` ou `HEAD` qui atteint la route. Le service
capturé peut être partagé, tandis que le compteur appartient à la page du
visiteur. Le chemin, le titre, le mode et le prérendu restent dans le fichier
`.vr`. `@factory` ne prend pas de valeur et requiert `@page`. Avec `@page`
seule, l’appel `NomDePage.register (app)` utilise le constructeur sans
argument. Ces routes ne participent pas à l’export statique. Le
[guide de routage](site/content/routage.md#enregistrement-manuel)
décrit aussi le parcours `add_page_route` pour la rc.7.

La fabrique et le constructeur Vala s’exécutent sur le serveur. En
`InteractiveServer`, les gestionnaires d’événements y utilisent aussi le
service injecté. En `InteractiveWebAssembly` ou lorsque `InteractiveAuto`
choisit le navigateur, le module WebAssembly a son propre code et son
propre état : il ne reçoit ni la requête HTTP, ni les objets Vala du serveur
(services, connexions SQL, etc.). Seules les données prévues par le contrat
d’état du module ou exposées explicitement par l’application peuvent être
utilisées côté navigateur. Avec la génération automatique, le constructeur
natif peut initialiser le champ entier qui sera transmis comme état initial.
Son corps reste côté serveur, et le rendu et les événements WebAssembly
doivent se limiter au sous-ensemble de Vala pris en charge.

## Valider un formulaire HTML côté serveur

Déclarez un `FormSchema` une fois, puis liez les données de chaque POST avec
`bind()`. Voici le principe utilisé dans [`examples/form_demo.vala`](examples/form_demo.vala) :

```vala
var schema = new FormSchema ();
schema.add_text ("titre", "Titre");
schema.add_integer ("quantite", "Quantité");
schema.add_boolean ("suivi", "Suivi demandé");
schema.add_text ("note", "Note", 200, true); // facultative

app.add_route ("/apercu/", { "POST" }, request => {
    uint status;
    var data = FormData.read (request.message, out status);
    if (data == null) {
        request.message.set_status (status, null);
        return;
    }
    var form = schema.bind (data);
    var quantite = form.integer ("quantite");
    if (quantite != null && quantite <= 0)
        form.set_field_error ("quantite", "La quantité doit être positive.");
    if (form.valid && form.boolean ("suivi") == true && form.value ("note") == null)
        form.form_error = "Ajoutez une note si vous demandez un suivi.";
    if (!form.valid) {
        // Pour réafficher les contrôles HTML : raw(), field_error() et form_error.
        request.respond (422, "text/plain; charset=utf-8",
            form.form_error ?? form.field_error ("quantite") ?? "Vérifiez les champs.");
        return;
    }
    request.respond (200, "text/html; charset=utf-8",
        "<p>Aperçu : " + Markup.escape_text (form.value ("titre")) + "</p>");
});
```

- `FormData.read()` lit le corps fourni par libsoup. Seul
  `application/x-www-form-urlencoded` est accepté, en UTF-8 (paramètre `charset`
  facultatif), sans compression. JSON et `multipart/form-data` sont refusés
  (`415`). Au-delà de 65 536 octets de corps, la lecture renvoie `413` avant
  décodage.
- `+` représente une espace ; `%XX` représente un octet. Les noms vides,
  échappements mal formés, octets NUL, séquences UTF-8 invalides et noms
  dupliqués après décodage provoquent `400`. Un nom sans `=` a une valeur vide ;
  `lookup()` et `raw()` distinguent une chaîne vide d’un champ absent (`null`).
  Les noms non déclarés sont ignorés par `bind()`, mais restent accessibles
  via `FormData` (par exemple, `csrf` ou `action`).
- Pour les types intégrés au schéma, un champ obligatoire absent ou vide est
  en erreur ; un champ facultatif absent ou vide vaut `null`. Le texte retire les espaces ASCII aux extrémités,
  puis doit être non vide et respecter sa longueur maximale en caractères
  Unicode. L’entier signé sur 64 bits est lu en base 10 puis normalisé ;
  le booléen attend `0` ou `1`, par exemple avec un `<select>`.
- `field_error()` et `form_error` contiennent au plus un message par champ et
  un pour l’ensemble du formulaire. Vérifiez `valid` avant d’utiliser les valeurs
  normalisées. Échappez valeurs et messages avec `Markup.escape_text()` pour un
  réaffichage dans du texte ou un attribut HTML entre guillemets. La démo
  réaffiche les erreurs en `422` et les valeurs valides en `200`.
- `add_model_field()` reprend la normalisation et la nullabilité d’un champ ORM.
  L’admin l’utilise pour la création : `400` avec les erreurs des champs,
  `409` pour une contrainte SQL et `303` après insertion. L’autorisation,
  le contrôle d’origine et le jeton CSRF restent à la charge du handler.

`meson test -C build forms-http --print-errorlogs` vérifie le parcours public
et la création de tâche avec SQLite via HTTP.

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
Meson pendant les modifications. Si la session est interrompue brutalement,
le serveur de développement s’arrête avec son superviseur et le lancement
suivant supprime les éventuelles sessions orphelines.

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
   puis les onglets rechargent la page dès qu’il répond. Le compteur et la
   liste WebAssembly partagent leur code Vala avec le serveur : une édition
   de ce code suit aussi ce parcours.
- **État lors d’un redémarrage :** le rechargement complet recrée les
  WebSockets de rendu et remet à zéro les circuits serveur, y compris
  Auto monté côté serveur, ainsi que l’état DOM non sauvegardé (p. ex.
   les saisies non soumises). Les données persistées en base sont conservées.
   Le compteur et les listes déjà montés dans WebAssembly (y compris Auto
   côté navigateur) retrouvent leur état si leur identité et leur schéma
   restent compatibles. Pour un composant WebAssembly, définir
   `Mount.dev_state_key` avec une valeur unique et
  stable dans la page, p. ex. `"panier:v1"`, et changer le suffixe si l’état
   change de sens ou de format. La restauration utilise `sessionStorage`
   dans le même onglet et sur la même URL. Un changement de clé, de mode ou
   de chemin de module, une clé absente ou dupliquée, un stockage indisponible
   ou un instantané refusé par le module ramènent à l’état initial. Une
   navigation ou un rechargement manuel ne sauvegarde pas l’état. Il s’agit
   d’un redémarrage avec restauration d’état, sans remplacement du code
   natif à chaud. Les WebSockets ouverts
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
Sur `/offline/`, ajouter des éléments aux deux listes (et laisser une saisie
non soumise), puis changer le texte d’un bouton dans
`examples/local_list_logic.vala` : seuls les éléments déjà ajoutés réapparaissent
dans leurs listes respectives. Modifier le suffixe de `dev_state_key` dans
`list_section` force la réinitialisation des listes au prochain redémarrage.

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

## Écrire un composant WebAssembly

Pour générer le module directement depuis une page `.vr`, voir
[la liste éditable et le sous-ensemble Vala portable](site/content/webassembly.md).
Le contrat ci-dessous permet aussi de fournir un module personnalisé.

[`examples/local_list_logic.vala`](examples/local_list_logic.vala) définit la
vue, la validation de l’état et les transitions de la liste. Meson compile le
même fichier dans le binaire serveur et, avec le profil POSIX de Vala, vers C
puis WebAssembly. Le module navigateur utilise un sous-ensemble de la libc
WASI et n’a besoin d’aucun import. Voir la boucle de compilation dans
[`meson.build`](meson.build) et le montage `LocalList` dans
[`examples/demo.vala`](examples/demo.vala).

1. Enregistrer le binaire avec `Application.add_asset` et le type
   `application/wasm`. Dans le `Component` serveur, retourner son chemin via
   `wasm_module`, son état initial sérialisé via `browser_state_text` (une chaîne
   non nulle, éventuellement vide) et appeler la logique partagée depuis
   `render()` et `dispatch_payload(int event_id, string payload)`. Retourner
   `true` pour demander un nouveau rendu après l’événement.
2. Exporter `memory`, `malloc` et `free`, ainsi que ces fonctions Vala :

   ```vala
   public bool vr_text_validate (string state);
   public string vr_text_view (string state);
   public string? vr_text_dispatch (string state, int event_id, string payload);
   ```

   Les chaînes de l’interface sont en UTF‑8, terminées par NUL et sans NUL
   interne. Les arguments sont empruntés le temps de l’appel. `vr_text_view`
   renvoie du HTML et `vr_text_dispatch` renvoie le nouvel état sérialisé
   (`null` signifie ignorer l’événement). Toute chaîne retournée doit être
   allouée et libérable par `free` ; le pont la copie avant de la libérer.
   `vr_text_validate` rejette un état initial ou restauré incompatible.
   Le module définit le format : la liste encode des enregistrements
   clé/libellé, le pont ne les interprète pas.
3. Déclarer les événements dans la vue : `button type="button"` avec
   `data-vr-event="2"` et éventuellement `data-vr-payload="..."`, ou
   `form data-vr-event="1"` avec un champ `input` ou `textarea` nommé
   `vr-payload`. L’identifiant est un entier signé sur 32 bits différent de
   zéro. La donnée est une chaîne (vide par défaut), limitée à 4 096 octets
   UTF‑8. Un contrôle avec un `data-vr-focus` unique dans la vue reprend le
   focus après le rendu s’il l’avait auparavant.

Le pont remplace le HTML de la vue ; il revient au composant d’échapper les
données utilisateur selon leur contexte. La liste échappe les libellés pour
un nœud texte et utilise uniquement ses propres clés dans les attributs. Ses
libellés tiennent sur une ligne, avec au plus 16 éléments ; le formulaire
limite la saisie à 160 unités UTF‑16 et la logique limite les libellés à
512 octets UTF‑8. Chaque montage a son propre état en mémoire. Les listes ne
sont ni synchronisées ni persistées ; le service worker conserve la page et
ses binaires pour permettre une nouvelle session hors ligne.

L’interface entière du compteur reste disponible via `browser_state`, `vr_view`
et `vr_dispatch`. WebAssembly ne prend pas en charge des composants
GLib/GObject arbitraires, les API du serveur ou les appels directs au DOM.

### Régression dans Chromium

Avec la démo et l’export statique servis sur deux ports comme ci-dessus, installer
`playwright-core` dans un dossier temporaire et indiquer son `node_modules` :

```sh
npm install --prefix /tmp/vr-browser playwright-core
/tmp/vr-browser/node_modules/.bin/playwright-core install chromium
NODE_PATH=/tmp/vr-browser/node_modules node tests/browser.cjs \
  http://localhost:8080 http://localhost:8081
```

Le test couvre aussi la liste déclarative dans les trois modes, avec deux
visiteurs et plusieurs instances. Pour la vérification du rechargement,
lancer `PORT=8082 ./build/valareborn-demo dev`, puis exécuter depuis la racine :

```sh
NODE_PATH=/tmp/vr-browser/node_modules node tests/browser.cjs \
  http://localhost:8080 http://localhost:8081 \
  http://localhost:8082 examples/declarative_list.vr
```

Le test modifie temporairement la page et la feuille de style, puis les rétablit.

## Administration, base de données et Channels

Pour essayer les droits d’équipe sur une base neuve,
exportez `VR_ADMIN_GROUPS=1` avant les commandes `account` et le démarrage
de la démo. Le superutilisateur dispose de `/admin/groups/`. Consultez le
[scénario de préparation](site/content/administration.md) et les
[consignes de migration](site/content/donnees.md) avant de modifier une base
existante. Les projets utilisant `AuthStore (db)` gardent leurs droits directs.
`AuthStore.with_groups (db)` ajoute les droits des groupes sans les recopier.
Renommer le libellé conserve la clé. La suppression confirmée retire les
attributions et réserve la clé. Les droits restants sont visibles dans
« Origine des droits ». Pour désactiver après migration, utilisez `schema`
sur toutes les instances, commandes comprises.

La démo exige `vr_admin_audit.view` pour le journal HTML, CSV et JSON.
Réservez ce droit global aux auditeurs. Écartez les anciennes valeurs
erronées de `vr_http_requests_total` de vos calculs de débit.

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

Créer les étiquettes sur <http://localhost:8080/admin/tags/>, puis les cocher
dans les formulaires de création ou de modification des tâches. Décocher toutes
les cases retire toutes les étiquettes de la tâche. Le menu « Étiquettes »
filtre par étiquette et se combine avec le filtre et le tri existants, par
exemple sur le nom du projet. Sans ce filtre, les tâches sans étiquette restent
visibles. Supprimer une tâche ou une étiquette efface automatiquement ses liens
dans `task_tags` ; les enregistrements de l’autre côté sont conservés.

`account bootstrap` crée l’unique superutilisateur, avec toutes les permissions.
Pour un autre compte, utiliser `account create IDENTIFIANT`, avec le même mode
de saisie du mot de passe sur l’entrée standard. Le compte démarre sans
permissions. Par exemple, pour donner à `lecteur` un accès en lecture aux tâches :

```sh
./build/valareborn-demo account grant lecteur tasks.view
./build/valareborn-demo account revoke lecteur tasks.view
```

Les permissions sont `tasks.view`, `tasks.create`, `tasks.update`, `tasks.delete`
et leurs équivalents `projects.*` et `tags.*`. Pour utiliser les formulaires d’un modèle,
octroyer `view` et les droits d’écriture voulus. Une modification de permission
s’applique à la requête suivante, même si le compte est déjà connecté. Les
suggestions et les noms de projets nécessitent `projects.view`, de même que
le filtre et le tri par nom de projet. `tags.view` est nécessaire pour afficher
ou filtrer les étiquettes des tâches, et pour modifier leurs liens en plus de
`tasks.create` ou `tasks.update`. Une modification de tâche sans champ
d’affectation conserve ses liens. Le bouton « Se déconnecter » révoque la
session en base.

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
et sessions sans modifier les tâches, les projets ni leurs liens. Les
migrations 5 et 6 ajoutent `tags` et `task_tags` ; les tâches existantes
conservent leurs données et démarrent sans étiquette. La migration 7 ajoute
`tasks.notes` (initialement `NULL`), renomme `projects.name` en `projects.title`
et indexe ce titre. Avant de lancer la démo 0.4.0 sur une base existante,
suivre le [guide de sauvegarde et de mise à niveau](site/content/donnees.md#mettre-à-niveau-la-démo-vers-040).
Après la migration 7, un retour à la démo 0.3.0 nécessite de restaurer la
sauvegarde d’avant migration.
Pour une base antérieure aux relations, les anciennes tâches reçoivent le statut « non
terminée » et restent sans projet. Si l’admin utilisait `VR_ADMIN_PASSWORD`,
créer le compte persistant avec `account bootstrap` après la mise à niveau.

Dans une application, ajouter `AuthStore.migration(n)` après les migrations
existantes, créer un `AuthStore` avec la base migrée, puis partager un `AdminAuth`
entre les appels à `mount_admin` sous un même préfixe. Monter la page d’accueil
de l’administration à ce préfixe : c’est la destination après connexion.

Pour ajouter des colonnes entières nullables à des tables existantes,
`ModelSnapshot.capture` et `valareborn makemigrations` permettent de préparer
une proposition sans connexion à une base. Une suppression doit être déclarée
avec `--drop-index`, `--drop-column` ou `--drop-table` ; sans option, la
commande refuse de retirer une colonne, un index ou une table. Le
[guide des données](site/content/donnees.md#proposer-une-migration-à-partir-des-modèles)
montre comment versionner l’instantané, relire la proposition et appliquer
explicitement la migration avec `Database.migrate`.

### Travail SQL hors de la boucle serveur

La connexion admin (y compris PBKDF2), la déconnexion, les listes
`GET`/`HEAD` et les écritures des formulaires utilisent un `DatabaseExecutor`
commun dans la démo. Chaque thread du pool ouvre une connexion à la demande
et la réutilise pour la même base. Les objets libsoup, cookies et réponses restent sur le
contexte serveur. Les migrations et la CLI utilisent les API synchrones.

| Configuration de `serve` / `dev` | Défaut | Plage |
| --- | --- | --- |
| `VR_DB_WORKERS` : threads du pool et travaux simultanés | 4 | 1–64 |
| `VR_DB_QUEUE` : places en attente (FIFO) | 64 | 0–4096 |

Une file pleine renvoie `503 Service Unavailable` avec `Retry-After: 1`.
Pour un formulaire de modèle rejeté avant exécution, la réponse conserve la
saisie et les relations et propose de réessayer manuellement après ce délai.
La nouvelle soumission vérifie à nouveau la session, les permissions et le
jeton CSRF. Aucun `POST` n’est rejoué automatiquement.

Quand une fermeture est détectée, un travail encore en file est retiré et
libère sa place. Un travail déjà lancé garde sa place jusqu’à son retour :
ni la requête SQL ni le calcul de mot de passe ne sont interrompus, les
écritures peuvent donc aboutir (par exemple la création d’une session dont
le cookie n’a pas été livré). La réponse est abandonnée. Pour les requêtes
HTTP/1 mises en pause, le serveur surveille aussi le socket : un EOF TCP
visible (y compris une demi-fermeture d’écriture) vaut abandon. Derrière un
proxy, la détection dépend de la fermeture de sa connexion au serveur.

La file borne le nombre de travaux, sans fixer de délai d’exécution. Une file
plus grande absorbe un pic court, mais augmente l’attente si la surcharge
dure. Surveiller les `503`, l’attente et la durée des travaux avant de
modifier la concurrence ; limiter le débit en amont et espacer les
nouvelles tentatives sûres selon `Retry-After`.

Compter au plus une connexion persistante par thread (quatre par défaut),
plus les connexions synchrones de l’application, les migrations et la CLI.
Un thread ferme son ancienne connexion quand on lui attribue un autre
objet `Database`. Multiplier le budget par processus et par exécuteur ;
dimensionner `max_connections` PostgreSQL en laissant de la marge pour les
autres clients. Configurer au besoin `connect_timeout` dans le DSN et
`statement_timeout` ou `lock_timeout` côté serveur.

SQLite conserve le mode journal du fichier, l’attente de verrou de trois
secondes et `BEGIN IMMEDIATE` pour les écritures transactionnelles de l’ORM.
Le pool ne sérialise pas les écritures au-delà des verrous natifs.
Utiliser un fichier SQLite ordinaire ; une base en mémoire, temporaire ou
ouverte via URI reste utilisable avec les API synchrones, mais n’est pas
partageable avec le pool. Pour plusieurs processus qui écrivent dans la
même base, privilégier PostgreSQL.

Pour réutiliser le mécanisme, créer un `DatabaseExecutor` sur le contexte
principal du serveur et appeler `Application.run_database` depuis un
handler. Copier d’abord les données de la requête ; le travail ne doit
capturer ni le message libsoup ni une connexion existante, et ne doit utiliser
la connexion reçue que pendant le callback. Une transaction laissée ouverte est
annulée. PostgreSQL exécute aussi `DISCARD ALL` entre les travaux ; SQLite
remplace une connexion dont l’état local a pu changer (`PRAGMA`, tables
temporaires, `ATTACH`, par exemple). Après une erreur de connexion, le
travail échoue et le suivant ouvre une nouvelle connexion ; aucune écriture
n’est rejouée automatiquement. Le callback de réponse est appelé sur le
contexte serveur si la requête est toujours active. `AdminAuth.with_executor`
active la connexion et la déconnexion asynchrones, ainsi que les lectures et
les écritures des modèles montés avec le même objet `Database` que l’`AuthStore`.

`DatabaseExecutor.close()` refuse les nouveaux travaux, termine ceux déjà
lancés et renvoie `IOError.CLOSED` aux callbacks des travaux encore en file.
Garder le contexte serveur actif pour remettre ces réponses ; les connexions
sont libérées par les threads à leur sortie.

`DatabaseExecutor.format_metrics()` donne un instantané au format Prometheus
sur le contexte serveur : profondeur actuelle et maximale de la file,
travailleurs occupés, compteur de rejets et histogrammes en microsecondes.
L’attente va de l’admission au démarrage sur le travailleur ; la durée inclut
l’ouverture éventuelle de la connexion, le callback et le nettoyage, sans
compter le callback de réponse ni l’envoi HTTP. La démo expose ces compteurs sur
`/_demo/db-metrics` avec `VR_DB_METRICS=1` ; garder ce point de collecte sur
un réseau de supervision. Les mesures ne contiennent ni SQL, ni DSN, ni
données applicatives.

### ORM relationnel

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
une valeur `null` recherche les lignes dont la colonne est `NULL`. Pour une
comparaison, un motif ou une différence, utiliser `list_where` avec `Filter` :

```vala
var matching = tasks.list_where (db, {
    new Filter.compare ("done", FilterOperator.EQUAL, "0"),
    new Filter.like ("title", "M%")
}, 20, 0);
```

`FilterOperator` fournit `EQUAL`, `NOT_EQUAL`, `LESS`, `LESS_OR_EQUAL`,
`GREATER`, `GREATER_OR_EQUAL`, `LIKE` et `NOT_LIKE`. `list_related_where`
accepte les mêmes filtres avec une projection et `list_with_memberships_where`
les combine aux appartenances. Utilisez `Filter.any` (`OR`), `Filter.all`,
`Filter.not`, `Filter.in_values`, `Filter.between`, `Filter.ilike`,
`Filter.compare_columns`, `Filter.in_subquery`, `Filter.exists_subquery` et le
constructeur composable `Model.query ()` (tri multi-colonnes `SortOrder`,
pagination `page`, agrégats avec `HavingFilter`). Les migrations déjà publiées
doivent conserver leur SQL, même lorsque les modèles évoluent.

Pour charger le nom du projet dans la même requête que les tâches, utiliser
`list_related`. Le chemin `project_id.name` désigne le champ `name` du modèle
ciblé par la clé étrangère `project_id` :

```vala
var page = tasks.list_related (db, { "project_id.name" }, 20, 0, {
    new EqualFilter ("project_id.name", "Refonte"),
    new EqualFilter ("done", "0")
}, "project_id.name", false); // 20 lignes, offset 0, tri croissant

foreach (var row in page) {
    print ("%s — %s\n", row.get (1), row.get (4) ?? "Sans projet");
}
```

Chaque ligne contient l’identifiant et les champs de la tâche dans l’ordre
habituel, suivis des colonnes demandées dans l’ordre de la projection.
Sans filtre sur le projet, les tâches sans projet restent visibles, avec
`null` pour les colonnes du projet. On peut filtrer ou trier sans projeter
la colonne concernée. Les valeurs `NULL` sont triées en dernier et les
égalités sont départagées par l’identifiant de la tâche décroissant.
Pour la page suivante, garder les mêmes filtres et le même tri et passer
`20` comme offset. Un chemin peut suivre plusieurs clés étrangères déclarées
et se termine par un champ déclaré ou par `id`. Le
[guide des données](site/content/donnees.md#projeter-filtrer-et-trier-des-relations)
montre comment projeter, filtrer et trier sur
`project_id.organization_id.name` dans une seule requête. Les migrations
existantes suffisent si le schéma contient déjà les clés étrangères utilisées.

### Relations plusieurs-à-plusieurs

`ManyToMany` réutilise deux instances de `Model`. Créer la table de liaison
après les deux tables référencées, en ajoutant les migrations à l’historique
existant. Sur une base neuve, avec les modèles `projects` et `tasks` de
l’exemple ci-dessus :

```vala
var tags = new Model ("tags", "Étiquettes", { new TextField ("name", "Nom") });
var task_tags = new ManyToMany ("task_tags", tasks, tags);
db.migrate ({ projects.create_table (1), tasks.create_table (2),
    tags.create_table (3), task_tags.create_table (4) });

int64 project_id = projects.insert (db, { "Refonte" });
int64 task_id = tasks.insert (db, { "Maquette", "0", project_id.to_string () });
int64 urgent = tags.insert (db, { "Urgent" });
int64 client = tags.insert (db, { "Client" });
task_tags.add (db, task_id, urgent);
task_tags.replace (db, task_id, { urgent, client });
var assigned_tags = task_tags.list (db, task_id); // id, nom
task_tags.remove (db, task_id, client);

var page = tasks.list_with_memberships (db, { new MembershipFilter (task_tags, urgent) },
    { "project_id.name" }, 20, 0, {}, "project_id.name", false);
var links = task_tags.list_batch (db, { task_id }); // id tâche, id étiquette, nom
```

Les identifiants doivent être strictement positifs. `add` renvoie `false`
si la paire existe déjà ; `remove` renvoie `false` si elle est absente pour
une source existante. Les écritures sur une source inexistante et les ajouts
vers une cible inexistante lèvent `DatabaseError.CONSTRAINT`. Un identifiant
inexistant en lecture ne renvoie aucun lien. `replace` déduplique les
identifiants, accepte un ensemble vide et restaure les liens précédents si une
écriture échoue. Ces opérations d’écriture ouvrent leur propre transaction :
les appeler sur une connexion sans transaction en cours.

Les résultats de `list_batch` sont triés par identifiant source puis cible ; un
lot de 1 à 1 000 sources utilise une seule requête. `list_with_memberships`
combine les appartenances par `AND` avec les filtres, sans multiplier
les lignes de la source. L’ordre et la pagination sont ceux de `list_related`
(ordre stable à données constantes). Les collections ne sont pas projetables
ni utilisables comme clés de tri ; la table de liaison ne porte pas de champs
métier.

`mount_admin_with_relation (app, "/admin/", db, task_tags, "Étiquettes", auth)`
monte la source avec une collection. Monter la cible avec `mount_admin` sous le
même préfixe pour gérer son catalogue. L’admin charge les liens en un lot pour
la page et propose le catalogue complet dans chaque formulaire modifiable :
cette interface est destinée aux petits catalogues. Les formulaires restent
limités à 64 Kio. Une soumission avec sélection enregistre les champs de la tâche
et remplace ses liens dans la même transaction.

Pour rejouer les vérifications, compiler également la démo de `67852a1` et
indiquer le chemin de son binaire :

```sh
meson test -C build --print-errorlogs
python3 tests/admin.py /chemin/vers/demo-v4 build/valareborn-demo
# Fournir des bases de test PostgreSQL vides et distinctes (client psql requis).
VR_TEST_POSTGRES='dbname=vr_core_test' meson test -C build --print-errorlogs
VR_DATABASE_URL='dbname=vr_admin_test' python3 tests/admin.py /chemin/vers/demo-v4 build/valareborn-demo
VR_TEST_ASYNC_POSTGRES='dbname=vr_async_test' meson test -C build async-admin --print-errorlogs
```

`async-admin` tourne par défaut sur SQLite. Il maintient un verrou SQL pendant
les requêtes admin et vérifie qu’une page publique et un WebSocket de rendu
répondent pendant l’attente, puis vérifie la saturation et l’abandon de requêtes.

### Channels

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

Cette pile déploie la démonstration fournie par les sources à partir de
`compose.yaml` et du `Dockerfile`. Elle ne sert pas à installer la CLI ni
à lancer le projet généré ci-dessus.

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
HTTP/2 peut être négocié entre le client et le Nginx public ; conserver
`proxy_http_version 1.1` et les en-têtes d’upgrade vers ValaReborn. Les
limites d’en-têtes du proxy se règlent avec `client_header_buffer_size` et
`large_client_header_buffers` ; `client_max_body_size` vise le corps. Le
serveur libsoup n’expose pas de réglage public équivalent pour les
en-têtes. Voir le [guide de déploiement](site/content/deploiement.md).

Pour démarrer **deux instances** de la démo derrière le même Nginx, avec un
PostgreSQL et un Redis partagés, utiliser le fichier complémentaire :

```sh
docker compose -f compose.yaml -f compose.multi.yaml up -d --build
docker compose -f compose.yaml -f compose.multi.yaml ps
```

Le port public reste le même. Dans l’onglet Réseau du navigateur,
`X-VR-Upstream: app` ou `app2` identifie l’instance qui répond, y compris pour
l’upgrade WebSocket. Le ticket de rendu renvoie cet upgrade vers l’instance
qui a produit la page. Si elle s’arrête, recharger la page ouvre un nouveau
circuit sur l’instance disponible ; l’état interactif en mémoire est perdu.
Le [guide de déploiement](site/content/deploiement.md#vérifier-les-deux-instances)
détaille le test d’affinité, d’Auto, de diffusion Redis et de panne.

## Périmètre de ValaReborn 1.11.0

- **Rendu et composants `.vr`** : quatre modes (`Static`, `InteractiveServer`,
  `InteractiveWebAssembly`, `InteractiveAuto`), layouts à slots, enfants
  dynamiques par clés stables (`Mount.keyed`, `get_children()`), cycle de vie
  synchrone et asynchrone (`on_mount`, `on_mount_async`, `on_unmount`), blocs
  `@if`/`@else`/`@endif` et `@foreach`, liaison `@bind`/`@bind:input`/`@bind:after`
  validée par `FormSchema` et parité HTML Server/WebAssembly.
- **Reprise et temps réel** : les circuits ordinaires vivent en mémoire ; Redis
  diffuse les groupes `ChannelGroup` et conserve les instantanés des pages
  publiques résumables (`enable_circuit_recovery`) ; les circuits privés SQL
  (stables depuis 1.7) se reconstruisent depuis SQL avec révision optimiste.
- **ORM, migrations et autorisation** : SQLite et PostgreSQL, relations
  multi-niveaux (`list_related`), `ManyToMany`, constructeur composable `Query`
  (`SortOrder`, `HavingFilter`, sous-requêtes), plans de migration lecture seule
  (`plan_migrations`, `plan_rollback`), retour arrière (`rollback_to`),
  sauvegardes (`DatabaseBackup`, `backup_sqlite`), autorisation transversale
  `AccessPolicy`, groupes facultatifs `AdminGroups` et actions groupées atomiques
  `AdminBulkAction` / `AdminAudit`.
- **Services applicatifs et observabilité** : file durable `JobQueue`
  (`FOR UPDATE SKIP LOCKED` / `BEGIN IMMEDIATE`), médias privés `MediaStore` /
  `LocalMediaBackend`, internationalisation `I18n` / `MessageCatalog`,
  corrélation `X-Request-ID`, journaux JSON `StructuredLogger`, export
  Prometheus unifié `MetricsRegistry` et pool `DatabaseExecutor`.
- **Stabilité** : surface publique `valareborn.vapi` gelée sous **SemVer 2.0.0**
  (voir [COMPATIBILITY.md](COMPATIBILITY.md) et [AUDIT.md](AUDIT.md)).
