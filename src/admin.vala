namespace ValaReborn {
    /** A small form-based administrator for one registered model. */
    public static void mount_admin (Application app, string path, Database database, Model model,
                                    AdminAuth auth) {
        return_if_fail (Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)+\\z", path));
        return_if_fail (auth.covers (path));
        app.add_handler (path, (server, message, request_path, query) => {
            if (request_path != path) {
                message.set_status (404, null);
                return;
            }
            admin_headers (message);
            try {
                var session = auth.session (message);
                if (session == null) {
                    auth.require_login (message);
                    return;
                }
                string permission = model.table_name + ".";
                switch (message.get_method ()) {
                    case "GET":
                    case "HEAD":
                        if (!session.allows (permission + "view")) {
                            auth.permission_denied (message, session);
                            return;
                        }
                        int offset = 0;
                        if (query != null && query.contains ("offset")
                            && (!int.try_parse (query.lookup ("offset"), out offset) || offset < 0
                                || offset > int.MAX - 20)) {
                            message.set_status (400, null);
                            return;
                        }
                        Application.respond (message, 200, "text/html; charset=utf-8",
                            admin_page (path, database, model, offset, query, auth, session));
                        break;
                    case "POST":
                        var form = admin_form (app, message);
                        if (form == null)
                            return;
                        if (!secure_equal (form.lookup ("csrf"), session.csrf_token)) {
                            message.set_status (403, null);
                            return;
                        }
                        var action = form.lookup ("action");
                        if (action != "create" && action != "update" && action != "delete")
                            throw new DatabaseError.INVALID_VALUE ("Action inconnue");
                        if (!session.allows (permission + action)) {
                            auth.permission_denied (message, session);
                            return;
                        }
                        if (admin_change (database, model, action, form))
                            admin_redirect (message, path);
                        else
                            message.set_status (404, null);
                        break;
                    default:
                        admin_method_not_allowed (message, "GET, HEAD, POST");
                        break;
                }
            } catch (DatabaseError error) {
                admin_error (message, error);
            }
        });
    }

    private static bool admin_change (Database database, Model model, string action,
                                      HashTable<weak string, weak string> form) throws DatabaseError {
        int64 id = 0;
        if (action != "create" && (!parse_decimal (form.lookup ("id") ?? "", out id) || id <= 0))
            throw new DatabaseError.INVALID_VALUE ("Identifiant invalide");
        if (action == "delete")
            return model.remove (database, id);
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
                                      HashTable<string, string>? query, AdminAuth auth, AccountSession session)
                                     throws DatabaseError {
        var html = new StringBuilder ();
        auth.append_navigation (html, session);
        html.append_printf ("<h1>%s</h1>", Markup.escape_text (model.label));
        var fields = model.get_columns ();
        string permission = model.table_name + ".";
        bool can_update = session.allows (permission + "update");
        bool can_delete = session.allows (permission + "delete");
        if (session.allows (permission + "create")) {
            html.append_printf ("<h2>Créer</h2><form method=\"post\" action=\"%s\">", path);
            append_csrf (html, session.csrf_token);
            admin_fields (html, fields, null, true);
            html.append ("<button name=\"action\" value=\"create\">Ajouter</button></form>");
        }
        html.append ("<h2>Enregistrements</h2>");
        string column = query == null ? "" : (query.lookup ("column") ?? "");
        string value = query == null ? "" : (query.lookup ("value") ?? "");
        string order = query == null ? "id" : (query.lookup ("order") ?? "id");
        string direction = query == null ? "desc" : (query.lookup ("direction") ?? "desc");
        string[] columns = { "id" };
        string[] labels = { "Identifiant" };
        foreach (var field in fields) {
            columns += field.name;
            labels += field.label;
        }
        int base_count = columns.length;
        foreach (var field in fields) {
            var relation = field as ForeignKey;
            if (relation == null || !session.allows (relation.target.table_name + ".view"))
                continue;
            var target_fields = relation.target.get_columns ();
            int label_index = admin_relation_label_index (target_fields);
            columns += relation.name + "." + (label_index == 0 ? "id" : target_fields[label_index - 1].name);
            labels += "%s (%s)".printf (relation.label,
                label_index == 0 ? "Identifiant" : target_fields[label_index - 1].label);
        }
        if ((column != "" && !(column in columns)) || !(order in columns))
            throw new DatabaseError.INVALID_VALUE ("Colonne inconnue");
        if (direction != "asc" && direction != "desc")
            throw new DatabaseError.INVALID_VALUE ("Sens du tri invalide");
        if (!value.validate ())
            throw new DatabaseError.INVALID_VALUE ("Valeur de filtre invalide");
        EqualFilter[] filters = {};
        if (column != "" && value != "")
            filters += new EqualFilter (column, value);
        var rows = model.list_related (database, columns[base_count:columns.length], 21, offset,
            filters, order, direction == "desc");
        admin_filter (html, path, columns, labels, column, value, order, direction);
        for (uint i = 0; i < uint.min (rows.length, 20); i++) {
            var row = rows[i];
            var id = Markup.escape_text (row.get (0));
            if (can_update || can_delete) {
                html.append_printf ("<form method=\"post\" action=\"%s\">", path);
                append_csrf (html, session.csrf_token);
                html.append_printf ("<input type=\"hidden\" name=\"id\" value=\"%s\">", id);
            }
            html.append_printf ("<fieldset><legend>#%s</legend>", id);
            admin_fields (html, fields, row, can_update);
            for (int j = base_count; j < columns.length; j++)
                html.append_printf ("<p>%s : %s</p>", Markup.escape_text (labels[j]),
                    Markup.escape_text (row.get (j) ?? "—"));
            if (can_update)
                html.append ("<button name=\"action\" value=\"update\">Enregistrer</button> ");
            if (can_delete)
                html.append ("<button name=\"action\" value=\"delete\" formnovalidate>Supprimer</button>");
            html.append ("</fieldset>");
            if (can_update || can_delete)
                html.append ("</form>");
        }
        var page_query = filters.length == 0 ? "" : "&amp;column=" + Uri.escape_string (column)
            + "&amp;value=" + Uri.escape_string (value, null, false);
        page_query += "&amp;order=" + Uri.escape_string (order) + "&amp;direction=" + direction;
        if (offset > 0)
            html.append_printf ("<a href=\"?offset=%d%s\">Précédent</a> ", int.max (offset - 20, 0), page_query);
        if (rows.length > 20 && offset <= int.MAX - 40)
            html.append_printf ("<a href=\"?offset=%d%s\">Suivant</a>", offset + 20, page_query);
        admin_relation_options (html, database, fields, session);
        return admin_document (html.str);
    }

    private static void admin_filter (StringBuilder html, string path, string[] columns, string[] labels,
                                      string column, string value, string order, string direction) {
        html.append_printf ("<form method=\"get\" action=\"%s\"><label>Colonne à filtrer "
            + "<select name=\"column\"><option value=\"\">Toutes</option>", path);
        admin_column_options (html, columns, labels, column);
        html.append_printf ("</select></label><label>Valeur exacte <input name=\"value\" value=\"%s\"></label>",
            Markup.escape_text (value));
        html.append ("<label>Trier par <select name=\"order\">");
        admin_column_options (html, columns, labels, order);
        html.append_printf ("</select></label><label>Sens <select name=\"direction\">"
            + "<option value=\"desc\"%s>Décroissant</option><option value=\"asc\"%s>Croissant</option>"
            + "</select></label><button>Filtrer</button> <a href=\"%s\">Effacer</a></form>",
            direction == "desc" ? " selected" : "", direction == "asc" ? " selected" : "", path);
    }

    private static void admin_column_options (StringBuilder html, string[] columns, string[] labels, string selected) {
        for (int i = 0; i < columns.length; i++)
            html.append_printf ("<option value=\"%s\"%s>%s</option>", columns[i],
                columns[i] == selected ? " selected" : "", Markup.escape_text (labels[i]));
    }

    private static void admin_fields (StringBuilder html, Field[] fields, Row? row, bool editable) {
        for (int i = 0; i < fields.length; i++) {
            var field = fields[i];
            var value = row == null ? "" : (row.get (i + 1) ?? "");
            string disabled = editable ? "" : " disabled";
            html.append_printf ("<label>%s ", Markup.escape_text (field.label));
            if (field is BooleanField) {
                html.append_printf ("<select name=\"field_%s\"%s><option value=\"0\"%s>Non</option>"
                    + "<option value=\"1\"%s>Oui</option></select>", field.name, disabled,
                    value == "1" ? "" : " selected", value == "1" ? " selected" : "");
            } else {
                html.append_printf ("<input name=\"field_%s\" value=\"%s\"%s%s", field.name,
                    Markup.escape_text (value), disabled, field.nullable ? "" : " required");
                if (field is IntegerField || field is ForeignKey)
                    html.append (" inputmode=\"numeric\"");
                if (field is ForeignKey)
                    html.append_printf (" list=\"choices_%s\"", field.name);
                html.append (">");
            }
            html.append ("</label>");
        }
    }

    private static int admin_relation_label_index (Field[] target_fields) {
        for (int i = 0; i < target_fields.length; i++) {
            if (target_fields[i] is TextField)
                return i + 1;
        }
        return 0;
    }

    private static void admin_relation_options (StringBuilder html, Database database, Field[] fields,
                                                AccountSession session)
                                                throws DatabaseError {
        foreach (var field in fields) {
            var relation = field as ForeignKey;
            if (relation == null || !session.allows (relation.target.table_name + ".view"))
                continue;
            int label_index = admin_relation_label_index (relation.target.get_columns ());
            html.append_printf ("<datalist id=\"choices_%s\">", field.name);
            var options = relation.target.list (database, 50);
            foreach (var option in options)
                html.append_printf ("<option value=\"%s\" label=\"%s\"></option>",
                    Markup.escape_text (option.get (0)), Markup.escape_text (option.get (label_index)));
            html.append ("</datalist>");
        }
    }
}
