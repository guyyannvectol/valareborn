namespace ValaReborn {
    /** A small form-based administrator for one registered model. */
    public static void mount_admin (Application app, string path, Database database, Model model,
                                    string username, string password) {
        return_if_fail (Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)+\\z", path));
        return_if_fail (username != "" && !username.contains (":") && password != "");
        string credential = Base64.encode (("%s:%s".printf (username, password)).data);
        string digest = Checksum.compute_for_string (ChecksumType.SHA256, "Basic " + credential);
        app.add_handler (path, (server, message, request_path, query) => {
            if (request_path != path) {
                message.set_status (404, null);
                return;
            }
            message.get_response_headers ().replace ("Cache-Control", "no-store");
            message.get_response_headers ().replace ("X-Frame-Options", "DENY");
            var authorization = message.get_request_headers ().get_one ("Authorization") ?? "";
            if (!valid_admin_credentials (authorization, digest)) {
                message.get_response_headers ().replace ("WWW-Authenticate", "Basic realm=\"ValaReborn\"");
                message.set_status (401, null);
                return;
            }
            try {
                switch (message.get_method ()) {
                    case "GET":
                    case "HEAD":
                        int offset = 0;
                        if (query != null && query.contains ("offset")
                            && (!int.try_parse (query.lookup ("offset"), out offset) || offset < 0
                                || offset > int.MAX - 20)) {
                            message.set_status (400, null);
                            return;
                        }
                        Application.respond (message, 200, "text/html; charset=utf-8",
                            admin_page (path, database, model, offset, query));
                        break;
                    case "POST":
                        if (!app.same_origin (message)) {
                            message.set_status (403, null);
                            return;
                        }
                        if (message.get_request_headers ().get_content_type (null) !=
                            "application/x-www-form-urlencoded") {
                            message.set_status (415, null);
                            return;
                        }
                        var body = message.get_request_body ().flatten ();
                        if (body.get_size () > 65536) {
                            message.set_status (413, null);
                            return;
                        }
                        var data = body.get_data ();
                        // Append the terminator before passing raw body bytes to libsoup's form parser.
                        var form = new uint8[data.length + 1];
                        for (int i = 0; i < data.length; i++) {
                            if (data[i] == 0)
                                throw new DatabaseError.INVALID_VALUE ("Formulaire invalide");
                            form[i] = data[i];
                        }
                        if (admin_change (database, model, Soup.Form.decode ((string) form))) {
                            message.get_response_headers ().replace ("Location", path);
                            message.set_status (303, null);
                        } else
                            message.set_status (404, null);
                        break;
                    default:
                        message.get_response_headers ().replace ("Allow", "GET, HEAD, POST");
                        message.set_status (405, null);
                        break;
                }
            } catch (DatabaseError.INVALID_VALUE error) {
                Application.respond (message, 400, "text/plain; charset=utf-8", error.message);
            } catch (DatabaseError.CONSTRAINT error) {
                Application.respond (message, 409, "text/plain; charset=utf-8",
                    "Cette opération n’est pas compatible avec les contraintes ou les relations du modèle.");
            } catch (DatabaseError error) {
                warning ("Admin : %s", error.message);
                Application.respond (message, 500, "text/plain; charset=utf-8", "Erreur de base de données");
            }
        });
    }

    private static bool valid_admin_credentials (string authorization, string digest) {
        if (authorization.length < 6 || authorization.substring (0, 6).ascii_casecmp ("Basic ") != 0)
            return false;
        string normalized = "Basic " + authorization.substring (6);
        string candidate = Checksum.compute_for_string (ChecksumType.SHA256, normalized);
        int difference = 0;
        for (int i = 0; i < digest.length; i++)
            difference |= digest[i] ^ candidate[i];
        return difference == 0;
    }

    private static bool admin_change (Database database, Model model, HashTable<weak string, weak string> form)
                                     throws DatabaseError {
        string? action = form.lookup ("action");
        int64 id = 0;
        if (action != "create" && (!parse_decimal (form.lookup ("id") ?? "", out id) || id <= 0))
            throw new DatabaseError.INVALID_VALUE ("Identifiant invalide");
        if (action == "delete")
            return model.remove (database, id);
        if (action != "create" && action != "update")
            throw new DatabaseError.INVALID_VALUE ("Action inconnue");
        string?[] values = {};
        foreach (var field in model.get_columns ()) {
            string? value = form.lookup ("field_" + field.name);
            values += field.nullable && value == "" ? null : value;
        }
        if (action == "update")
            return model.update (database, id, values);
        model.insert (database, values);
        return true;
    }

    private static string admin_page (string path, Database database, Model model, int offset,
                                      HashTable<string, string>? query)
                                     throws DatabaseError {
        var html = new StringBuilder ("<!doctype html><html lang=\"fr\"><head><meta charset=\"utf-8\">");
        html.append ("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">");
        html.append ("<title>Administration ValaReborn</title><link rel=\"stylesheet\" href=\"/_vr/style.css\">");
        html.append_printf ("</head><body><main><nav><a href=\"/\">Accueil</a></nav><h1>%s</h1>",
            Markup.escape_text (model.label));
        var fields = model.get_columns ();
        html.append ("<h2>Créer</h2>");
        html.append_printf ("<form method=\"post\" action=\"%s\">", path);
        admin_fields (html, fields, null);
        html.append ("<button name=\"action\" value=\"create\">Ajouter</button></form><h2>Enregistrements</h2>");
        string column = query == null ? "" : (query.lookup ("column") ?? "");
        string value = query == null ? "" : (query.lookup ("value") ?? "");
        if (!value.validate ())
            throw new DatabaseError.INVALID_VALUE ("Valeur de filtre invalide");
        EqualFilter[] filters = {};
        if (column != "" && value != "")
            filters += new EqualFilter (column, value);
        var rows = model.list (database, 21, offset, filters);
        admin_filter (html, path, fields, column, value);
        for (uint i = 0; i < uint.min (rows.length, 20); i++) {
            var row = rows[i];
            var id = Markup.escape_text (row.get (0));
            html.append_printf ("<form method=\"post\" action=\"%s\"><fieldset><legend>#%s</legend>"
                + "<input type=\"hidden\" name=\"id\" value=\"%s\">", path, id, id);
            admin_fields (html, fields, row);
            html.append ("<button name=\"action\" value=\"update\">Enregistrer</button> "
                + "<button name=\"action\" value=\"delete\" formnovalidate>Supprimer</button></fieldset></form>");
        }
        var filter_query = filters.length == 0 ? "" : "&amp;column=" + Uri.escape_string (column)
            + "&amp;value=" + Uri.escape_string (value);
        if (offset > 0)
            html.append_printf ("<a href=\"?offset=%d%s\">Précédent</a> ", int.max (offset - 20, 0), filter_query);
        if (rows.length > 20 && offset <= int.MAX - 40)
            html.append_printf ("<a href=\"?offset=%d%s\">Suivant</a>", offset + 20, filter_query);
        admin_relation_options (html, database, fields);
        html.append ("</main></body></html>");
        return html.str;
    }

    private static void admin_filter (StringBuilder html, string path, Field[] fields, string column, string value) {
        html.append_printf ("<form method=\"get\" action=\"%s\"><label>Colonne à filtrer "
            + "<select name=\"column\"><option value=\"\">Toutes</option>", path);
        html.append_printf ("<option value=\"id\"%s>Identifiant</option>", column == "id" ? " selected" : "");
        foreach (var field in fields)
            html.append_printf ("<option value=\"%s\"%s>%s</option>", field.name,
                column == field.name ? " selected" : "", Markup.escape_text (field.label));
        html.append_printf ("</select></label><label>Valeur exacte <input name=\"value\" value=\"%s\"></label>"
            + "<button>Filtrer</button> <a href=\"%s\">Effacer</a></form>", Markup.escape_text (value), path);
    }

    private static void admin_fields (StringBuilder html, Field[] fields, Row? row) {
        for (int i = 0; i < fields.length; i++) {
            var field = fields[i];
            var value = row == null ? "" : (row.get (i + 1) ?? "");
            html.append_printf ("<label>%s ", Markup.escape_text (field.label));
            if (field is BooleanField) {
                html.append_printf ("<select name=\"field_%s\"><option value=\"0\"%s>Non</option>"
                    + "<option value=\"1\"%s>Oui</option></select>", field.name,
                    value == "1" ? "" : " selected", value == "1" ? " selected" : "");
            } else {
                html.append_printf ("<input name=\"field_%s\" value=\"%s\"%s", field.name,
                    Markup.escape_text (value), field.nullable ? "" : " required");
                if (field is IntegerField || field is ForeignKey)
                    html.append (" inputmode=\"numeric\"");
                if (field is ForeignKey)
                    html.append_printf (" list=\"choices_%s\"", field.name);
                html.append (">");
            }
            html.append ("</label>");
        }
    }

    private static void admin_relation_options (StringBuilder html, Database database, Field[] fields)
                                                throws DatabaseError {
        foreach (var field in fields) {
            var relation = field as ForeignKey;
            if (relation == null)
                continue;
            var target_fields = relation.target.get_columns ();
            int label_index = 0;
            for (int i = 0; i < target_fields.length; i++) {
                if (target_fields[i] is TextField) {
                    label_index = i + 1;
                    break;
                }
            }
            html.append_printf ("<datalist id=\"choices_%s\">", field.name);
            var options = relation.target.list (database, 50);
            foreach (var option in options)
                html.append_printf ("<option value=\"%s\" label=\"%s\"></option>",
                    Markup.escape_text (option.get (0)), Markup.escape_text (option.get (label_index)));
            html.append ("</datalist>");
        }
    }
}
