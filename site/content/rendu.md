## SSR statique

`RenderMode.STATIC` est la valeur par défaut de l’application. Le serveur appelle `render()` et envoie le HTML du composant. Le composant statique n’a pas de gestionnaire interactif. Une page statique peut accueillir des enfants interactifs indépendants.

## Serveur interactif

`RenderMode.INTERACTIVE_SERVER` conserve le composant en mémoire sur le serveur et ouvre le WebSocket de rendu `/_vr/socket`. Les événements appellent le composant Vala et les réponses remplacent la vue. Le serveur doit rester joignable pendant l’interaction. Une route qui en dépend n’est pas exportable.

## WebAssembly

`RenderMode.INTERACTIVE_WEBASSEMBLY` utilise un module statique au format `application/wasm` et le runtime du navigateur. Le composant ne nécessite plus de circuit WebSocket de rendu. Ce mode est compatible avec l’export, sous réserve de fournir le module.

## Auto

`RenderMode.INTERACTIVE_AUTO` choisit l’hôte au montage. Un module utilisable en cache permet de choisir WebAssembly ; sinon le composant utilise le serveur et prépare le module en arrière-plan. Un composant déjà monté ne migre pas. Prévoyez à la fois un serveur actif et un module valide.

## Priorité et imbrication

1. Le mode explicite du `Mount` remplace tous les autres choix pour cette instance.
2. Sinon, ValaReborn utilise `Component.get_render_mode()` si la valeur n’est pas `null`.
3. La racine prend ensuite le mode de la route, ou celui de l’application. Un enfant sans choix explicite hérite de son parent.

Sous un parent statique, des frères peuvent utiliser des modes différents. Sous un parent interactif, les descendants doivent conserver le même mode : un écart lève `RenderError.INCOMPATIBLE_MODE`. Un mode explicitement statique dans `add_page` désactive la navigation assistée depuis cette page, même si le contenu inclut des enfants interactifs.

## Prérendu

Le HTML initial d’un composant interactif est produit par défaut avant l’activation du runtime. Pour désactiver le prérendu d’une frontière interactive, utilisez `new ValaReborn.Mount (component, mode, false)`. Les descendants interactifs héritent du choix. En mode serveur, le HTML arrive alors avec l’ouverture du WebSocket ; en WebAssembly, il arrive au chargement du module.
