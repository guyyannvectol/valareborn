## `Component` et `Mount`

`Component.render()` retourne le fragment HTML de la vue. `Mount` représente une instance et les options de rendu qui lui sont propres. Le dernier argument de `Mount` est la liste des enfants ; le moteur les écrit après la vue du parent, à l’intérieur de l’enveloppe du parent. Il n’y a pas de slot de projection dans le HTML parent.

Créez un nouvel arbre par appel de la fabrique de route. Stockez dans un composant uniquement l’état qui doit vivre avec cette instance. Pour un état durable, utilisez une base ou un autre stockage explicite.

Le HTML retourné est inséré comme du balisage. Échappez le texte dynamique avec `Markup.escape_text` et contrôlez les URL avant de les placer dans des attributs. N’utilisez pas du HTML fourni par un utilisateur comme rendu.

## Synchroniser une ligne avec son parent

Dans la démo, ouvrez `/preparation/`. Les deux instances de `PackingLine`
reçoivent leur article, leur quantité et leur valeur initiale par constructeur.
Le parent `PackingOrder` connecte le signal Vala de chaque enfant :

```vala
var item = new PackingLine (article, quantity, initial);
item.quantity_changed.connect (update_total);
```

Le parent met son total à jour et demande le rendu de sa propre vue :

```vala
private void update_total (int delta) {
    packed += delta;
    request_render ();
}
```

