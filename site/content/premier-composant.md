## Écrire le compteur

Créez un projet avec `valareborn new` (ValaReborn 0.1.0-rc.4 ou plus récent)
([guide du premier projet](/docs/application/)). Ouvrez `pages/counter.vr` :

```html pages/counter.vr
@component CounterPage
@page "/compteur/"
@title "Mon compteur"
@rendermode InteractiveServer

<h1>Mon compteur</h1>
<button type="button" @onclick="incrementer">Incrémenter</button>
<output>{{ count.to_string () }}</output>

@code {
    private int count;

    private void incrementer () {
        count++;
    }
}
```

Le bloc `@code` contient l’état et la logique du composant. `@onclick` lie
le bouton à `incrementer ()` ; après le clic, le serveur rend de nouveau
la vue avec la valeur mise à jour. `{{ … }}` insère le texte de la valeur
dans le HTML.

## Essayer le composant

Lancez `valareborn run`, puis ouvrez `/compteur/` à l’adresse affichée.
Cliquez sur **Incrémenter** et ouvrez un deuxième onglet : le compteur y
repart à zéro, et la valeur du premier reste indépendante.

## Exécuter le compteur dans le navigateur

Avec ValaReborn 0.1.0-rc.5 ou plus récent, installez une fois les outils
sur Debian avec `sudo apt install clang lld
wasi-libc`, puis remplacez `@rendermode InteractiveServer` par
`@rendermode InteractiveWebAssembly`. Le bouton, l’affichage et le bloc
`@code` restent identiques. `valareborn run` construit le module et le sert
automatiquement ; le clic modifie le compteur dans le navigateur.

Le compteur utilise un clic sans donnée et un état de type `int`. Pour un
exemple d’état structuré et d’événements avec données, voir
[la liste éditable](/docs/webassembly/#essayer-la-liste-editable). Les appels
à des API réservées au serveur ne sont pas portables vers WebAssembly.

## Désactiver l’interactivité

Essayez `@rendermode Static` : la page conserve son HTML, mais le bouton
n’a plus d’hôte interactif. Consultez [les événements de composants](/docs/composants/)
pour les formulaires interactifs ou [les modes de rendu](/docs/rendu/) pour
comparer les hôtes.
