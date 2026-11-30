## `Component` et `Mount`

`Component.render()` retourne le fragment HTML de la vue. `Mount` représente une instance et les options de rendu qui lui sont propres. Le dernier argument de `Mount` est la liste des enfants ; le moteur les écrit après la vue du parent, à l’intérieur de l’enveloppe du parent. Il n’y a pas de slot de projection dans le HTML parent.

Créez un nouvel arbre par appel de la fabrique de route. Stockez dans un composant uniquement l’état qui doit vivre avec cette instance. Pour un état durable, utilisez une base ou un autre stockage explicite.

Le HTML retourné est inséré comme du balisage. Échappez le texte dynamique avec `Markup.escape_text` et contrôlez les URL avant de les placer dans des attributs. N’utilisez pas du HTML fourni par un utilisateur comme rendu.

## Clics et formulaires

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
