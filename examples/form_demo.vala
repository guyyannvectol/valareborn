using ValaReborn;

private const string FORM_DEMO_PATH = "/demo/formulaire/";

internal void add_form_demo (ValaReborn.Application app) throws RouteError {
    var schema = new FormSchema ();
    schema.add_text ("titre", "Titre");
    schema.add_integer ("quantite", "Quantité");
    schema.add_boolean ("suivi", "Suivi demandé");
    schema.add_text ("note", "Note", 200, true);
    schema.add_rule (result => {
        var quantity = result.integer ("quantite");
        if (quantity != null && quantity <= 0)
            result.set_field_error ("quantite", "La quantité doit être positive.");
    });
    schema.add_rule (result => {
        if (result.valid && result.boolean ("suivi") == true && result.value ("note") == null)
            result.add_form_error ("Ajoutez une note si vous demandez un suivi.");
    });

    app.add_route (FORM_DEMO_PATH, { "GET", "HEAD", "POST" }, request => {
        request.message.get_response_headers ().replace ("Cache-Control", "no-store");
        FormResult? result = null;
        FormFile? attachment = null;
        if (request.message.get_method () == "POST") {
            uint status;
            var data = FormData.read_with_encodings (request.message,
                FormEncoding.URL_ENCODED | FormEncoding.MULTIPART | FormEncoding.JSON, out status);
            if (data == null) {
                request.message.set_status (status, null);
                return;
            }
            result = schema.bind (data);
            attachment = data.lookup_file ("document");
        }
        request.respond (result != null && !result.valid ? 422 : 200, "text/html; charset=utf-8",
            form_demo_page (result, attachment));
    });
}

private string form_demo_page (FormResult? result, FormFile? attachment) {
    var html = new StringBuilder ("<!doctype html><html lang=\"fr\"><head><meta charset=\"utf-8\">"
        + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
        + "<title>Formulaire — ValaReborn</title><link rel=\"stylesheet\" href=\"/_vr/style.css\">"
        + "</head><body><main><nav><a href=\"/\">Accueil</a></nav><h1>Formulaire de démonstration</h1>");
    if (result != null && result.valid) {
        html.append_printf ("<h2>Aperçu</h2><dl><dt>Titre</dt><dd>%s</dd><dt>Quantité</dt><dd>%s</dd>"
            + "<dt>Suivi demandé</dt><dd>%s</dd><dt>Note</dt><dd>%s</dd></dl><p>Aucune donnée enregistrée.</p>",
            Markup.escape_text (result.value ("titre")), result.value ("quantite"),
            result.boolean ("suivi") == true ? "Oui" : "Non", Markup.escape_text (result.value ("note") ?? "—"));
        html.append_printf ("<p><a href=\"%s\">Nouveau formulaire</a></p>", FORM_DEMO_PATH);
        if (attachment != null && attachment.filename != "")
            html.append_printf ("<p>Document : %s (%s octets)</p>",
                Markup.escape_text (attachment.filename), attachment.bytes.get_size ().to_string ());
    } else {
        html.append_printf ("<form method=\"post\" action=\"%s\" enctype=\"multipart/form-data\">", FORM_DEMO_PATH);
        if (result != null) {
            foreach (string err in result.get_form_errors ())
                html.append_printf ("<p role=\"alert\">%s</p>", Markup.escape_text (err));
        }
        form_demo_input (html, result, "titre", "Titre");
        form_demo_input (html, result, "quantite", "Quantité", " inputmode=\"numeric\"");
        var suivi = result == null ? "0" : (result.raw ("suivi") ?? "");
        html.append ("<p><label>Suivi demandé <select name=\"suivi\">");
        if (suivi != "0" && suivi != "1")
            html.append_printf ("<option value=\"%s\" selected>%s</option>", Markup.escape_text (suivi),
                suivi == "" ? "—" : Markup.escape_text (suivi));
        html.append_printf ("<option value=\"0\">Non</option><option value=\"1\"%s>Oui</option></select>",
            suivi == "1" ? " selected" : "");
        form_demo_error (html, result, "suivi");
        html.append ("</label></p>");
        form_demo_input (html, result, "note", "Note (facultative)");
        html.append ("<p><label>Document (facultatif) <input name=\"document\" type=\"file\"></label></p>");
        html.append ("<button>Afficher l’aperçu</button></form>");
    }
    html.append ("</main></body></html>");
    return html.str;
}

private void form_demo_input (StringBuilder html, FormResult? result, string name, string label,
                              string attributes = "") {
    html.append_printf ("<p><label>%s <input name=\"%s\" value=\"%s\"%s>", label, name,
        Markup.escape_text (result?.raw (name) ?? ""), attributes);
    form_demo_error (html, result, name);
    html.append ("</label></p>");
}

private void form_demo_error (StringBuilder html, FormResult? result, string name) {
    var error = result?.field_error (name);
    if (error != null)
        html.append_printf (" <span role=\"alert\">%s</span>", Markup.escape_text (error));
}
