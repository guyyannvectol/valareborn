Depuis ValaReborn 0.2.0, une page `.vr` avec `@state` et `@foreach` peut
générer automatiquement un module WebAssembly pour une liste éditable.
Le [compteur](/docs/premier-composant/#executer-le-compteur-dans-le-navigateur)
et la liste éditable utilisent cette chaîne. Les composants qui ont besoin
d’un autre contrat peuvent toujours fournir leur propre module.

## Essayer la liste éditable

Depuis le dépôt, compilez la démo avec les outils WebAssembly installés
(`clang`, `lld` et `wasi-libc` sur Debian), puis démarrez le serveur :

```sh
meson setup build
meson compile -C build
./build/valareborn-demo serve
```

Ouvrez <http://localhost:8080/liste-declarative/>. Les quatre montages
utilisent le [même fichier `.vr` complet][list-source] : un serveur, deux
WebAssembly et un Auto.

Le formulaire transmet la valeur du champ au composant quand vous appuyez
sur Entrée ou cliquez sur **Ajouter**. Le bouton **Supprimer** transmet
l’identifiant de la ligne, ce qui distingue deux éléments portant le même
texte. Comparez les trois modes dans le même onglet, puis ouvrez la même page
dans un second onglet : chaque montage démarre avec son propre état. Les
textes saisis restent en mémoire le temps du montage.

La démo limite chaque liste à 16 éléments. Elle refuse les saisies vides
ou faites seulement d’espaces ASCII, les caractères de contrôle ASCII
et les textes de plus de 512 octets UTF‑8. Le champ HTML limite la saisie
à 160 unités UTF‑16. Un identifiant absent est ignoré ; une suppression
ne renumérote pas les éléments restants.

## Utiliser le fichier dans une application

Sur Debian 13, [installez ValaReborn](/docs/application/) puis
installez `clang`, `lld` et `wasi-libc` pour compiler le module. Dans un projet
créé avec `valareborn new`, copiez [le fichier `declarative_list.vr`
complet][list-source] dans `pages/`. Ajoutez `'declarative_list'` à la
liste `foreach page` dans `meson.build` et, dans `main.vala`, ajoutez
`DeclarativeList.register (app);` après `CounterPage.register (app);`.
Lancez `valareborn run`, puis ouvrez `/liste-declarative/auto/`.

Le build compile le bloc Vala et le HTML pour les deux hôtes. Le code
généré par `register` installe le module sur
`/_vr/pages/DeclarativeList.wasm`. Pour choisir un autre hôte, remplacez
uniquement la valeur de `@rendermode` par
`InteractiveWebAssembly` ou `InteractiveServer`. Dans ce dernier cas le
build de cette page n’utilise aucun outil WebAssembly.

## Sous-ensemble de compilation automatique

- Sans `@state`, le chemin automatique accepte des champs `int`, `bool` et
  `string` (avec initialisation littérale simple facultative), des
  interpolations `{{ texte }}` (échappées pour le HTML),
  `{{ champ.to_string () }}` (`int` ou `bool`),
  `{{ ready ? "Prête" : "En cours" }}` (deux textes littéraux sans séquences
  d’échappement, échappés HTML sur le serveur et dans le navigateur),
  des conditions `@if booléen` / `@if !booléen`, des comparaisons entières entre
  deux opérandes (`int`, `<state>.length` ou constante entière 32 bits :
  `@if packed > 0`, `@if packed < target`, `@if packed == target`), des
  comparaisons de chaînes contre un littéral simple sûr (`@if priority == "express"`,
  `@if status != "brouillon"`, `@if texte != ""`), ainsi que des combinaisons
  logiques `&&` ou `||`. Groupez explicitement les opérateurs différents :
  `@if (priority == "express" || ready) && packed < target`. Le mélange au
  même niveau est refusé. Les blocs acceptent `@else` et se terminent par
  `@endif`. Les liaisons comprennent `@onclick`,
  `@onsubmit` et `@bind` / `@bind:input` / `@bind:after` (sur `<input>`,
  `<textarea>` — y compris saisies multilignes UTF-8 — et `<select>` vers un
  champ `string`, ou `<input type="checkbox">` vers un champ `bool`).
  Pour un champ `int`, utilisez par exemple
  `<input type="number" @bind:input="target" @bind:after="refresh">`.
  `@bind` valide au changement et `@bind:input` à chaque saisie. Seuls les
  chiffres décimaux avec signe `-` facultatif sont acceptés, de `-2147483648`
  à `2147483647`. Une saisie vide, fractionnaire ou hors plage conserve
  l’état précédent et ne déclenche pas `refresh`. Avec
  plusieurs champs ou des champs `string`, la sérialisation canonique
  (`valareborn-ints:...`, `valareborn-scalars:...` ou `valareborn-fields:...`
  préfixé par longueur en octets UTF-8) lie le format aux noms et types
  déclarés : renommer ou réordonner les champs rejette proprement l’ancien état.
  La route `/preparation-parite/` vérifie la parité HTML octet pour octet entre
  `InteractiveServer`, `InteractiveWebAssembly` et `InteractiveAuto`.
- `@state items v1` déclare un tableau mutable `VrListItem[] items`,
  initialement vide (`id` et `text`, deux `string`). Le nom de collection est
  un identifiant Vala ; la version comporte 1 à 32 caractères parmi `A–Z`,
  `a–z`, `0–9`, `_` et `-`.
  - Sans champ scalaire supplémentaire, le format d’état reste
    `valareborn-list:<version>\n<id>\t<text>\n...` (pleine compatibilité), tout
    en prenant en charge `{{ items.length.to_string () }}` et les comparaisons
    `@if items.length == 0` / `@if items.length > 0` sans import WASI.
  - Il est également possible de **combiner `@state` avec des champs scalaires**
    `int`, `bool` et `string` dans le même composant (par exemple une liste
    filtrable avec `<input @bind:input>`, `<select @bind>`, `<textarea @bind>`,
    une case `@bind`, un compteur `@onclick`, des comparaisons `@if` sur `int`
    ou `items.length`, des prédicats `@if matches (item.text)` et
    `{{ items.length.to_string () }}`).
    Le compilateur génère alors un format canonique versionné
    `valareborn-state:<version>:<champ>=<type>,…:<valeurs>\n<lignes>` sur la
    même ABI texte `vr_text_*` sans import WASI. La route `/liste-parite/`
    (`examples/filtered_list_parity.vr`) vérifie la parité HTML octet pour
    octet entre `InteractiveServer`, `InteractiveWebAssembly` et
    `InteractiveAuto`.
- Placez `@foreach item in items` et `@endforeach` sur des lignes
  séparées pour répéter du HTML. Les interpolations de chaînes sont
  échappées pour du texte HTML et des attributs entre guillemets. Dans
  la liste, `{{ item.text }}` affiche le libellé et `{{ item.id }}` forme
  la donnée du bouton. Les interpolations ne constituent pas un
  échappement JavaScript, CSS ou URL.
- Avec `@state`, `@onsubmit` transmet le champ `input` ou `textarea`
  nommé `vr-payload`. Un bouton `@onclick` transmet `data-vr-payload`
  si l’attribut est présent. Déclarez une méthode `bool (string)` pour
  ces événements : `true` accepte la transition, `false` la refuse.
  Un clic sans donnée appelle une méthode sans argument.
- Le bloc `@code` utilise des méthodes Vala compilables avec les profils
  GLib et POSIX : par exemple, variables locales, chaînes UTF‑8, tableaux,
  boucles et méthodes auxiliaires. Une déclaration de méthode prend la
  forme `[private|public] Type méthode (paramètres) { … }` : la visibilité
  est facultative et le type de retour est un nom simple, éventuellement
  suivi de `?`. Les API GObject, réseau, DOM ou réservées au serveur et
  les appels qui introduisent des imports WASI ne font pas partie du
  contrat. Un constructeur éventuel reste natif : le navigateur reçoit
  l’état initial au lieu de l’appeler.
- L’état transféré et restauré accepte au plus 64 éléments. Les identifiants
  sont uniques, de 1 à 64 caractères parmi `A–Z`, `a–z`, `0–9`, `_` et
  `-`. Les textes contiennent 1 à 4 096 octets UTF‑8, sans NUL, CR ni LF.
  Un état vide est valide. Le constructeur ou la fabrique doit fournir un
  état initial conforme. Après un événement, un retour `false` ou un état
  hors de ces limites conserve la collection précédente sur les deux hôtes.
  La démo applique des limites plus strictes.

[list-source]: https://github.com/guyyannvectol/valareborn/blob/v0.2.0/examples/declarative_list.vr

## Lire du texte HTTP depuis un composant

Avec `@state`, un bouton peut transmettre la réponse d’une requête HTTP
à son gestionnaire Vala, par exemple :

```html
<button type="button" @onclick="add_item" data-vr-fetch="/exemple.txt">
    Importer un exemple
</button>
```

Le navigateur effectue un `GET` sur un chemin de la même origine, sans
suivre de redirection. Une réponse `text/plain` UTF‑8 réussie, de 4 096 octets
au plus, est transmise comme argument `string` dans le mode serveur,
WebAssembly ou Auto. Le gestionnaire applique ses propres règles sur ce
texte, comme pour une saisie. En cas d’échec il n’est pas appelé et le bouton
porte `data-vr-fetch-state="error"`. Le moteur annule la lecture après cinq
secondes ou lorsque la page est démontée.

Ce pont n’ajoute pas d’imports au module WebAssembly. Le code Vala conserve
le même contrat sur les deux hôtes.

## Rechargement en développement

Dans le mode `dev` de la démo, une modification de `web/style.css` remplace
la feuille de style sans remonter les composants. Une modification `.vr` ou
Vala valide reconstruit le binaire, redémarre le serveur et déclenche un
rechargement du navigateur via WebSocket. En cas d’erreur de compilation,
la dernière version valide continue de servir et l’onglet affiche le
diagnostic.

Les éléments ajoutés à un montage WebAssembly peuvent être restaurés sur la
même URL si le montage a une clé de développement unique et inchangée, si
son mode et le chemin du module correspondent, et si le nouveau module accepte
l’état sauvegardé. Une clé modifiée, un état refusé ou un stockage de session
indisponible font repartir le montage de son état initial. Seul l’état du
composant est sauvegardé : une saisie non soumise ne l’est pas. Les montages
serveur, y compris Auto quand il a choisi le serveur, repartent de l’état
initial après redémarrage. Cette restauration ne s’applique ni à la navigation
normale ni à l’actualisation manuelle.

Sur `/liste-declarative/`, modifiez le HTML de la page pour observer la
restauration des deux listes WebAssembly. Remplacez ensuite `v1` par `v2`
dans `@state items v1` : le module refuse les données de l’ancienne version,
et les deux listes repartent vides. Les clés `dev_state_key` sont définies
sur les montages du comparatif ; un montage sans clé repart de l’état initial.

## Compiler un module personnalisé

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

En production, l’URL comprend la révision du module. En l’absence du module
dans Cache Storage, Auto monte le composant sur le serveur et télécharge
le module en arrière-plan. Une visite suivante peut monter le composant
dans le navigateur avec le module mis en cache. Le cache contient le binaire ;
les données d’une instance ne passent pas d’un hôte à l’autre au remontage.
Auto conserve l’hôte choisi pendant toute la durée du montage.

Le mode WebAssembly direct peut fonctionner sans stockage persistant ; un
module absent ou invalide empêche toutefois le montage. En développement,
les modules sont chargés depuis le réseau et versionnés avec la révision
du worker.
