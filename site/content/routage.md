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

Pour une page `.vr` serveur qui prend un magasin ou un service en argument,
définissez son constructeur dans `@code`, gardez le fichier dans la liste
`pages` de Meson et omettez `@page` : le `register` généré instancie le
composant sans argument. Indiquez le chemin, le titre et le mode de rendu
dans votre fabrique, comme dans cet exemple où `BoardPage` reçoit `store` :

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

## WebSockets

`add_websocket` accepte un chemin exact et un `Soup.ServerWebsocketCallback`. Les connexions doivent présenter l’origine attendue. Ne réutilisez pas `/_vr/socket`, réservé au moteur de rendu. Pour relier plusieurs clients, utilisez [un ChannelGroup](/docs/channels/).
