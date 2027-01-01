## Lire un formulaire HTML

Utilisez `FormData.read (request.message, out status)` dans une route `POST`. La méthode attend `application/x-www-form-urlencoded` en UTF‑8. Elle refuse, entre autres, les champs répétés, l’encodage invalide et les corps supérieurs à `FormData.MAX_BODY_BYTES` (65 536 octets). Si elle retourne `null`, répondez avec le statut indiqué (`400`, `413` ou `415`).

## Déclarer un schéma

```vala
var schema = new FormSchema ();
schema.add_text ("nom", "Nom", 80);
schema.add_integer ("age", "Âge", true);

app.add_route ("/inscription/", { "POST" }, request => {
    uint status;
    var data = FormData.read (request.message, out status);
    if (data == null) {
        request.respond (status, "text/plain; charset=utf-8", "Formulaire illisible");
        return;
    }
    var result = schema.bind (data);
    if (!result.valid) {
        request.respond (422, "text/plain; charset=utf-8", "Vérifiez les champs");
        return;
    }
    request.respond (200, "text/plain; charset=utf-8", "Bonjour " + result.value ("nom"));
});
```

`FormSchema` propose les champs texte, entiers, booléens (`"0"` ou `"1"`) et la réutilisation d’un `Field` du modèle via `add_model_field`. Le dernier paramètre d’un champ primitif autorise une valeur absente. Un schéma se configure avant de traiter les requêtes et peut être réutilisé.

## Recevoir du JSON ou un fichier

Utilisez `FormData.read_with_encodings (message, allowed, out status)` et
combinez les options `FormEncoding.URL_ENCODED`, `FormEncoding.MULTIPART`
et `FormEncoding.JSON` pour la route concernée. La limite de 64 Kio
s’applique à tout le corps, y compris les fichiers et leurs en-têtes.

- Le JSON doit être un objet plat. Les nombres sont convertis en texte et
  les booléens en `"1"` ou `"0"` pour `FormSchema`. Les clés en double,
  valeurs nulles, tableaux et objets imbriqués sont rejetés.
- Les fichiers multipart sont accessibles par `data.lookup_file (nom)`.
  Pour accepter des fichiers plus volumineux sur une route dédiée, utilisez
  `FormData.read_with_limit (message, FormEncoding.MULTIPART, max_bytes, out status)`.
  Le nom et le type MIME sont fournis par le client : utilisez `MediaStore`
  et `LocalMediaBackend` pour vérifier le contenu (taille et signature MIME),
  stocker sous clé opaque et servir les téléchargements privés avec
  `AccessPolicy`.

## Validation croisée multi-champs

Enregistrez des règles métier de niveau formulaire avec `schema.add_rule (...)`
(délégué `FormRule`). Chaque règle est évaluée dans l’ordre d’inscription par
`schema.bind (data)` après la normalisation par champ, de façon identique pour
`FormEncoding.URL_ENCODED`, `FormEncoding.JSON`, `FormEncoding.MULTIPART` et
`FormData.memory ()` (liaison `@bind`) :

```vala
schema.add_rule (result => {
    var lo = result.integer ("min_price");
    var hi = result.integer ("max_price");
    if (lo != null && hi != null && lo > hi)
        result.set_field_error ("max_price", "Le maximum doit être supérieur ou égal au minimum.");
});
schema.add_rule (result => {
    if (result.boolean ("suivi") == true && result.value ("note") == null && result.field_error ("note") == null)
        result.add_form_error ("Ajoutez une note si vous demandez un suivi.");
});
```

## Renvoyer les erreurs

`FormResult.raw` expose la saisie originale ; `value`, `integer` et `boolean` exposent les valeurs validées. Consultez `field_error` pour restituer les erreurs à proximité des champs, et `form_error` ou `get_form_errors ()` pour les erreurs globales de formulaire. Pour vos propres règles métier, utilisez `set_field_error`, `add_form_error` ou `form_error`, puis vérifiez `valid`. Échappez les valeurs si vous les réinjectez dans du HTML.

L’API valide les données. Sur une action privée, utilisez aussi les contrôles d’autorisation et la protection CSRF appropriés. La démonstration inclut un exemple HTTP dans `examples/form_demo.vala` et un exemple interactif avec `@bind`, `FormData.memory()`, `FormSchema.validate_field()` et `FormSchema.add_rule()` dans `examples/interactive_form.vr`.
