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
                            admin_page (path, database, model, offset));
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
        if (action != "create" && (!int64.try_parse (form.lookup ("id") ?? "", out id) || id <= 0))
            throw new DatabaseError.INVALID_VALUE ("Identifiant invalide");
        if (action == "delete")
            return model.remove (database, id);
        if (action != "create" && action != "update")
            throw new DatabaseError.INVALID_VALUE ("Action inconnue");
        string[] values = {};
        foreach (var field in model.get_fields ())
            values += form.lookup ("field_" + field.name) ?? "";
        if (action == "update")
            return model.update (database, id, values);
        model.insert (database, values);
        return true;
    }

    private static string admin_page (string path, Database database, Model model, int offset)
                                     throws DatabaseError {
        var html = new StringBuilder ("<!doctype html><html lang=\"fr\"><head><meta charset=\"utf-8\">");
        html.append ("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">");
        html.append ("<title>Administration ValaReborn</title><link rel=\"stylesheet\" href=\"/_vr/style.css\">");
        html.append_printf ("</head><body><main><nav><a href=\"/\">Accueil</a></nav><h1>%s</h1>",
            Markup.escape_text (model.label));
        var fields = model.get_fields ();
        html.append ("<h2>Créer</h2>");
        html.append_printf ("<form method=\"post\" action=\"%s\">", path);
        admin_fields (html, fields, null);
        html.append ("<button name=\"action\" value=\"create\">Ajouter</button></form><h2>Enregistrements</h2>");
        var rows = model.list (database, 21, offset);
        for (uint i = 0; i < uint.min (rows.length, 20); i++) {
            var row = rows[i];
            var id = Markup.escape_text (row.get (0));
            html.append_printf ("<form method=\"post\" action=\"%s\"><fieldset><legend>#%s</legend>"
                + "<input type=\"hidden\" name=\"id\" value=\"%s\">", path, id, id);
            admin_fields (html, fields, row);
            html.append ("<button name=\"action\" value=\"update\">Enregistrer</button> "
                + "<button name=\"action\" value=\"delete\" formnovalidate>Supprimer</button></fieldset></form>");
        }
        if (offset > 0)
            html.append_printf ("<a href=\"?offset=%d\">Précédent</a> ", int.max (offset - 20, 0));
        if (rows.length > 20 && offset <= int.MAX - 40)
            html.append_printf ("<a href=\"?offset=%d\">Suivant</a>", offset + 20);
        html.append ("</main></body></html>");
        return html.str;
    }

    private static void admin_fields (StringBuilder html, TextField[] fields, Row? row) {
        for (int i = 0; i < fields.length; i++) {
            var field = fields[i];
            var value = row == null ? "" : (row.get (i + 1) ?? "");
            html.append_printf ("<label>%s <input required name=\"field_%s\" value=\"%s\"></label>",
                Markup.escape_text (field.label), field.name, Markup.escape_text (value));
        }
    }
}
