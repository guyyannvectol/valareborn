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

## Renvoyer les erreurs

`FormResult.raw` expose la saisie originale ; `value`, `integer` et `boolean` exposent les valeurs validées. Consultez `field_error` pour restituer les erreurs à proximité des champs. Pour vos propres règles métier, utilisez `set_field_error` ou `form_error`, puis vérifiez à nouveau `valid`. Échappez les valeurs si vous les réinjectez dans du HTML.

L’API valide les données. Sur une action privée, utilisez aussi les contrôles d’autorisation et la protection CSRF appropriés. La démonstration inclut un exemple dans `examples/form_demo.vala`.
