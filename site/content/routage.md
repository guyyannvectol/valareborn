## Pages et réponses HTTP

`Application.add_page(path, title, factory, mode, exportable)` enregistre un chemin exact. `/catalogue/` et `/catalogue` sont différents ; choisissez une convention et gardez-la dans les liens. Les pages et assets gérés par défaut répondent à `GET` et `HEAD`.

Pour une réponse HTTP personnalisée, utilisez un handler libsoup :

```vala
app.add_handler ("/healthz", (server, message, path, query) => {
    if (path != "/healthz") {
        message.set_status (404, null);
        return;
    }
    if (message.get_method () != "GET") {
        message.get_response_headers ().replace ("Allow", "GET");
        message.set_status (405, null);
        return;
    }
    ValaReborn.Application.respond (message, 200, "text/plain; charset=utf-8", "ok\n");
});
```

libsoup gère les handlers par préfixe ; vérifiez `path` si votre handler ne doit couvrir qu’un chemin. Les handlers HTTP personnalisés ne participent pas à l’export.

## Routes paramétrées et middleware

Pour associer explicitement des méthodes à un chemin ou capturer un segment, utilisez `add_route` :

```vala
var route = app.add_route ("/api/articles/{slug}/", { "GET", "HEAD" }, request => {
    request.respond (200, "text/plain; charset=utf-8", request.param ("slug") ?? "");
});
route.use (request => {
    request.message.get_response_headers ().replace ("Cache-Control", "no-store");
    return true;
});
```

Un paramètre occupe un segment entier et accepte les lettres ASCII, les chiffres, `_` et `-`. Un chemin qui ne correspond pas donne `404`. Une méthode absente de la liste donne `405` avec `Allow`. Les middlewares s’exécutent dans l’ordre d’enregistrement ; celui qui répond et retourne `false` arrête la chaîne.

`add_page_route` applique la même mécanique à une fabrique de composants. Elle accepte `GET` et `HEAD`, peut lire les paramètres dans `HttpRequest` et peut retourner `null` pour une réponse `404`. Utilisez `add_page` pour les pages destinées à l’export statique.

## Limitation de débit (`RateLimiter`)

Pour protéger une route sensible (connexion, réinitialisation de mot de passe, API) sans dépendance externe, attachez un `ValaReborn.RateLimiter` comme middleware :

```vala
// Mono-instance en mémoire bornée (5 requêtes par 60 s) :
var limiter = new ValaReborn.RateLimiter (5, 60);
// En multi-instance derrière Nginx, partagez les compteurs via Redis :
// var limiter = new ValaReborn.RateLimiter (5, 60, redis);
// limiter.trust_forwarded_for = true; // uniquement derrière un proxy de confiance

var login = app.add_route ("/api/login", { "POST" }, request => {
    request.respond (200, "application/json; charset=utf-8", "{\"ok\":true}");
});
login.use (limiter.middleware ("login"));
```

Le middleware renseigne `X-RateLimit-Limit`, `X-RateLimit-Remaining` et `X-RateLimit-Reset` sur chaque requête, puis répond `429 Too Many Requests` avec `Retry-After` (en JSON si `Accept: application/json`, sinon en texte brut) lorsque le quota est dépassé. Par défaut, la clé utilise `request.principal.identifier` si l’utilisateur est authentifié, ou l’adresse IP du client. En mode Redis, `fail_open = false` (par défaut) applique une politique stricte si Redis est momentanément injoignable.

Pour protéger également la connexion à l’administration (`/admin/login/`), assignez un limiteur directement sur `AdminAuth` :

```vala
auth.login_limiter = new ValaReborn.RateLimiter (5, 60);
```

## En-têtes de sécurité et CORS (`SecurityHeaders`, `CorsPolicy`)

Activez des en-têtes HTTP de sécurité sur toute l’application (pages, routes, assets et administration) en une ligne :

```vala
// Preset strict : X-Content-Type-Options, X-Frame-Options, Referrer-Policy,
// Permissions-Policy, CSP compatible ValaReborn (+ 'wasm-unsafe-eval' si allow_wasm = true)
// et Strict-Transport-Security émis uniquement sur HTTPS (ou X-Forwarded-Proto: https).
app.security_headers = new ValaReborn.SecurityHeaders.strict (false);
```

Pour exposer une API JSON à une origine tierce précise, attachez `CorsPolicy` en middleware sur la route (en incluant `"OPTIONS"` dans les méthodes acceptées) :

```vala
var cors = new ValaReborn.CorsPolicy ({ "https://app.example.com" });
cors.allow_credentials = true;
var api = app.add_route ("/api/items/", { "GET", "POST", "OPTIONS" }, request => {
    request.respond (200, "application/json; charset=utf-8", "[]");
});
api.use (cors.middleware ());
```

`CorsPolicy` maintient `Vary: Origin`, traite les requêtes preflight `OPTIONS` (`204` ou `403`) et refuse automatiquement d’émettre `*` lorsque `allow_credentials` vaut `true`.

## Page `.vr` avec une fabrique typée

