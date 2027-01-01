namespace ValaReborn {
    /** A small form-based administrator for one registered model. */
    public static void mount_admin (Application app, string path, Database database, Model model,
                                    AdminAuth auth) {
        mount_model_admin (app, path, database, model, auth, null, "");
    }

    public static void mount_admin_with_policy (Application app, string path, Database database, Model model,
                                                AdminAuth auth, AdminModelPolicy policy) {
        mount_model_admin (app, path, database, model, auth, null, "", policy);
    }

    /** Mounts the source model with one editable and filterable collection. */
    public static void mount_admin_with_relation (Application app, string path, Database database,
                                                  ManyToMany relation, string label, AdminAuth auth) {
        mount_model_admin (app, path, database, relation.source, auth, relation, label);
    }

    /** Mounts the source model with both a many-to-many relation and a row-level/bulk policy. */
    public static void mount_admin_with_relation_and_policy (Application app, string path, Database database,
                                                             ManyToMany relation, string label, AdminAuth auth,
                                                             AdminModelPolicy policy) {
        mount_model_admin (app, path, database, relation.source, auth, relation, label, policy);
    }

    /**
     * Mounts a read-only back-office viewer for AdminAudit entries under the given admin path.
     * Protected by an active AdminAuth session and explicit permission (default "vr_admin_audit.view"),
     * supporting AdminAuth.with_executor, offset pagination, model/actor/correlation_id filters,
     * and optional opt-in RFC 4180 CSV export.
     */
    public static void mount_admin_audit (Application app, string path, Database database,
                                          AdminAuth auth,
                                          string permission = "vr_admin_audit.view",
                                          bool enable_csv_export = false,
                                          int csv_max_rows = 10000) {
        return_if_fail (Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)+\\z", path));
        return_if_fail (auth.covers (path));
        return_if_fail (permission.length <= 128
            && Regex.match_simple ("^[a-z][a-z0-9_]*(?:\\.[a-z][a-z0-9_]*)+\\z", permission));
        return_if_fail (csv_max_rows >= 1 && csv_max_rows <= 100000);
        app.add_handler (path, (server, message, request_path, query) => {
            bool is_csv_path = request_path == path + "export.csv";
            if (request_path != path && !is_csv_path) {
                message.set_status (404, null);
                return;
            }
            admin_headers (message);
            string cid = Observability.resolve_correlation_id (message, app.accept_incoming_request_id);
            string? prev_cid = Observability.current_correlation_id ();
            Observability.set_current_correlation_id (cid);
            try {
                string method = message.get_method ();
                bool wants_csv = is_csv_path || (query != null && query.lookup ("export") == "csv");
                if (wants_csv && !enable_csv_export) {
                    message.set_status (404, null);
                    return;
                }
                if (method != "GET" && method != "HEAD") {
                    admin_method_not_allowed (message, "GET, HEAD");
                    return;
                }
                handle_admin_audit (app, message, path, database, query, auth, permission,
                    wants_csv, enable_csv_export, csv_max_rows);
            } finally {
                Observability.set_current_correlation_id (prev_cid);
            }
        });
    }

    /**
     * Mounts a back-office page allowing any authenticated admin user to inspect
     * and revoke their own active sessions (never exposing tokens or hashes).
     * Supports both AdminAuth.with_executor and synchronous AdminAuth.
     */
    public static void mount_admin_sessions (Application app, string path, Database database,
                                             AdminAuth auth, bool audit = false) {
        return_if_fail (Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)+\\z", path));
        return_if_fail (auth.covers (path));
        auth.sessions_path = path;
        app.add_handler (path, (server, message, request_path, query) => {
            if (request_path != path) {
                message.set_status (404, null);
                return;
            }
            admin_headers (message);
            string cid = Observability.resolve_correlation_id (message, app.accept_incoming_request_id);
            string? prev_cid = Observability.current_correlation_id ();
            Observability.set_current_correlation_id (cid);
            try {
                string method = message.get_method ();
                if (method == "GET" || method == "HEAD") {
                    handle_admin_sessions_list (app, message, path, database, auth);
                    return;
                }
                handle_admin_sessions_change (app, message, path, database, auth, audit);
            } finally {
                Observability.set_current_correlation_id (prev_cid);
            }
        });
    }

    private static void mount_model_admin (Application app, string path, Database database, Model model,
                                           AdminAuth auth, ManyToMany? relation, string relation_label,
                                           AdminModelPolicy? policy = null) {
        return_if_fail (Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)+\\z", path));
        return_if_fail (auth.covers (path));
        return_if_fail (policy == null || policy.search_index == null || policy.search_index.model == model);
        if (policy != null && policy.bound_model == null)
            policy.bound_model = model;
        var create_schema = new FormSchema ();
        foreach (var field in model.get_columns ())
            create_schema.add_model_field ("field_" + field.name, field);
        app.add_handler (path, (server, message, request_path, query) => {
            bool is_csv_path = request_path == path + "export.csv";
            if (request_path != path && !is_csv_path) {
                message.set_status (404, null);
                return;
            }
            admin_headers (message);
            string cid = Observability.resolve_correlation_id (message, app.accept_incoming_request_id);
            string? prev_cid = Observability.current_correlation_id ();
            Observability.set_current_correlation_id (cid);
            try {
                string method = message.get_method ();
                bool wants_csv = is_csv_path || (query != null && query.lookup ("export") == "csv");
                if (wants_csv) {
                    if (policy == null || !policy.csv_export) {
                        message.set_status (404, null);
                        return;
                    }
                    if (method != "GET" && method != "HEAD") {
                        admin_method_not_allowed (message, "GET, HEAD");
                        return;
                    }
                    handle_admin_csv (app, message, database, model, query, auth, relation, policy, method == "GET");
                    return;
                }
                if (method == "GET" || method == "HEAD") {
                    handle_admin_list (app, message, path, database, model, query, auth, relation, relation_label, policy);
                    return;
                }
                handle_admin_change (app, message, path, database, model, auth, relation, relation_label, create_schema, policy);
            } finally {
                Observability.set_current_correlation_id (prev_cid);
            }
        });
    }

    internal class AdminListQuery : Object {
        public string? offset;
        public string search = "";
        public string related_id = "";
        public string column = "";
        public string value = "";
        public string order = "id";
        public bool explicit_order = false;
        public string direction = "desc";

        public AdminListQuery (HashTable<string, string>? query) {
            if (query == null)
                return;
            offset = query.lookup ("offset");
            search = query.lookup ("q") ?? "";
            related_id = query.lookup ("related_id") ?? "";
            column = query.lookup ("column") ?? "";
            value = query.lookup ("value") ?? "";
            string? raw_order = query.lookup ("order");
            if (raw_order != null && raw_order != "") {
                order = raw_order;
                explicit_order = true;
            }
            direction = query.lookup ("direction") ?? "desc";
        }
    }

    internal class AdminModelResult : Object {
        public uint status;
        public AccountSession? denied;
        public string? html;
        public string? csv;
        public string? csv_filename;
        public string? redirect;
        public bool clear_session_cookie;

        public AdminModelResult (uint status, AccountSession? denied = null, string? html = null,
                                 string? redirect = null) {
            this.status = status;
            this.denied = denied;
            this.html = html;
            this.redirect = redirect;
        }

        public AdminModelResult.csv_download (string csv, string filename) {
            this.status = 200;
            this.csv = csv;
            this.csv_filename = filename;
        }
    }

    private static void handle_admin_csv (Application app, Soup.ServerMessage message, Database database, Model model,
                                          HashTable<string, string>? query, AdminAuth auth, ManyToMany? relation,
                                          AdminModelPolicy policy, bool record_audit) {
        string? token = AdminAuth.session_token (message);
        if (!valid_token (token)) {
            auth.require_login (message);
            return;
        }
        var input = new AdminListQuery (query);
        if (auth.executor != null && database == auth.database) {
            app.run_database (message, auth.executor, database,
                admin_csv_work (model, input, token, relation, policy, record_audit, auth.groups_enabled),
                (message, result, error) => {
                    if (error != null)
                        admin_error (message, error);
                    else
                        reply_admin_model (message, auth, (AdminModelResult) result);
                });
            return;
        }
        try {
            var session = auth.session (message);
            reply_admin_model (message, auth,
                load_admin_csv (database, model, input, session, relation, policy, record_audit));
        } catch (DatabaseError error) {
            admin_error (message, error);
        }
    }

    private static DatabaseWork admin_csv_work (Model model, AdminListQuery query, string token,
                                                ManyToMany? relation, AdminModelPolicy policy,
                                                bool record_audit, bool groups) {
        return db => load_admin_csv (db, model, query, AuthStore.configured (db, groups).find_session (token),
            relation, policy, record_audit);
    }

    private static AdminModelResult load_admin_csv (Database database, Model model, AdminListQuery query,
                                                    AccountSession? session, ManyToMany? relation,
                                                    AdminModelPolicy policy, bool record_audit)
                                                    throws DatabaseError {
        if (session == null)
            return new AdminModelResult (303);
        if (!session.allows (model.table_name + ".view"))
            return new AdminModelResult (403, session);
        if (relation != null && !session.allows (relation.target.table_name + ".view")) {
            if (query.related_id != "")
                return new AdminModelResult (403, session);
            relation = null;
        }
        Filter[]? visible = policy.filters (session, "view");
        if (visible == null)
            return new AdminModelResult (403, session);

        var fields = model.get_columns ();
        string[] columns = { "id" };
        foreach (var field in fields)
            columns += field.name;

        int64 related_target_id = 0;
        if (relation != null && query.related_id != "") {
            if (!parse_decimal (query.related_id, out related_target_id) || related_target_id <= 0)
                throw new DatabaseError.INVALID_VALUE ("Identifiant de filtre invalide");
        }
        if ((query.column != "" && !(query.column in columns)) || !(query.order in columns))
            throw new DatabaseError.INVALID_VALUE ("Colonne inconnue");
        if (query.direction != "asc" && query.direction != "desc")
            throw new DatabaseError.INVALID_VALUE ("Sens du tri invalide");
        if (!query.value.validate ())
            throw new DatabaseError.INVALID_VALUE ("Valeur de filtre invalide");

        FullTextIndex? search_index = policy.search_index;
        if (search_index != null && !query.search.validate ())
            throw new DatabaseError.INVALID_VALUE ("Requête de recherche invalide");
        bool search_active = search_index != null && query.search.strip () != "";

        Filter[] filters = visible;
        if (query.column != "" && query.value != "")
            filters += new EqualFilter (query.column, query.value);

        var q_builder = model.query ().where (filters);
        if (relation != null && related_target_id > 0)
            q_builder = q_builder.with_membership (relation, related_target_id);
        if (search_active)
            q_builder = q_builder.search (search_index, query.search);
        if (!search_active || query.explicit_order)
            q_builder = q_builder.order (query.order, query.direction == "desc");

        var csv = new StringBuilder ();
        for (int i = 0; i < columns.length; i++) {
            if (i != 0)
                csv.append_c (',');
            csv.append (AdminModelPolicy.escape_csv_cell (columns[i]));
        }
        csv.append ("\r\n");

        int exported = 0;
        int remaining = policy.csv_max_rows;
        while (remaining > 0) {
            int batch_size = int.min (1000, remaining);
            var batch = q_builder.limit (batch_size).offset (exported).list (database);
            for (uint r = 0; r < batch.length; r++) {
                var row = batch[r];
                for (int c = 0; c < columns.length; c++) {
                    if (c != 0)
                        csv.append_c (',');
                    csv.append (AdminModelPolicy.escape_csv_cell (row.get (c)));
                }
                csv.append ("\r\n");
                exported++;
            }
            if (batch.length < batch_size)
                break;
            remaining -= (int) batch.length;
        }

        if (record_audit && policy.audit)
            AdminAudit.append_export (database, session, model, exported);
        return new AdminModelResult.csv_download (csv.str, model.table_name + ".csv");
    }

    private static void handle_admin_list (Application app, Soup.ServerMessage message, string path,
                                           Database database, Model model, HashTable<string, string>? query,
                                            AdminAuth auth, ManyToMany? relation, string relation_label,
                                            AdminModelPolicy? policy) {
        string? token = AdminAuth.session_token (message);
        if (!valid_token (token)) {
            auth.require_login (message);
            return;
        }
        var input = new AdminListQuery (query);
        if (auth.executor != null && database == auth.database) {
            app.run_database (message, auth.executor, database,
                admin_list_work (path, model, input, auth.view (), token, relation, relation_label, policy),
                (message, result, error) => {
                    if (error != null)
                        admin_error (message, error);
                    else
                        reply_admin_model (message, auth, (AdminModelResult) result);
                });
            return;
        }
        try {
            var session = auth.session (message);
            reply_admin_model (message, auth,
                load_admin_list (path, database, model, input, auth.view (), session, relation, relation_label, policy));
        } catch (DatabaseError error) {
            admin_error (message, error);
        }
    }

    private static DatabaseWork admin_list_work (string path, Model model, AdminListQuery query, AdminView auth,
                                                 string token, ManyToMany? relation, string relation_label,
                                                 AdminModelPolicy? policy) {
        return db => load_admin_list (path, db, model, query, auth, auth.store (db).find_session (token),
            relation, relation_label, policy);
    }

    private static AdminModelResult load_admin_list (string path, Database database, Model model,
                                                      AdminListQuery query, AdminView auth, AccountSession? session,
                                                      ManyToMany? relation, string relation_label, AdminModelPolicy? policy)
                                                      throws DatabaseError {
        if (session == null)
            return new AdminModelResult (303);
        if (!session.allows (model.table_name + ".view"))
            return new AdminModelResult (403, session);
        int offset = 0;
        if (query.offset != null && (!int.try_parse (query.offset, out offset) || offset < 0
            || offset > int.MAX - 20))
            return new AdminModelResult (400);
        if (relation != null && !session.allows (relation.target.table_name + ".view")) {
            if (query.related_id != "")
                return new AdminModelResult (403, session);
            relation = null;
        }
        Filter[]? visible = policy == null ? new Filter[0] : policy.filters (session, "view");
        if (visible == null)
            return new AdminModelResult (403, session);
        return new AdminModelResult (200, null,
            admin_page (path, database, model, offset, query, auth, session, relation, relation_label, policy, visible));
    }

    private static void reply_admin_model (Soup.ServerMessage message, AdminAuth auth, AdminModelResult result) {
        if (result.csv != null) {
            message.get_response_headers ().replace ("X-Content-Type-Options", "nosniff");
            message.get_response_headers ().replace ("Content-Disposition",
                "attachment; filename=\"%s\"".printf (result.csv_filename ?? "export.csv"));
            Application.respond (message, result.status, "text/csv; charset=utf-8", result.csv);
        } else if (result.html != null)
            Application.respond (message, result.status, "text/html; charset=utf-8", result.html);
        else if (result.redirect != null)
            admin_redirect (message, result.redirect);
        else if (result.status == 303)
            auth.require_login (message);
        else if (result.denied != null)
            auth.permission_denied (message, result.denied);
        else if (result.status == 405)
            admin_method_not_allowed (message, "GET, HEAD, POST");
        else
            message.set_status (result.status, null);
    }

    private static void handle_admin_change (Application app, Soup.ServerMessage message, string path,
                                             Database database, Model model, AdminAuth auth, ManyToMany? relation,
                                             string relation_label, FormSchema create_schema, AdminModelPolicy? policy) {
        string? token = AdminAuth.session_token (message);
        if (!valid_token (token)) {
            auth.require_login (message);
            return;
        }
        uint form_status = 405;
        FormData? form = null;
        if (message.get_method () == "POST")
            form = read_admin_form (app, message, out form_status);
        if (auth.executor != null && database == auth.database) {
            app.run_database_with_rejection (message, auth.executor, database,
                admin_change_work (path, model, auth.view (), relation, relation_label, create_schema, token, form, form_status, policy),
                (message, result, error) => {
                    if (error != null)
                        admin_error (message, error);
                    else
                        reply_admin_model (message, auth, (AdminModelResult) result);
                },
                retry_after => admin_retry_page (path, form, retry_after));
            return;
        }
        try {
            reply_admin_model (message, auth,
                submit_admin_change (path, database, model, auth.view (), relation, relation_label, create_schema,
                    auth.session (message), form, form_status, policy));
        } catch (DatabaseError error) {
            admin_error (message, error);
        }
    }

    internal static string? admin_retry_page (string path, FormData? form, int retry_after) {
        var action = form?.lookup ("action");
        if (action != "create" && action != "update" && action != "delete" && action != "bulk"
            && action != "add" && action != "remove" && action != "grant" && action != "revoke" && action != "rename")
            return null;

        // This response has no database state. Send the original controls back through the normal POST handler.
        var html = new StringBuilder ("<h1>Serveur occupé</h1>");
        html.append_printf ("<p role=\"alert\">Aucune modification n’a été effectuée. "
            + "Votre saisie est conservée. Attendez %d s avant de réessayer.</p>"
            + "<form method=\"post\" action=\"%s\">", retry_after, path);
        foreach (unowned string name in form.get_names ()) {
            html.append_printf ("<input type=\"hidden\" name=\"%s\" value=\"%s\">",
                Markup.escape_text (name), Markup.escape_text (form.lookup (name)).replace ("\r", "&#13;"));
        }
        html.append_printf ("<button id=\"vr-admin-retry\" type=\"submit\">Réessayer</button></form>"
            + "<p><a href=\"%s\">Annuler et revenir à la liste</a></p>"
            + "<script>{const button = document.getElementById('vr-admin-retry');"
            + "button.disabled = true;"
            + "setTimeout(() => { button.disabled = false; }, %d * 1000);}</script>", path, retry_after);
        return admin_document (html.str);
    }

    private static DatabaseWork admin_change_work (string path, Model model, AdminView auth, ManyToMany? relation,
                                                    string relation_label, FormSchema create_schema, string token,
                                                    FormData? form, uint form_status, AdminModelPolicy? policy) {
        return db => submit_admin_change (path, db, model, auth, relation, relation_label, create_schema,
            auth.store (db).find_session (token), form, form_status, policy);
    }

    private static AdminModelResult submit_admin_change (string path, Database database, Model model, AdminView auth,
                                                          ManyToMany? relation, string relation_label,
                                                          FormSchema create_schema, AccountSession? session,
                                                          FormData? form, uint form_status, AdminModelPolicy? policy)
                                                          throws DatabaseError {
        // Keep the login redirect ahead of method and form errors for an expired session.
        if (session == null)
            return new AdminModelResult (303);
        if (form == null)
            return new AdminModelResult (form_status);
        if (!secure_equal (form.lookup ("csrf"), session.csrf_token))
            return new AdminModelResult (403);
        var action = form.lookup ("action");
        if (action == "bulk")
            return submit_admin_bulk (path, database, model, session, form, policy);
        if (action != "create" && action != "update" && action != "delete")
            throw new DatabaseError.INVALID_VALUE ("Action inconnue");
        if (!session.allows (model.table_name + "." + action))
            return new AdminModelResult (403, session);
        Filter[]? allowed = policy == null ? new Filter[0] : policy.filters (session, action);
        if (allowed == null)
            return new AdminModelResult (403, session);
        bool can_view_relation = relation != null && session.allows (relation.target.table_name + ".view");
        bool change_relation = relation != null && action != "delete" && form.lookup ("related") != null;
        if (change_relation && !can_view_relation)
            return new AdminModelResult (403, session);
        var created = action == "create" ? create_schema.bind (form) : null;
        if (created != null && !created.valid) {
            var html = new StringBuilder ();
            auth.append_navigation (html, session);
            html.append_printf ("<h1>%s</h1>", Markup.escape_text (model.label));
            var choices = can_view_relation ? admin_many_choices (database, relation) : new GenericArray<Row> ();
            int label_index = can_view_relation ? admin_relation_label_index (relation.target.get_columns ()) : 0;
            admin_create_form (html, path, model.get_columns (), session,
                choices, label_index, can_view_relation ? relation_label : null, created, change_relation ? form : null);
            if (policy == null)
                admin_relation_options (html, database, model.get_columns (), session);
            return new AdminModelResult (400, null, admin_document (html.str));
        }
        int64 id = 0;
        if (action != "create" && (!parse_decimal (form.lookup ("id") ?? "", out id) || id <= 0))
            throw new DatabaseError.INVALID_VALUE ("Identifiant invalide");
        if (policy != null) {
            bool changed = false;
            bool outside_scope = false;
            try {
                database.transaction (db => {
                    if (action != "create" && (!db.lock_record (model, id)
                        || !admin_scope_matches (db, model, id, allowed)))
                        return;
                    changed = admin_change (db, model, action, form, change_relation ? relation : null, ref id);
                    if (!changed)
                        return;
                    if (action != "delete" && !admin_scope_matches (db, model, id, allowed)) {
                        outside_scope = true;
                        throw new DatabaseError.INVALID_VALUE ("L’enregistrement sort du périmètre autorisé");
                    }
                    if (policy.audit)
                        AdminAudit.append (db, session, model, action, id);
                });
            } catch (DatabaseError error) {
                if (outside_scope)
                    return new AdminModelResult (403, session);
                throw error;
            }
            return changed ? new AdminModelResult (303, null, null, path) : new AdminModelResult (404);
        }
        if (admin_change (database, model, action, form, change_relation ? relation : null, ref id))
            return new AdminModelResult (303, null, null, path);
        return new AdminModelResult (404);
    }

    private static AdminModelResult submit_admin_bulk (string path, Database database, Model model,
                                                       AccountSession session, FormData form,
                                                       AdminModelPolicy? policy) throws DatabaseError {
        if (policy == null)
            throw new DatabaseError.INVALID_VALUE ("Action groupée indisponible");
        var bulk = policy.find_bulk_action (form.lookup ("bulk_action"));
        if (bulk == null)
            throw new DatabaseError.INVALID_VALUE ("Action groupée inconnue");
        if (!session.allows (model.table_name + "." + bulk.permission_action))
            return new AdminModelResult (403, session);
        Filter[]? allowed = policy.filters (session, bulk.permission_action);
        if (allowed == null)
            return new AdminModelResult (403, session);

        var selected_set = new GenericSet<int64?> (int64_hash, int64_equal);
        var selected_list = new GenericArray<int64?> ();
        foreach (unowned string key in form.get_names ()) {
            if (!key.has_prefix ("selected_"))
                continue;
            int64 record_id;
            if (!parse_decimal (key.substring ("selected_".length), out record_id)
                || record_id <= 0 || form.lookup (key) != "1")
                throw new DatabaseError.INVALID_VALUE ("Identifiant de sélection invalide");
            if (!selected_set.contains (record_id)) {
                selected_set.add (record_id);
                selected_list.add (record_id);
            }
        }
        if (selected_list.length == 0 || selected_list.length > 200)
            throw new DatabaseError.INVALID_VALUE ("Sélectionnez entre 1 et 200 enregistrements");
        selected_list.sort ((a, b) => a < b ? -1 : (a > b ? 1 : 0));

        bool outside_scope = false;
        bool missing = false;
        try {
            database.transaction (db => {
                for (uint i = 0; i < selected_list.length; i++) {
                    int64 record_id = selected_list[i];
                    if (!db.lock_record (model, record_id)) {
                        missing = true;
                        throw new DatabaseError.INVALID_VALUE ("Enregistrement introuvable");
                    }
                    if (!admin_scope_matches (db, model, record_id, allowed)) {
                        outside_scope = true;
                        throw new DatabaseError.INVALID_VALUE ("Enregistrement hors périmètre autorisé");
                    }
                    bool mutated = bulk.handler (db, model, record_id, session);
                    if (!mutated)
                        continue;
                    bool still_exists = db.query ("SELECT id FROM " + model.table + " WHERE id = $1",
                        { record_id.to_string () }).length != 0;
                    if (still_exists && !admin_scope_matches (db, model, record_id, allowed)) {
                        outside_scope = true;
                        throw new DatabaseError.INVALID_VALUE ("L’enregistrement sort du périmètre autorisé");
                    }
                    if (policy.audit)
                        AdminAudit.append (db, session, model, "bulk:" + bulk.name, record_id);
                }
            });
        } catch (DatabaseError error) {
            if (outside_scope)
                return new AdminModelResult (403, session);
            if (missing)
                return new AdminModelResult (404);
            throw error;
        }
        return new AdminModelResult (303, null, null, path);
    }

    private static bool admin_scope_matches (Database db, Model model, int64 id, Filter[] allowed)
                                             throws DatabaseError {
        return allowed.length == 0 || model.query ()
            .filter (new Filter ("id", id.to_string ()))
            .where (allowed)
            .exists (db);
    }

    private static bool admin_change (Database database, Model model, string action,
                                      FormData form, ManyToMany? relation, ref int64 id)
                                     throws DatabaseError {
        if (action == "delete")
            return model.remove (database, id);
        string?[] values = {};
        // The ORM still takes raw values: custom field normalization need not be idempotent.
        foreach (var field in model.get_columns ()) {
            string? value = form.lookup ("field_" + field.name);
            values += field.nullable && value == "" ? null : value;
        }
        if (relation == null) {
            if (action == "update")
                return model.update (database, id, values);
            id = model.insert (database, values);
            return true;
        }

        // Each selected target is represented by its own control name.
        if (form.lookup ("related") != "1")
            throw new DatabaseError.INVALID_VALUE ("Formulaire de relation invalide");
        int64[] target_ids = {};
        foreach (unowned string key in form.get_names ()) {
            if (!key.has_prefix ("related_"))
                continue;
            int64 target_id;
            if (!parse_decimal (key.substring ("related_".length), out target_id)
                || target_id <= 0 || form.lookup (key) != "1")
                throw new DatabaseError.INVALID_VALUE ("Identifiant de relation invalide");
            target_ids += target_id;
        }
        int64 related_source = id;
        bool saved = database.write (() => {
            if (action == "create")
                related_source = model.insert (database, values);
            else if (!model.update (database, related_source, values))
                return false;
            relation.replace_in_transaction (database, related_source, target_ids);
            return true;
        });
        id = related_source;
        return saved;
    }

    private static string admin_page (string path, Database database, Model model, int offset,
                                      AdminListQuery query, AdminView auth, AccountSession session,
                                      ManyToMany? relation, string relation_label, AdminModelPolicy? policy,
                                      Filter[] visible)
                                     throws DatabaseError {
        var html = new StringBuilder ();
        auth.append_navigation (html, session);
        html.append_printf ("<h1>%s</h1>", Markup.escape_text (model.label));
        var fields = model.get_columns ();
        string permission = model.table_name + ".";
        bool can_update = session.allows (permission + "update");
        bool can_delete = session.allows (permission + "delete");
        Filter[]? updatable = policy == null ? new Filter[0] : policy.filters (session, "update");
        Filter[]? deletable = policy == null ? new Filter[0] : policy.filters (session, "delete");
        var choices = new GenericArray<Row> ();
        int relation_label_index = 0;
        string related_id = "";
        int64 related_target_id = 0;
        if (relation != null) {
            related_id = query.related_id;
            if (related_id != "") {
                if (!parse_decimal (related_id, out related_target_id) || related_target_id <= 0)
                    throw new DatabaseError.INVALID_VALUE ("Identifiant de filtre invalide");
                related_id = related_target_id.to_string ();
            }
            relation_label_index = admin_relation_label_index (relation.target.get_columns ());
            choices = admin_many_choices (database, relation);
        }
        if (session.allows (permission + "create") && (policy == null || policy.filters (session, "create") != null))
            admin_create_form (html, path, fields, session, choices, relation_label_index,
                relation != null ? relation_label : null);
        html.append ("<h2>Enregistrements</h2>");
        FullTextIndex? search_index = policy == null ? null : policy.search_index;
        string search = search_index == null ? "" : query.search;
        if (search_index != null && !search.validate ())
            throw new DatabaseError.INVALID_VALUE ("Requête de recherche invalide");
        bool search_active = search_index != null && search.strip () != "";
        string column = query.column;
        string value = query.value;
        string order = query.order;
        string direction = query.direction;
        string[] columns = { "id" };
        string[] labels = { "Identifiant" };
        foreach (var field in fields) {
            columns += field.name;
            labels += field.label;
        }
        int base_count = columns.length;
        foreach (var field in fields) {
            var foreign_key = field as ForeignKey;
            if (policy != null || foreign_key == null || !session.allows (foreign_key.target.table_name + ".view"))
                continue;
            var target_fields = foreign_key.target.get_columns ();
            int label_index = admin_relation_label_index (target_fields);
            columns += foreign_key.name + "." + (label_index == 0 ? "id" : target_fields[label_index - 1].name);
            labels += "%s (%s)".printf (foreign_key.label,
                label_index == 0 ? "Identifiant" : target_fields[label_index - 1].label);
        }
        if ((column != "" && !(column in columns)) || !(order in columns))
            throw new DatabaseError.INVALID_VALUE ("Colonne inconnue");
        if (direction != "asc" && direction != "desc")
            throw new DatabaseError.INVALID_VALUE ("Sens du tri invalide");
        if (!value.validate ())
            throw new DatabaseError.INVALID_VALUE ("Valeur de filtre invalide");
        Filter[] filters = visible;
        if (column != "" && value != "")
            filters += new EqualFilter (column, value);
        var q_builder = model.query ().where (filters).select (columns[base_count:columns.length]);
        if (relation != null && related_target_id > 0)
            q_builder = q_builder.with_membership (relation, related_target_id);
        if (search_active)
            q_builder = q_builder.search (search_index, search);
        if (!search_active || query.explicit_order)
            q_builder = q_builder.order (order, direction == "desc");
        var rows = q_builder.limit (21).offset (offset).list (database);
        uint page_size = uint.min (rows.length, 20);
        var links = new HashTable<string, GenericArray<Row>> (str_hash, str_equal);
        if (relation != null) {
            int64[] ids = {};
            for (uint i = 0; i < page_size; i++) {
                int64 id = rows[i].get_integer (0) ?? 0;
                if (id > 0)
                    ids += id;
            }
            foreach (var link in relation.list_batch (database, ids)) {
                var source_id = link.get (0);
                var group = links.lookup (source_id);
                if (group == null) {
                    group = new GenericArray<Row> ();
                    links.insert (source_id, group);
                }
                group.add (link);
            }
        }
        admin_filter (html, path, columns, labels, column, value, order, direction,
            relation == null ? null : relation_label, choices, relation_label_index, related_id,
            search_index != null, search, query.explicit_order);
        if (policy != null && policy.csv_export) {
            var export_query = new StringBuilder ();
            if (search_index != null && search != "")
                export_query.append ("q=" + Uri.escape_string (search, null, false));
            if (column != "" && value != "") {
                if (export_query.len > 0)
                    export_query.append ("&amp;");
                export_query.append_printf ("column=%s&amp;value=%s",
                    Uri.escape_string (column), Uri.escape_string (value, null, false));
            }
            if (related_id != "") {
                if (export_query.len > 0)
                    export_query.append ("&amp;");
                export_query.append ("related_id=" + related_id);
            }
            if (!search_active || query.explicit_order) {
                if (export_query.len > 0)
                    export_query.append ("&amp;");
                export_query.append_printf ("order=%s&amp;direction=%s", Uri.escape_string (order), direction);
            }
            html.append_printf ("<p><a href=\"%sexport.csv?%s\" data-vr-full-load>Exporter en CSV</a></p>",
                path, export_query.str);
        }
        var available_bulk = new GenericArray<AdminBulkAction> ();
        if (policy != null) {
            for (uint b = 0; b < policy.bulk_actions.length; b++) {
                var ba = policy.bulk_actions[b];
                if (session.allows (permission + ba.permission_action)
                    && policy.filters (session, ba.permission_action) != null)
                    available_bulk.add (ba);
            }
        }
        if (available_bulk.length > 0 && page_size > 0) {
            html.append_printf ("<form id=\"vr-bulk-form\" method=\"post\" action=\"%s\">", path);
            append_csrf (html, session.csrf_token);
            html.append ("<input type=\"hidden\" name=\"action\" value=\"bulk\">"
                + "<label>Action groupée <select name=\"bulk_action\">");
            for (uint b = 0; b < available_bulk.length; b++)
                html.append_printf ("<option value=\"%s\">%s</option>",
                    Markup.escape_text (available_bulk[b].name),
                    Markup.escape_text (available_bulk[b].label));
            html.append ("</select></label><button type=\"submit\">Appliquer à la sélection</button></form>");
        }
        for (uint i = 0; i < page_size; i++) {
            var row = rows[i];
            int64 row_id = row.get_integer (0) ?? 0;
            bool update = can_update && updatable != null && admin_scope_matches (database, model, row_id, updatable);
            bool remove = can_delete && deletable != null && admin_scope_matches (database, model, row_id, deletable);
            bool selectable = false;
            for (uint b = 0; b < available_bulk.length; b++) {
                var ba_filters = policy.filters (session, available_bulk[b].permission_action);
                if (ba_filters != null && admin_scope_matches (database, model, row_id, ba_filters)) {
                    selectable = true;
                    break;
                }
            }
            var id = Markup.escape_text (row.get (0));
            if (update || remove) {
                html.append_printf ("<form method=\"post\" action=\"%s\">", path);
                append_csrf (html, session.csrf_token);
                html.append_printf ("<input type=\"hidden\" name=\"id\" value=\"%s\">", id);
            }
            html.append_printf ("<fieldset><legend>#%s</legend>", id);
            if (selectable)
                html.append_printf ("<label><input type=\"checkbox\" form=\"vr-bulk-form\" "
                    + "name=\"selected_%s\" value=\"1\"> Sélectionner #%s</label>", id, id);
            admin_fields (html, fields, row, update);
            for (int j = base_count; j < columns.length; j++)
                html.append_printf ("<p>%s : %s</p>", Markup.escape_text (labels[j]),
                    Markup.escape_text (row.get (j) ?? "—"));
            if (relation != null)
                admin_many_fields (html, choices, links.lookup (row.get (0)),
                    relation_label_index, relation_label, update);
            if (update)
                html.append ("<button name=\"action\" value=\"update\">Enregistrer</button> ");
            if (remove)
                html.append ("<button name=\"action\" value=\"delete\" formnovalidate>Supprimer</button>");
            html.append ("</fieldset>");
            if (update || remove)
                html.append ("</form>");
        }
        var page_query = new StringBuilder ();
        if (search_index != null && search != "")
            page_query.append ("&amp;q=" + Uri.escape_string (search, null, false));
        if (column != "" && value != "") {
            page_query.append ("&amp;column=" + Uri.escape_string (column));
            page_query.append ("&amp;value=" + Uri.escape_string (value, null, false));
        }
        if (related_id != "")
            page_query.append ("&amp;related_id=" + related_id);
        if (!search_active || query.explicit_order)
            page_query.append ("&amp;order=" + Uri.escape_string (order) + "&amp;direction=" + direction);
        if (offset > 0)
            html.append_printf ("<a href=\"?offset=%d%s\">Précédent</a> ", int.max (offset - 20, 0), page_query.str);
        if (rows.length > 20 && offset <= int.MAX - 40)
            html.append_printf ("<a href=\"?offset=%d%s\">Suivant</a>", offset + 20, page_query.str);
        if (policy == null)
            admin_relation_options (html, database, fields, session);
        return admin_document (html.str);
    }

    private static void admin_filter (StringBuilder html, string path, string[] columns, string[] labels,
                                      string column, string value, string order, string direction,
                                      string? relation_label, GenericArray<Row> choices, int label_index,
                                      string related_id, bool search_enabled = false, string search = "",
                                      bool explicit_order = false) {
        html.append_printf ("<form method=\"get\" action=\"%s\">", path);
        if (search_enabled)
            html.append_printf ("<label>Rechercher <input type=\"search\" name=\"q\" value=\"%s\"></label>",
                Markup.escape_text (search));
        html.append ("<label>Colonne à filtrer <select name=\"column\"><option value=\"\">Toutes</option>");
        admin_column_options (html, columns, labels, column);
        html.append_printf ("</select></label><label>Valeur exacte <input name=\"value\" value=\"%s\"></label>",
            Markup.escape_text (value));
        if (relation_label != null) {
            html.append_printf ("<label>%s <select name=\"related_id\"><option value=\"\">Toutes</option>",
                Markup.escape_text (relation_label));
            bool found = related_id == "";
            foreach (var option in choices) {
                bool selected = option.get (0) == related_id;
                found |= selected;
                html.append_printf ("<option value=\"%s\"%s>%s (#%s)</option>", option.get (0),
                    selected ? " selected" : "", Markup.escape_text (option.get (label_index)), option.get (0));
            }
            if (!found)
                html.append_printf ("<option value=\"%s\" selected>#%s (introuvable)</option>", related_id, related_id);
            html.append ("</select></label>");
        }
        html.append ("<label>Trier par <select name=\"order\">");
        if (search_enabled) {
            html.append_printf ("<option value=\"\"%s>Pertinence / Par défaut</option>",
                !explicit_order ? " selected" : "");
            admin_column_options (html, columns, labels, explicit_order ? order : "");
        } else {
            admin_column_options (html, columns, labels, order);
        }
        html.append_printf ("</select></label><label>Sens <select name=\"direction\">"
            + "<option value=\"desc\"%s>Décroissant</option><option value=\"asc\"%s>Croissant</option>"
            + "</select></label><button>Filtrer</button> <a href=\"%s\">Effacer</a></form>",
            direction == "desc" ? " selected" : "", direction == "asc" ? " selected" : "", path);
    }

    private static GenericArray<Row> admin_many_choices (Database database, ManyToMany relation) throws DatabaseError {
        return database.query ("SELECT " + relation.target.record_columns ("t")
            + " FROM " + relation.target.table + " AS t ORDER BY t.id");
    }

    private static void admin_create_form (StringBuilder html, string path, Field[] fields, AccountSession session,
                                           GenericArray<Row> choices, int label_index, string? relation_label,
                                           FormResult? result = null, FormData? form = null) {
        html.append_printf ("<h2>Créer</h2><form method=\"post\" action=\"%s\">", path);
        append_csrf (html, session.csrf_token);
        admin_fields (html, fields, null, true, result);
        if (relation_label != null)
            admin_many_fields (html, choices, null, label_index, relation_label, true, form);
        html.append ("<button name=\"action\" value=\"create\">Ajouter</button></form>");
    }

    private static void admin_many_fields (StringBuilder html, GenericArray<Row> choices, GenericArray<Row>? links,
                                           int label_index, string label, bool editable, FormData? form = null) {
        string escaped_label = Markup.escape_text (label);
        if (links != null) {
            html.append_printf ("<p>%s : ", escaped_label);
            for (uint i = 0; i < links.length; i++) {
                if (i != 0)
                    html.append (", ");
                html.append (Markup.escape_text (links[i].get (label_index + 1)));
            }
            html.append ("</p>");
        } else if (!editable) {
            html.append_printf ("<p>%s : —</p>", escaped_label);
        }
        if (!editable)
            return;

        var selected = new GenericSet<string> (str_hash, str_equal);
        if (links != null) {
            foreach (var link in links)
                selected.add (link.get (1));
        }
        html.append_printf ("<fieldset><legend>%s</legend><input type=\"hidden\" name=\"related\" value=\"1\">",
            escaped_label);
        foreach (var option in choices) {
            string id = option.get (0);
            html.append_printf ("<label><input type=\"checkbox\" name=\"related_%s\" value=\"1\"%s> %s (#%s)</label>",
                id, selected.contains (id) || form?.lookup ("related_" + id) == "1" ? " checked" : "",
                Markup.escape_text (option.get (label_index)), id);
        }
        html.append ("</fieldset>");
    }

    private static void admin_column_options (StringBuilder html, string[] columns, string[] labels, string selected) {
        for (int i = 0; i < columns.length; i++)
            html.append_printf ("<option value=\"%s\"%s>%s</option>", columns[i],
                columns[i] == selected ? " selected" : "", Markup.escape_text (labels[i]));
    }

    private static void admin_fields (StringBuilder html, Field[] fields, Row? row, bool editable,
                                      FormResult? result = null) {
        for (int i = 0; i < fields.length; i++) {
            var field = fields[i];
            var name = "field_" + field.name;
            var value = result != null ? (result.raw (name) ?? "") : (row?.get (i + 1) ?? "");
            string disabled = editable ? "" : " disabled";
            html.append_printf ("<label>%s ", Markup.escape_text (field.label));
            if (field is BooleanField) {
                html.append_printf ("<select name=\"%s\"%s>", name, disabled);
                if (result != null && value != "0" && value != "1")
                    html.append_printf ("<option value=\"%s\" selected>%s</option>", Markup.escape_text (value),
                        value == "" ? "—" : Markup.escape_text (value));
                html.append ("<option value=\"0\">Non</option>");
                html.append_printf ("<option value=\"1\"%s>Oui</option></select>", value == "1" ? " selected" : "");
            } else {
                html.append_printf ("<input name=\"%s\" value=\"%s\"%s%s", name,
                    Markup.escape_text (value), disabled, field.nullable ? "" : " required");
                if (field is IntegerField || field is ForeignKey)
                    html.append (" inputmode=\"numeric\"");
                if (field is ForeignKey)
                    html.append_printf (" list=\"choices_%s\"", field.name);
                html.append (">");
            }
            var error = result?.field_error (name);
            if (error != null)
                html.append_printf (" <span role=\"alert\">%s</span>", Markup.escape_text (error));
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

    internal class AdminAuditQuery : Object {
        public string action = "";
        public string since = "";
        public string until = "";
        public string? offset;
        public string model = "";
        public string actor = "";
        public string correlation_id = "";

        public AdminAuditQuery (HashTable<string, string>? query) {
            if (query == null)
                return;
            action = query.lookup ("action") ?? "";
            since = query.lookup ("since") ?? "";
            until = query.lookup ("until") ?? "";
            offset = query.lookup ("offset");
            model = (query.lookup ("model") ?? "").strip ();
            actor = (query.lookup ("actor") ?? "").strip ();
            correlation_id = (query.lookup ("correlation_id") ?? "").strip ();
        }
    }

    private static int64? audit_bound (string text, bool end_of_day) throws DatabaseError {
        if (text == "")
            return null;
        if (text.validate () && text.length <= 20) {
            int64 seconds = 0;
            if (Regex.match_simple ("^-?[0-9]+\\z", text) && parse_decimal (text, out seconds)
                && new DateTime.from_unix_utc (seconds) != null)
                return seconds;
            if (Regex.match_simple ("^[0-9]{4}-[0-9]{2}-[0-9]{2}\\z", text)) {
                var midnight = new DateTime.from_iso8601 (text + "T00:00:00Z", null);
                if (midnight != null)
                    return midnight.to_unix () + (end_of_day ? 86399 : 0);
            }
        }
        throw new DatabaseError.INVALID_VALUE ("Date UTC invalide (AAAA-MM-JJ ou secondes Unix)");
    }

    private static void handle_admin_audit (Application app, Soup.ServerMessage message, string path,
                                            Database database, HashTable<string, string>? query,
                                            AdminAuth auth, string permission, bool wants_csv,
                                            bool enable_csv_export, int csv_max_rows) {
        string? token = AdminAuth.session_token (message);
        if (!valid_token (token)) {
            auth.require_login (message);
            return;
        }
        var input = new AdminAuditQuery (query);
        if (auth.executor != null && database == auth.database) {
            app.run_database (message, auth.executor, database,
                admin_audit_work (path, input, auth.view (), token, permission, wants_csv, enable_csv_export, csv_max_rows),
                (message, result, error) => {
                    if (error != null)
                        admin_error (message, error);
                    else
                        reply_admin_model (message, auth, (AdminModelResult) result);
                });
            return;
        }
        try {
            var session = auth.session (message);
            reply_admin_model (message, auth,
                load_admin_audit (path, database, input, auth.view (), session, permission,
                    wants_csv, enable_csv_export, csv_max_rows));
        } catch (DatabaseError error) {
            admin_error (message, error);
        }
    }

    private static DatabaseWork admin_audit_work (string path, AdminAuditQuery query, AdminView auth,
                                                  string token, string permission, bool wants_csv,
                                                  bool enable_csv_export, int csv_max_rows) {
        return db => load_admin_audit (path, db, query, auth, auth.store (db).find_session (token),
            permission, wants_csv, enable_csv_export, csv_max_rows);
    }

    private static AdminModelResult load_admin_audit (string path, Database database, AdminAuditQuery query,
                                                      AdminView auth, AccountSession? session, string permission,
                                                      bool wants_csv, bool enable_csv_export, int csv_max_rows)
                                                      throws DatabaseError {
        if (session == null)
            return new AdminModelResult (303);
        if (!session.allows (permission))
            return new AdminModelResult (403, session);
        if (!query.model.validate () || query.model.length > 256
            || !query.action.validate () || query.action.length > 256
            || !query.actor.validate () || query.actor.length > 256
            || !query.correlation_id.validate () || query.correlation_id.length > 256)
            throw new DatabaseError.INVALID_VALUE ("Filtre d’audit invalide");

        string? model_filter = query.model != "" ? query.model : null;
        string? actor_filter = query.actor != "" ? query.actor : null;
        string? cid_filter = query.correlation_id != "" ? query.correlation_id : null;
        string? action = query.action != "" ? query.action : null;
        int64? since = audit_bound (query.since, false);
        int64? until = audit_bound (query.until, true);

        if (wants_csv) {
            var csv = new StringBuilder ("id,actor,model,action,record_id,occurred_at,correlation_id\r\n");
            int exported = 0;
            int remaining = csv_max_rows;
            while (remaining > 0) {
                int batch_size = int.min (1000, remaining);
                var batch = AdminAudit.list (database, model_filter, actor_filter, batch_size, exported,
                    cid_filter, action, since, until);
                for (uint r = 0; r < batch.length; r++) {
                    var row = batch[r];
                    for (int c = 0; c < 7; c++) {
                        if (c != 0)
                            csv.append_c (',');
                        csv.append (AdminModelPolicy.escape_csv_cell (row.get (c)));
                    }
                    csv.append ("\r\n");
                    exported++;
                }
                if (batch.length < batch_size)
                    break;
                remaining -= (int) batch.length;
            }
            return new AdminModelResult.csv_download (csv.str, "admin-audit.csv");
        }

        int offset = 0;
        if (query.offset != null && (!int.try_parse (query.offset, out offset) || offset < 0
            || offset > int.MAX - 20))
            return new AdminModelResult (400);

        var rows = AdminAudit.list (database, model_filter, actor_filter, 21, offset, cid_filter, action, since, until);
        return new AdminModelResult (200, null,
            admin_audit_page (path, rows, offset, query, auth, session, enable_csv_export));
    }

    private static string admin_audit_page (string path, GenericArray<Row> rows, int offset,
                                            AdminAuditQuery query, AdminView auth, AccountSession session,
                                            bool enable_csv_export) {
        var html = new StringBuilder ();
        auth.append_navigation (html, session);
        html.append ("<h1>Journal d’audit</h1>");
        html.append_printf ("<form method=\"get\" action=\"%s\">", path);
        html.append_printf ("<label>Modèle <input name=\"model\" value=\"%s\"></label>",
            Markup.escape_text (query.model));
        html.append_printf ("<label>Acteur <input name=\"actor\" value=\"%s\"></label>",
            Markup.escape_text (query.actor));
        html.append_printf ("<label>Corrélation (X-Request-ID) <input name=\"correlation_id\" value=\"%s\"></label>",
            Markup.escape_text (query.correlation_id));
        html.append_printf ("<label>Action <input name=\"action\" value=\"%s\"></label>", Markup.escape_text (query.action));
        html.append_printf ("<label>Depuis (UTC) <input name=\"since\" value=\"%s\"></label>", Markup.escape_text (query.since));
        html.append_printf ("<label>Jusqu’au (UTC) <input name=\"until\" value=\"%s\"></label>", Markup.escape_text (query.until));
        html.append ("<small>AAAA-MM-JJ ou secondes Unix, bornes incluses.</small>");
        html.append_printf ("<button>Filtrer</button> <a href=\"%s\">Effacer</a></form>", path);

        var filter_query = new StringBuilder ();
        string[] names = { "model", "actor", "correlation_id", "action", "since", "until" };
        string[] values = { query.model, query.actor, query.correlation_id, query.action, query.since, query.until };
        for (int i = 0; i < names.length; i++) {
            if (values[i] == "")
                continue;
            if (filter_query.len > 0)
                filter_query.append ("&amp;");
            filter_query.append (names[i] + "=" + Uri.escape_string (values[i], null, false));
        }
        if (enable_csv_export) {
            string suffix = filter_query.len > 0 ? ("?" + filter_query.str) : "";
            html.append_printf ("<p><a href=\"%sexport.csv%s\" data-vr-full-load>Exporter en CSV</a></p>",
                path, suffix);
        }

        uint page_size = uint.min (rows.length, 20);
        if (page_size == 0) {
            html.append ("<p>Aucune entrée d’audit.</p>");
        } else {
            html.append ("<table><thead><tr><th>#</th><th>Date (UTC)</th><th>Acteur</th><th>Modèle</th>"
                + "<th>Action</th><th>Enregistrement</th><th>Corrélation</th></tr></thead><tbody>");
            for (uint i = 0; i < page_size; i++) {
                var row = rows[i];
                string raw_ts = row.get (5) ?? "";
                string formatted_ts = raw_ts;
                int64 unix_ts = 0;
                if (parse_decimal (raw_ts, out unix_ts)) {
                    var dt = new DateTime.from_unix_utc (unix_ts);
                    formatted_ts = dt.format ("%Y-%m-%d %H:%M:%S UTC");
                }
                string cid = row.get (6) ?? "—";
                html.append_printf (
                    "<tr><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>",
                    Markup.escape_text (row.get (0) ?? ""),
                    Markup.escape_text (formatted_ts),
                    Markup.escape_text (row.get (1) ?? ""),
                    Markup.escape_text (row.get (2) ?? ""),
                    Markup.escape_text (row.get (3) ?? ""),
                    Markup.escape_text (row.get (4) ?? ""),
                    Markup.escape_text (cid));
            }
            html.append ("</tbody></table>");
        }

        string page_suffix = filter_query.len > 0 ? ("&amp;" + filter_query.str) : "";
        if (offset > 0)
            html.append_printf ("<a href=\"?offset=%d%s\">Précédent</a> ", int.max (offset - 20, 0), page_suffix);
        if (rows.length > 20 && offset <= int.MAX - 40)
            html.append_printf ("<a href=\"?offset=%d%s\">Suivant</a>", offset + 20, page_suffix);
        return admin_document (html.str);
    }

    private static void reply_admin_sessions (Application app, Soup.ServerMessage message,
                                              AdminAuth auth, AdminModelResult result) {
        if (result.clear_session_cookie) {
            auth.clear_session_cookie (app, message);
            auth.require_login (message);
            return;
        }
        reply_admin_model (message, auth, result);
    }

    private static void handle_admin_sessions_list (Application app, Soup.ServerMessage message, string path,
                                                    Database database, AdminAuth auth) {
        string? token = AdminAuth.session_token (message);
        if (!valid_token (token)) {
            auth.require_login (message);
            return;
        }
        if (auth.executor != null && database == auth.database) {
            app.run_database (message, auth.executor, database,
                admin_sessions_list_work (path, auth.view (), token),
                (message, result, error) => {
                    if (error != null)
                        admin_error (message, error);
                    else
                        reply_admin_sessions (app, message, auth, (AdminModelResult) result);
                });
            return;
        }
        try {
            var session = auth.session (message);
            reply_admin_sessions (app, message, auth,
                load_admin_sessions (path, database, auth.view (), session, token));
        } catch (DatabaseError error) {
            admin_error (message, error);
        }
    }

    private static DatabaseWork admin_sessions_list_work (string path, AdminView auth, string token) {
        return db => load_admin_sessions (path, db, auth, auth.store (db).find_session (token), token);
    }

    private static AdminModelResult load_admin_sessions (string path, Database database, AdminView auth,
                                                         AccountSession? session, string token)
                                                         throws DatabaseError {
        if (session == null)
            return new AdminModelResult (303);
        var sessions = auth.store (database).list_sessions (session.username, token);
        return new AdminModelResult (200, null, admin_sessions_page (path, sessions, auth, session));
    }

    private static string admin_sessions_page (string path, GenericArray<SessionInfo> sessions,
                                               AdminView auth, AccountSession session) {
        var html = new StringBuilder ();
        auth.append_navigation (html, session);
        html.append ("<h1>Sessions actives</h1>");
        html.append_printf ("<p>Compte : <strong>%s</strong></p>", Markup.escape_text (session.username));

        bool has_others = false;
        for (uint i = 0; i < sessions.length; i++) {
            if (!sessions[i].is_current) {
                has_others = true;
                break;
            }
        }
        if (has_others) {
            html.append_printf ("<form method=\"post\" action=\"%s\">", path);
            append_csrf (html, session.csrf_token);
            html.append ("<input type=\"hidden\" name=\"action\" value=\"revoke_others\">"
                + "<button type=\"submit\">Révoquer les autres sessions</button></form>");
        }

        if (sessions.length == 0) {
            html.append ("<p>Aucune session active.</p>");
        } else {
            html.append ("<table><thead><tr><th>Identifiant</th><th>Création (UTC)</th>"
                + "<th>Expiration (UTC)</th><th>Statut</th><th>Action</th></tr></thead><tbody>");
            for (uint i = 0; i < sessions.length; i++) {
                var info = sessions[i];
                string created = new DateTime.from_unix_utc (info.created_at).format ("%Y-%m-%d %H:%M:%S UTC");
                string expires = new DateTime.from_unix_utc (info.expires_at).format ("%Y-%m-%d %H:%M:%S UTC");
                string status_badge = info.is_current
                    ? "<strong>Session courante</strong>"
                    : "Active";
                html.append_printf ("<tr><td><code>%s</code></td><td>%s</td><td>%s</td><td>%s</td><td>",
                    Markup.escape_text (info.id),
                    Markup.escape_text (created),
                    Markup.escape_text (expires),
                    status_badge);
                html.append_printf ("<form method=\"post\" action=\"%s\">", path);
                append_csrf (html, session.csrf_token);
                html.append ("<input type=\"hidden\" name=\"action\" value=\"revoke\">");
                html.append_printf ("<input type=\"hidden\" name=\"session_id\" value=\"%s\">",
                    Markup.escape_text (info.id));
                html.append ("<button type=\"submit\">Révoquer</button></form></td></tr>");
            }
            html.append ("</tbody></table>");
        }
        return admin_document (html.str);
    }

    private static void handle_admin_sessions_change (Application app, Soup.ServerMessage message, string path,
                                                      Database database, AdminAuth auth, bool audit) {
        string? token = AdminAuth.session_token (message);
        if (!valid_token (token)) {
            auth.require_login (message);
            return;
        }
        uint form_status = 405;
        FormData? form = null;
        if (message.get_method () == "POST")
            form = read_admin_form (app, message, out form_status);
        if (auth.executor != null && database == auth.database) {
            app.run_database (message, auth.executor, database,
                admin_sessions_change_work (path, token, form, form_status, audit, auth.groups_enabled),
                (message, result, error) => {
                    if (error != null)
                        admin_error (message, error);
                    else
                        reply_admin_sessions (app, message, auth, (AdminModelResult) result);
                });
            return;
        }
        try {
            reply_admin_sessions (app, message, auth,
                submit_admin_sessions_change (path, database, auth.view ().store (database), auth.session (message), token,
                    form, form_status, audit));
        } catch (DatabaseError error) {
            admin_error (message, error);
        }
    }

    private static DatabaseWork admin_sessions_change_work (string path, string token,
                                                            FormData? form, uint form_status, bool audit, bool groups) {
        return db => {
            var store = AuthStore.configured (db, groups);
            return submit_admin_sessions_change (path, db, store, store.find_session (token), token,
                form, form_status, audit);
        };
    }

    private static AdminModelResult submit_admin_sessions_change (string path, Database database, AuthStore store,
                                                                  AccountSession? session, string token,
                                                                  FormData? form, uint form_status,
                                                                  bool audit) throws DatabaseError {
        if (session == null)
            return new AdminModelResult (303);
        if (form == null)
            return new AdminModelResult (form_status);
        if (!secure_equal (form.lookup ("csrf"), session.csrf_token))
            return new AdminModelResult (403);
        string? action = form.lookup ("action");
        if (action == "revoke") {
            string? session_id = form.lookup ("session_id");
            if (!valid_session_id (session_id))
                throw new DatabaseError.INVALID_VALUE ("Identifiant de session invalide");
            bool is_current = secure_equal (session_id, session_id_for_hash (token_hash (token)));
            if (!store.revoke_session (session.username, session_id))
                return new AdminModelResult (404);
            if (audit)
                AdminAudit.append_session_action (database, session, "revoke_session", 1);
            if (is_current) {
                var logout_result = new AdminModelResult (303);
                logout_result.clear_session_cookie = true;
                return logout_result;
            }
            return new AdminModelResult (303, null, null, path);
        }
        if (action == "revoke_others") {
            int count = store.revoke_other_sessions (token);
            if (audit)
                AdminAudit.append_session_action (database, session, "revoke_other_sessions", count);
            return new AdminModelResult (303, null, null, path);
        }
        throw new DatabaseError.INVALID_VALUE ("Action inconnue");
    }
}
