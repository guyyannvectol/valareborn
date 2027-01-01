namespace ValaReborn {
    public static void mount_admin_groups (Application app, string path, AdminAuth auth) {
        return_if_fail (auth.groups_enabled && auth.covers (path));
        return_if_fail (Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)+\\z", path));
        auth.groups_path = path;
        app.add_handler (path, (server, message, requested, query) => {
            admin_headers (message);
            if (requested != path) {
                message.set_status (404, null);
                return;
            }
            string? token = AdminAuth.session_token (message);
            if (!valid_token (token)) {
                auth.require_login (message);
                return;
            }
            FormData? form = null;
            if (message.get_method () == "POST") {
                form = admin_form (app, message);
                if (form == null)
                    return;
            } else if (message.get_method () != "GET" && message.get_method () != "HEAD") {
                admin_method_not_allowed (message, "GET, HEAD, POST");
                return;
            }
            var page = new GroupPage (auth.view (), token, path, query, form,
                Observability.resolve_correlation_id (message, app.accept_incoming_request_id));
            if (auth.executor != null) {
                app.run_database_with_rejection (message, auth.executor, auth.database, page.load,
                    (msg, result, error) => {
                        if (error != null)
                            admin_error (msg, error);
                        else
                            ((GroupPage) result).reply (msg, auth);
                    }, delay => admin_retry_page (path, form, delay));
            } else {
                try {
                    page.load (auth.database);
                    page.reply (message, auth);
                } catch (DatabaseError error) {
                    admin_error (message, error);
                }
            }
        });
    }

    private class GroupPage : Object {
        private AdminView view;
        private string token;
        private string path;
        private string key;
        private string username;
        private string offset;
        private string cid;
        private FormData? form;
        private uint status = 200;
        private StringBuilder html = new StringBuilder ();

        internal GroupPage (AdminView view, string token, string path, HashTable<string,string>? query,
                            FormData? form, string cid) {
            this.view = view;
            this.token = token;
            this.path = path;
            this.form = form;
            this.cid = cid;
            key = form != null ? form.lookup ("key") ?? "" : query == null ? "" : query.lookup ("key") ?? "";
            username = form != null || query == null ? "" : query.lookup ("username") ?? "";
            offset = form != null || query == null ? "0" : query.lookup ("offset") ?? "0";
        }

        internal void reply (Soup.ServerMessage msg, AdminAuth auth) {
            if (status == 401)
                auth.require_login (msg);
            else if (status == 303)
                admin_redirect (msg, path + "?key=" + Uri.escape_string (key));
            else
                Application.respond (msg, status, "text/html; charset=utf-8", admin_document (html.str));
        }

        private AdminGroupResult apply (AdminGroups groups) throws DatabaseError {
            string target = form.lookup ("target") ?? "";
            string op = form.lookup ("action") ?? "";
            if (op == "create")
                return groups.create (key, target, cid);
            int64 revision;
            if (!int64.try_parse (form.lookup ("revision") ?? "", out revision))
                return AdminGroupResult.INVALID;
            if (op == "add" || op == "remove")
                return groups.set_member (key, target, op == "add", revision, cid);
            if (op == "grant" || op == "revoke")
                return groups.set_permission (key, target, op == "grant", revision, cid);
            return AdminGroupResult.INVALID;
        }

        internal Object load (Database db) throws DatabaseError {
            var groups = new AdminGroups (db, token);
            var actor = groups.resolve ();
            if (actor == null) {
                status = 401;
                return this;
            }
            if (!actor.is_superuser || (form != null && !secure_equal (form.lookup ("csrf"), actor.csrf_token))) {
                status = 403;
                return this;
            }
            int start;
            if (!int.try_parse (offset, out start) || start < 0 || start > int.MAX - 100 ||
                (form == null && key != "" && !AuthStore.valid_username (key)) ||
                (username != "" && !AuthStore.valid_username (username))) {
                status = 400;
                return this;
            }
            if (form != null) {
                var result = apply (groups);
                if (result == AdminGroupResult.FORBIDDEN) {
                    status = 403;
                    return this;
                }
                if (result == AdminGroupResult.CHANGED || result == AdminGroupResult.UNCHANGED) {
                    status = 303;
                    return this;
                }
                status = result == AdminGroupResult.CONFLICT ? 409 : 400;
                html.append ("<p role=\"alert\" tabindex=\"-1\" autofocus>");
                html.append (status == 409 ? "Conflit : vérifiez la version actuelle avant de réessayer."
                                           : "Vérifiez la clé, le libellé, le compte ou la permission.");
                html.append ("</p>");
            }
            view.append_navigation (html, actor);
            html.append_printf ("<h1><a href=\"%s\">Groupes</a></h1>", path);
            html.append_printf ("<form method=\"get\" action=\"%s\"><label>Compte <input name=\"username\" "
                + "required maxlength=\"64\" value=\"%s\"></label><button>Origine des droits</button></form>",
                path, Markup.escape_text (username));
            bool more = false;
            if (username != "") {
                html.append ("<h2>Droits et sources</h2><ul>");
                var grants = groups.sources (username, start);
                foreach (var row in grants) {
                    string source = row.get (1) == "" ? "direct" : "groupe " + row.get (1);
                    if (row.get (0) == "*")
                        source = "superutilisateur";
                    html.append_printf ("<li>%s : %s</li>", Markup.escape_text (row.get (0)), Markup.escape_text (source));
                }
                html.append ("</ul>");
                more = grants.length == 50;
            } else {
                if (key == "" || form?.lookup ("action") == "create") {
                    html.append_printf ("<form method=\"post\" action=\"%s\">", path);
                    append_csrf (html, actor.csrf_token);
                    html.append_printf ("<label>Clé <input required maxlength=\"64\" name=\"key\" value=\"%s\"></label>"
                        + "<label>Libellé <input required maxlength=\"128\" name=\"target\" value=\"%s\"></label>"
                        + "<button name=\"action\" value=\"create\">Créer</button></form>",
                        Markup.escape_text (key), Markup.escape_text (form?.lookup ("target") ?? ""));
                }
                if (key == "") {
                    var rows = groups.list_groups (start);
                    foreach (var row in rows)
                        html.append_printf ("<p><a href=\"?key=%s\">%s (%s)</a></p>", Uri.escape_string (row.get (0)),
                            Markup.escape_text (row.get (1)), Markup.escape_text (row.get (0)));
                    more = rows.length == 50;
                } else {
                    var selected = db.query ("SELECT label,revision FROM vr_admin_groups WHERE group_key=$1", { key });
                    if (selected.length == 0) {
                        if (status == 200)
                            status = 404;
                        return this;
                    }
                    string revision = selected[0].get (1);
                    html.append_printf ("<h2>%s (%s), version %s</h2>", Markup.escape_text (selected[0].get (0)),
                                        Markup.escape_text (key), revision);
                    var members = groups.members (key, start);
                    var permissions = groups.permissions (key, start);
                    section (actor, revision, members, true);
                    section (actor, revision, permissions, false);
                    var log = db.query ("SELECT c.id,c.operation,c.target,a.actor,a.correlation_id FROM vr_admin_group_changes c "
                        + "JOIN vr_admin_audit a ON a.record_id=c.id AND a.model='vr_admin_group_changes' "
                        + "WHERE c.group_key=$1 ORDER BY c.revision DESC LIMIT 50 OFFSET $2", { key, offset });
                    html.append ("<h3>Journal</h3><ul>");
                    foreach (var row in log)
                        html.append_printf ("<li>#%s %s : %s %s (%s)</li>", row.get (0), Markup.escape_text (row.get (3)),
                            Markup.escape_text (row.get (1)), Markup.escape_text (row.get (2)), Markup.escape_text (row.get (4) ?? ""));
                    html.append ("</ul>");
                    more = members.length == 50 || permissions.length == 50 || log.length == 50;
                }
            }
            if (start > 0)
                link (int.max (0, start - 50), "Précédent");
            if (more)
                link (start + 50, "Suivant");
            return this;
        }

        private void link (int start, string title) {
            html.append_printf ("<a href=\"?key=%s&amp;username=%s&amp;offset=%d\">%s</a>",
                                Uri.escape_string (key), Uri.escape_string (username), start, title);
        }

        private void section (AccountSession actor, string revision, GenericArray<Row> rows, bool members) {
            string add = members ? "add" : "grant";
            string remove = members ? "remove" : "revoke";
            string? op = form?.lookup ("action");
            string value = op == add || op == remove ? form.lookup ("target") ?? "" : "";
            html.append_printf ("<h3>%s</h3><ul>", members ? "Membres" : "Permissions");
            foreach (var row in rows)
                html.append_printf ("<li>%s</li>", Markup.escape_text (row.get (0)));
            html.append_printf ("</ul><form method=\"post\" action=\"%s\">", path);
            append_csrf (html, actor.csrf_token);
            html.append_printf ("<input type=\"hidden\" name=\"key\" value=\"%s\">"
                + "<input type=\"hidden\" name=\"revision\" value=\"%s\">"
                + "<label>%s <input required maxlength=\"128\" name=\"target\" value=\"%s\"></label>"
                + "<button name=\"action\" value=\"%s\">Ajouter</button>"
                + "<button name=\"action\" value=\"%s\">Retirer</button></form>",
                Markup.escape_text (key), revision, members ? "Identifiant" : "Permission",
                Markup.escape_text (value), add, remove);
        }
    }
}
