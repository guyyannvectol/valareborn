namespace ValaReborn {
    /** Return the allowed rows for an action; null denies and an empty array allows all rows. */
    public delegate Filter[]? AdminRecordScope (AccountSession session, string action);

    /** Execute a bulk action on one locked and individually authorized record. Return true if mutated. */
    public delegate bool AdminBulkRecordHandler (Database db, Model model, int64 id, AccountSession session)
        throws DatabaseError;

    /** A bulk action registered on an AdminModelPolicy, checked per record and logged in AdminAudit. */
    public class AdminBulkAction : Object {
        public string name { get; private set; }
        public string label { get; private set; }
        public string permission_action { get; private set; }
        internal AdminBulkRecordHandler handler;

        public AdminBulkAction (string name, string label, string permission_action,
                                owned AdminBulkRecordHandler handler) throws DatabaseError {
            if (!Model.is_identifier (name) || name == "create" || name == "update"
                || name == "delete" || name == "bulk"
                || !Model.is_identifier (permission_action) || label == "" || !label.validate ())
                throw new DatabaseError.INVALID_VALUE ("Action groupée invalide : " + name);
            this.name = name;
            this.label = label;
            this.permission_action = permission_action;
            this.handler = (owned) handler;
        }

        /** Built-in bulk deletion reusing the model's delete permission and row-level scope. */
        public AdminBulkAction.delete (string name = "bulk_delete",
                                       string label = "Supprimer la sélection") throws DatabaseError {
            this (name, label, "delete", bulk_delete_record);
        }

        private static bool bulk_delete_record (Database db, Model model, int64 id, AccountSession session)
                                                throws DatabaseError {
            return model.remove (db, id);
        }
    }

    public class AdminModelPolicy : Object {
        private AdminRecordScope? scope;
        internal bool audit;
        internal Model? bound_model = null;
        internal GenericArray<AdminBulkAction> bulk_actions = new GenericArray<AdminBulkAction> ();
        public bool csv_export { get; private set; default = false; }
        public int csv_max_rows { get; private set; default = 10000; }
        public FullTextIndex? search_index { get; private set; default = null; }

        /** The callback may run on a database worker. Supply an immutable, thread-safe policy. */
        public AdminModelPolicy (owned AdminRecordScope? scope = null, bool audit = false) {
            this.scope = (owned) scope;
            this.audit = audit;
        }

        /** Opt in to full-text search in the admin list and CSV export using a FullTextIndex on the same model. */
        public void enable_search (FullTextIndex index) throws DatabaseError {
            if (bound_model != null && index.model != bound_model)
                throw new DatabaseError.INVALID_MODEL ("L’index plein texte appartient à un autre modèle");
            search_index = index;
        }

        /** Opt in to authenticated, scoped RFC 4180 CSV export on this admin model. */
        public void enable_csv_export (int max_rows = 10000) throws DatabaseError {
            if (max_rows < 1 || max_rows > 100000)
                throw new DatabaseError.INVALID_VALUE ("Limite d’export CSV invalide");
            csv_export = true;
            csv_max_rows = max_rows;
        }

        /**
         * Encode one CSV cell per RFC 4180 while neutralizing spreadsheet formula injection
         * for values starting with '=', '+', '-', '@', '\t' or '\r'.
         */
        public static string escape_csv_cell (string? value) {
            string cell = value ?? "";
            if (cell.length > 0) {
                char first = cell[0];
                if (first == '=' || first == '+' || first == '-' || first == '@'
                    || first == '\t' || first == '\r')
                    cell = "'" + cell;
            }
            if (cell.contains (",") || cell.contains ("\"") || cell.contains ("\r") || cell.contains ("\n"))
                return "\"" + cell.replace ("\"", "\"\"") + "\"";
            return cell;
        }

        /** Register a bulk action evaluated per record inside the same policy and transaction. */
        public void add_bulk_action (AdminBulkAction action) throws DatabaseError {
            for (uint i = 0; i < bulk_actions.length; i++) {
                if (bulk_actions[i].name == action.name)
                    throw new DatabaseError.INVALID_VALUE ("Action groupée en double : " + action.name);
            }
            bulk_actions.add (action);
        }

        internal AdminBulkAction? find_bulk_action (string? name) {
            if (name == null)
                return null;
            for (uint i = 0; i < bulk_actions.length; i++) {
                if (bulk_actions[i].name == name)
                    return bulk_actions[i];
            }
            return null;
        }

        internal Filter[]? filters (AccountSession session, string action) {
            return scope == null ? new Filter[0] : scope (session, action);
        }
    }

    public class AdminAudit : Object {
        private AdminAudit () {}

        public static Migration migration (int version) {
            string columns = "actor TEXT NOT NULL, model TEXT NOT NULL, action TEXT NOT NULL, "
                + "record_id BIGINT NOT NULL, occurred_at BIGINT NOT NULL, correlation_id TEXT)";
            string idx = "CREATE INDEX vr_admin_audit_correlation_idx ON vr_admin_audit (correlation_id) "
                + "WHERE correlation_id IS NOT NULL";
            return new Migration (version,
                { "CREATE TABLE vr_admin_audit (id INTEGER PRIMARY KEY, " + columns, idx },
                { "CREATE TABLE vr_admin_audit (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, " + columns, idx });
        }

        /** Upgrade migration adding correlation_id to a vr_admin_audit table created before 0.20.0. */
        public static Migration correlation_migration (int version) {
            string alter = "ALTER TABLE vr_admin_audit ADD COLUMN correlation_id TEXT";
            string idx = "CREATE INDEX vr_admin_audit_correlation_idx ON vr_admin_audit (correlation_id) "
                + "WHERE correlation_id IS NOT NULL";
            return new Migration (version, { alter, idx }, { alter, idx });
        }

        private static bool has_correlation_column (Database db) throws DatabaseError {
            if (db.is_postgres) {
                return db.query (
                    "SELECT 1 FROM information_schema.columns "
                    + "WHERE table_schema = current_schema() AND table_name = 'vr_admin_audit' "
                    + "AND column_name = 'correlation_id'").length != 0;
            }
            return db.query (
                "SELECT 1 FROM pragma_table_info('vr_admin_audit') WHERE name = 'correlation_id'").length != 0;
        }

        /** Record an audit entry, automatically attaching the active correlation_id when null. */
        public static void record (Database db, string actor, string model_table,
                                   string action, int64 id, string? correlation_id = null) throws DatabaseError {
            if (actor == "" || !actor.validate () || !Model.is_identifier (model_table)
                || action == "" || !action.validate () || id <= 0)
                throw new DatabaseError.INVALID_VALUE ("Entrée d’audit invalide");
            if (correlation_id != null && !Observability.is_valid_correlation_id (correlation_id))
                throw new DatabaseError.INVALID_VALUE ("Identifiant de corrélation invalide");
            string? cid = correlation_id ?? Observability.current_correlation_id ();
            string ts = new DateTime.now_utc ().to_unix ().to_string ();
            if (has_correlation_column (db)) {
                db.query ("INSERT INTO vr_admin_audit (actor, model, action, record_id, occurred_at, correlation_id) "
                    + "VALUES ($1, $2, $3, $4, $5, $6)",
                    { actor, model_table, action, id.to_string (), ts, cid });
            } else {
                db.query ("INSERT INTO vr_admin_audit (actor, model, action, record_id, occurred_at) "
                    + "VALUES ($1, $2, $3, $4, $5)",
                    { actor, model_table, action, id.to_string (), ts });
            }
        }

        internal static void append (Database db, AccountSession session, Model model,
                                     string action, int64 id, string? correlation_id = null) throws DatabaseError {
            record (db, session.username, model.table_name, action, id, correlation_id);
        }

        internal static void append_export (Database db, AccountSession session, Model model,
                                            int64 row_count, string? correlation_id = null) throws DatabaseError {
            if (row_count < 0)
                row_count = 0;
            string? cid = correlation_id ?? Observability.current_correlation_id ();
            string ts = new DateTime.now_utc ().to_unix ().to_string ();
            if (has_correlation_column (db)) {
                db.query ("INSERT INTO vr_admin_audit (actor, model, action, record_id, occurred_at, correlation_id) "
                    + "VALUES ($1, $2, $3, $4, $5, $6)",
                    { session.username, model.table_name, "export_csv", row_count.to_string (), ts, cid });
            } else {
                db.query ("INSERT INTO vr_admin_audit (actor, model, action, record_id, occurred_at) "
                    + "VALUES ($1, $2, $3, $4, $5)",
                    { session.username, model.table_name, "export_csv", row_count.to_string (), ts });
            }
        }

        internal static void append_session_action (Database db, AccountSession session, string action,
                                                    int64 count, string? correlation_id = null) throws DatabaseError {
            if (count < 0)
                count = 0;
            string? cid = correlation_id ?? Observability.current_correlation_id ();
            string ts = new DateTime.now_utc ().to_unix ().to_string ();
            if (has_correlation_column (db)) {
                db.query ("INSERT INTO vr_admin_audit (actor, model, action, record_id, occurred_at, correlation_id) "
                    + "VALUES ($1, $2, $3, $4, $5, $6)",
                    { session.username, "vr_sessions", action, count.to_string (), ts, cid });
            } else {
                db.query ("INSERT INTO vr_admin_audit (actor, model, action, record_id, occurred_at) "
                    + "VALUES ($1, $2, $3, $4, $5)",
                    { session.username, "vr_sessions", action, count.to_string (), ts });
            }
        }

        /** Query audit entries ordered from newest to oldest. Column 6 is correlation_id (or null). */
        public static GenericArray<Row> list (Database db, string? model_table = null,
                                              string? actor = null, int limit = 100, int offset = 0,
                                              string? correlation_id = null, string? action = null,
                                              int64? since = null, int64? until = null)
                                              throws DatabaseError {
            if (since != null && until != null && since > until)
                throw new DatabaseError.INVALID_VALUE ("Plage de dates inversée");
            if (limit < 1 || limit > 1000 || offset < 0)
                throw new DatabaseError.INVALID_VALUE ("Pagination invalide");
            bool with_cid = has_correlation_column (db);
            if (!with_cid && correlation_id != null)
                return new GenericArray<Row> ();
            var where = new StringBuilder ();
            string?[] params = {};
            if (model_table != null) {
                params += model_table;
                where.append (" WHERE model = $%d".printf (params.length));
            }
            if (actor != null) {
                params += actor;
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append ("actor = $%d".printf (params.length));
            }
            if (correlation_id != null) {
                params += correlation_id;
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append ("correlation_id = $%d".printf (params.length));
            }
            if (action != null) {
                params += action;
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append ("action = $%d".printf (params.length));
            }
            if (since != null) {
                params += since.to_string ();
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append ("occurred_at >= $%d".printf (params.length));
            }
            if (until != null) {
                params += until.to_string ();
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append ("occurred_at <= $%d".printf (params.length));
            }
            params += limit.to_string ();
            int lim_idx = params.length;
            params += offset.to_string ();
            int off_idx = params.length;
            string select_cols = with_cid
                ? "id, actor, model, action, record_id, occurred_at, correlation_id"
                : "id, actor, model, action, record_id, occurred_at, NULL";
            return db.query ("SELECT " + select_cols + " FROM vr_admin_audit"
                + where.str + " ORDER BY id DESC LIMIT $%d OFFSET $%d".printf (lim_idx, off_idx), params);
        }
    }
}
