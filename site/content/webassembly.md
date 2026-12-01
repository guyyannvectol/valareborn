Pour une page `.vr` avec un bouton et un état entier, la chaîne de build
peut [générer le module automatiquement](/docs/premier-composant/#executer-le-compteur-dans-le-navigateur).
Ce guide décrit le branchement d’un module personnalisé.

## Du Vala au module

Le navigateur exécute un module freestanding chargé sans imports, pas un `Component` GObject compilé tel quel. Isolez la vue et les transitions portables dans un fichier compilable avec le profil POSIX de Vala. Le serveur peut compiler le même fichier et l’appeler depuis `render()` et `dispatch` ou `dispatch_payload`.

Le `meson.build` du dépôt compile `examples/counter_logic.vala` et `examples/local_list_logic.vala` en C (`valac --profile=posix --pkg=posix -C`), puis en objet `wasm32-wasi` avec Clang et le sysroot WASI. `wasm-ld --no-entry --export-memory` lie les fonctions avec le sous-ensemble nécessaire de la libc WASI. Ajoutez les exports correspondant au contrat choisi et vérifiez que `WebAssembly.Module.imports(module)` renvoie un tableau vide.

## Enregistrer et monter

Enregistrez le résultat avec `app.add_asset ("/_vr/mon-module.wasm", "application/wasm", bytes)`. Le composant Vala doit retourner ce chemin dans sa propriété `wasm_module`. Montez-le avec `RenderMode.INTERACTIVE_WEBASSEMBLY` ou `RenderMode.INTERACTIVE_AUTO`. Au prérendu, fournissez côté serveur le HTML correspondant à l’état initial.

## Contrat à état entier

Utilisé par le compteur. `browser_state` fournit l’état entier initial et `browser_state_text` reste `null`. Exportez `memory`, `vr_view()` (adresse d’un fragment HTML UTF‑8 terminé par NUL dans la mémoire du module) et `vr_dispatch(int state, int event_id)` (nouvelle valeur entière).

Le runtime installe la vue une fois et met à jour le texte des éléments `[data-vr-state]`. Les événements portant une charge utile non vide sont ignorés. Consultez `examples/counter_logic.vala` pour un module minimal.

## Contrat à état texte UTF‑8

Utilisé par `LocalList` dans `examples/demo.vala`. Retournez une chaîne non `null` (éventuellement vide) dans `browser_state_text`. Exportez `memory`, `malloc`, `free` et ces fonctions :

```vala
public bool vr_text_validate (string state);
public string vr_text_view (string state);
public string? vr_text_dispatch (string state, int event_id, string payload);
```

- Les arguments sont empruntés pendant l’appel. Les chaînes sont UTF‑8, terminées par NUL et ne contiennent pas de NUL interne.
- `vr_text_validate` contrôle l’état initial ou restauré. Le format sérialisé appartient au composant.
- `vr_text_view` retourne le HTML et `vr_text_dispatch` retourne le nouvel état, ou `null` pour ignorer l’événement. Le runtime copie puis libère chaque chaîne retournée avec `free`.
- Une vue est recalculée après une transition acceptée. Échappez les données saisies dans le contexte où elles sont injectées et ajoutez `data-vr-focus` aux contrôles à restaurer.

Sur `/listes/`, ajoutez un élément au clavier, supprimez-le et comparez les trois montages. `examples/local_list_logic.vala` fournit un exemple complet de validation, sérialisation et mutation. L’état reste local à chaque montage et n’est pas synchronisé entre les listes.

## Cache et diagnostic

En production, l’URL comprend la révision du module. Auto peut réutiliser une réponse déjà présente dans Cache Storage. Le mode WebAssembly direct peut fonctionner sans stockage persistant ; un module absent ou invalide empêche toutefois le montage. En développement, les modules sont chargés depuis le réseau et versionnés avec la révision du worker.