Pendant un événement serveur accepté, les demandes répétées sont regroupées.
Hors du traitement synchrone, `request_render()` reste sans effet. La démo
conserve la commande en mémoire. L’exemple des comptes utilise les mêmes
composants avec [reprise SQL](/docs/deploiement/#reprendre-un-circuit-prive-depuis-sql).

## Clics et formulaires dans les pages `.vr`

Sans `@state`, `@onclick` appelle une méthode Vala sans argument. Sur un
formulaire interactif, `@onsubmit` appelle une méthode qui reçoit la valeur
du champ `input` ou `textarea` nommé `vr-payload`, même si elle est vide.
Le composant est rendu de nouveau après l’appel.

```html
<button type="button" @onclick="incrementer">Incrémenter</button>
<form @onsubmit="enregistrer">
  <label>Pseudo <input name="vr-payload" maxlength="40"></label>
  <button type="submit">Valider</button>
</form>
```

Déclarez les méthodes `void incrementer ()` et `void enregistrer (string
pseudo)` dans le bloc `@code`. Le formulaire interactif transmet son champ au
composant ; un formulaire HTML `method="post" action="…"` soumet toujours une
requête HTTP classique lorsqu’il n’a pas de liaison `@onsubmit`.

Ces liaisons compilent vers le répartiteur serveur et n’ont pas d’effet en
mode statique. Pour exécuter des événements dans le navigateur, voir
[la compilation déclarative et les modules personnalisés](/docs/webassembly/).
Dans une même page, choisissez les liaisons déclaratives ou les événements
manuels ci-dessous. Avec les liaisons déclaratives, le compilateur génère
l’implémentation de `dispatch_payload`.

Avec `@state`, un bouton peut prendre sa donnée dans `data-vr-payload`.
Pour un clic avec donnée ou un `@onsubmit`, la méthode reçoit une `string`
et retourne `true` pour accepter l’événement ou `false` pour le refuser.
Voir [la liste éditable](/docs/webassembly/#essayer-la-liste-editable).

## API bas niveau des événements

Un bouton utilise un entier dans `data-vr-event`. Un bouton peut aussi envoyer la valeur de `data-vr-payload`. Un formulaire muni de `data-vr-event` transmet la valeur du champ nommé `vr-payload`. Le runtime limite les charges utiles à 4 096 octets en UTF-8 ; vérifiez leur contenu dans le composant.

```html
<button type="button" data-vr-event="1">Incrémenter</button>
<form data-vr-event="2">
  <label for="nickname">Pseudo</label>
  <input id="nickname" name="vr-payload" data-vr-focus="nickname" maxlength="40">
  <button type="submit">Valider</button>
</form>
```

- Surchargez `dispatch(int event_id)` pour les événements sans données.
- Surchargez `dispatch_payload(int event_id, string payload)` pour traiter une valeur. Son implémentation par défaut délègue à `dispatch` uniquement si la valeur est vide.
- Retournez `true` pour publier une nouvelle vue, `false` pour ignorer l’événement. `data-vr-focus` permet au runtime de retrouver le contrôle correspondant après remplacement du HTML.

Le bouton et le formulaire s’adressent au composant monté qui les contient. Le contrat WebAssembly entier ne traite que les événements sans données ; voir [l’ABI WebAssembly](/docs/webassembly/).

## Partage d’état

Un composant serveur est associé à son circuit WebSocket. Un rafraîchissement complet crée un nouvel arbre. En WebAssembly l’instance vit dans la page. La conservation du compteur en [mode développement](/docs/developpement/) repose sur une clé explicite et le stockage de l’onglet.
## Disposer des composants dans un layout

Un `Layout` est un composant statique dont `render()` fournit le HTML
et des marqueurs `<!--vr-slot:nom-->`. Dans son `Mount`, associez chaque
enfant à un marqueur avec `child.slot_name = "nom"` ; le nom par défaut
est `default`. Plusieurs enfants peuvent partager un slot et suivent leur
ordre dans le tableau. Un enfant peut être interactif selon le mode de la
route ou son propre mode.

Une fabrique de page peut renvoyer le `Mount` du layout et y insérer des
composants `.vr`. Les marqueurs doivent être dans des positions HTML où
un élément peut être rendu ; le layout et les noms de slots sont définis
par l’application.

## Enfants dynamiques, clés stables et cycle de vie serveur

Pour une liste dynamique d’enfants serveur, surchargez `get_children()` et
déclarez chaque enfant avec `new Mount.keyed(key, create, update)`. La clé
(`Mount.key`) doit respecter `[a-zA-Z0-9_.:-]{1,128}` et rester unique dans
la fratrie ; dans le cas contraire, le moteur renvoie `RenderError.INVALID_KEY`.

Lors d’un événement accepté qui actualise le parent, la réconciliation :

- conserve les instances existantes qui portent la même clé (sans transfert
  d’état ni recréation de nœud DOM) et appelle leur rappel `update` s’il est
  fourni ;
- crée et monte uniquement les nouvelles clés via `create` ;
- démonte les clés retirées et appelle `on_unmount()`.

`on_mount()` est appelé lors du montage initial ou dynamique d’un composant
serveur ; `on_mount_async(cancellable)` démarre lorsque le circuit WebSocket
s’attache (ou lors d’une insertion dynamique sur un circuit actif) et reçoit
un `GLib.Cancellable` annulé automatiquement au démontage ou à la fermeture.
`on_unmount()` est appelé à la suppression d’un enfant comme à la fermeture,
à l’expiration ou à l’éviction du circuit.

## Blocs conditionnels, boucles et liaison bidirectionnelle `.vr`

Dans une page `.vr`, les directives de bloc s’écrivent sur leurs propres lignes :

- `@if condition`, `@else` (facultatif) et `@endif` (en WebAssembly automatique,
  `@if champ` et `@if !champ` portent sur un champ `bool`) ;
- `@foreach element in expression` et `@endforeach` (pour les collections
  serveur et statiques, ou la collection déclarée par `@state`).

Sur un composant serveur, `@bind="champ"` (sur `change`) et
`@bind:input="champ"` (sur `input`) assurent la liaison bidirectionnelle sur
`<input>` (texte ou `type="checkbox"`), `<textarea>` et `<select>`. Le rappel
facultatif `@bind:after="methode"` exécute une validation immédiate (par exemple
avec `FormSchema.validate_field()`). Le runtime conserve le focus et la position
du curseur pendant les mises à jour.