Avec `@page` seule, `NomDePage.register (app)` utilise le constructeur sans
argument. À partir de la rc.8, ajoutez `@factory` dans l’en-tête pour fournir
des arguments au constructeur. Cette directive ne prend pas de valeur et
requiert `@page`. Pour essayer cet exemple avant la publication de la rc.8,
utilisez [les sources de cette révision comme sous-projet](/docs/installation/#developper-avec-un-sous-projet).
Si votre version ne reconnaît pas encore `@factory`, suivez
[l’exemple d’enregistrement manuel](#enregistrement-manuel).

Dans un projet créé avec `valareborn new`, créez `pages/board.vr` :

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

Après la création d’`app` et avant `app.listen`, enregistrez la fabrique :

```vala
var store = new ProjectStore ();
BoardPage.register (app, request => new BoardPage (store));
```

Lancez `valareborn run`, ouvrez <http://127.0.0.1:8080/tableau/>,
puis cliquez sur « Compter ». La fabrique reçoit le `HttpRequest` pour
chaque `GET` ou `HEAD` qui atteint la route ; elle peut lire les paramètres
avec `request.param (...)` sur une route paramétrée. Retournez un nouveau composant
à chaque appel, ou `null` pour répondre `404`. Le service peut être partagé
entre les requêtes ; le compteur appartient à l’instance de la page. Le
chemin, le titre, le mode de rendu et le prérendu restent dans le fichier
`.vr`. Cette route ne participe pas à l’export statique.

La fabrique et le constructeur s’exécutent sur le serveur. En mode
`InteractiveServer`, les événements peuvent aussi utiliser le service
injecté. Lorsque les événements s’exécutent dans le navigateur
(`InteractiveWebAssembly` ou choix WebAssembly d’`InteractiveAuto`), la
requête et les objets du serveur ne sont pas transmis. Avec la génération
automatique, le constructeur peut initialiser le champ entier du composant ;
le module reçoit sa valeur initiale, et son rendu et ses événements restent
limités au sous-ensemble Vala pris en charge.

## Enregistrement manuel

Pour définir la route en Vala, gardez le fichier `.vr` dans la liste
`pages` de Meson et omettez les directives de route (`@page`,
`@title`, `@rendermode`, `@prerender` et `@factory`). Aucun `register` n’est
alors généré. Indiquez le chemin, le titre et le mode de rendu dans
`add_page_route`, comme dans cet exemple où `BoardPage` reçoit `store` :

```vala
app.add_page_route ("/", "Suivi des projets",
    request => new ValaReborn.Mount (new BoardPage (store)),
    ValaReborn.RenderMode.INTERACTIVE_SERVER);
```

## Assets

Enregistrez un fichier avec `add_asset ("/assets/site.css", "text/css; charset=utf-8", bytes)`. Les chemins commencent par `/` et désignent un fichier : pas de `//` ni de `/` final. Utilisez le type MIME du fichier. Le runtime et la feuille de style par défaut sont fournis sous `/_vr/`. `add_asset` sur `/_vr/style.css` remplace cette feuille.

Pour ajouter des métadonnées, `set_document_head` reçoit une fonction qui produit du balisage de confiance à partir du titre. Ce balisage est inséré dans `<head>` en mode serveur comme à l’export. Si le composant de page contient déjà son propre `<main>`, définissez `document_main_landmark = false` pour que l’enveloppe du framework soit un `<div>`.

## Navigation assistée

`Application.enhanced_navigation` vaut `true` par défaut. Le runtime peut intercepter les liens internes éligibles, récupérer le nouveau document et remonter la page sans rechargement complet. Il conserve le fonctionnement normal des liens externes, modifiés ou téléchargés. Les liens marqués `data-vr-full-load` forcent la navigation HTTP classique.

Une route déclarée `RenderMode.STATIC` ou un document exporté n’active pas cette navigation. Les changements d’URL faisant partie de l’historique du navigateur doivent être testés avec les boutons Précédent et Suivant si l’application utilise ce mode.

## Internationalisation (i18n)

Créez un `MessageCatalog ("fr")`, chargez vos locales avec `load_json` ou
`add_plural`, puis attachez le middleware `I18n.locale_middleware (catalog)` à
vos routes : il négocie la locale depuis `?lang=`, le cookie `vr_lang` ou
l’en-tête `Accept-Language`, renseigne `request.locale` et ajoute
`Content-Language` et `Vary: Accept-Language`. Passez `tr.locale` à
`app.respond_page (..., tr.locale)` pour ajuster `<html lang="…">`. Dans les
composants `.vr`, un `Translator` expose `tr.t (clé)`, `tr.format (clé, { … })`,
`tr.n (clé, count)` (avec règles de pluriel français/anglais distinctes sur `0`)
ainsi que `format_integer`, `format_decimal` et `format_date` (voir
`examples/localized_notice.vr` sur `/i18n/`).

## WebSockets

`add_websocket` accepte un chemin exact et un `Soup.ServerWebsocketCallback`. Les connexions doivent présenter l’origine attendue. Ne réutilisez pas `/_vr/socket`, réservé au moteur de rendu. Pour relier plusieurs clients, utilisez [un ChannelGroup](/docs/channels/).
