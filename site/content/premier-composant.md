## Écrire l’application

Vous pouvez faire cet exercice dans [une application autonome](/docs/application/) ou directement dans le dépôt du framework. Dans l’application autonome, remplacez le contenu de `main.vala`. Dans le dépôt du framework, créez `examples/first_app.vala` :

```vala examples/first_app.vala
using ValaReborn;

private class Counter : Component {
    private int value;

    public override string render () {
        return ("<h1>Mon compteur</h1><p>Valeur : %d</p>"
            + "<button type=\"button\" data-vr-event=\"1\" "
            + "data-vr-focus=\"increment\">Incrémenter</button>").printf (value);
    }

    public override bool dispatch (int event_id) {
        if (event_id != 1)
            return false;
        value++;
        return true;
    }
}

int main () {
    var app = new ValaReborn.Application ();
    app.add_page ("/", "Mon compteur", () => new ValaReborn.Mount (new Counter ()),
        RenderMode.INTERACTIVE_SERVER);
    try {
        app.listen (8080);
        new MainLoop ().run ();
        return 0;
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
}
```

`Counter` possède son propre état. La fonction passée à `add_page` fabrique une instance pour chaque rendu de la page. Lorsque le bouton envoie l’événement `1`, `dispatch` incrémente la valeur et retourne `true` pour que la vue soit rendue de nouveau.

## Ajouter la cible Meson

Si vous êtes dans une application autonome, la cible `vr-app` est déjà déclarée : exécutez `meson compile -C build` puis `./build/vr-app`. Cette méthode utilise le serveur et ne nécessite pas l’outillage WASI.

Si vous travaillez dans le dépôt du framework, ajoutez la cible suivante dans le `meson.build` à la racine, sous la déclaration de `valareborn_dep` :

```meson meson.build
executable('first-app', 'examples/first_app.vala', dependencies: valareborn_dep)
```

Utilisez le build Meson déjà configuré (dans cet exemple il se nomme `build`). Arrêtez d’abord la démo si elle utilise déjà le port 8080, puis exécutez :

```sh
meson compile -C build first-app
./build/first-app
```

Ouvrez [http://localhost:8080/](http://localhost:8080/) et vérifiez que le bouton incrémente la valeur. Ouvrez un deuxième onglet : son compteur repart à zéro. La valeur du premier reste indépendante.

## Aller plus loin

Essayez `RenderMode.STATIC` : la page conserve son HTML mais son bouton n’a plus d’hôte interactif. Parcourez [les modes de rendu](/docs/rendu/) avant d’ajouter un second composant ou de déplacer votre logique vers [WebAssembly](/docs/webassembly/).
