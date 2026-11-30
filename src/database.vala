namespace ValaReborn {
    public errordomain DatabaseError {
        CONNECTION,
        QUERY,
        MIGRATION,
        INVALID_MODEL,
        INVALID_VALUE
    }

    public class Row : Object {
        private string?[] cells;

        internal Row (int width) { cells = new string?[width]; }
        internal void put (int index, string? value) { cells[index] = value; }
        public new unowned string? get (int index) { return cells[index]; }
    }

    public class Migration : Object {
        public int version { get; private set; }
        public string[] sqlite;
        public string[] postgres;

        public Migration (int version, string[] sqlite, string[]? postgres = null) {
            this.version = version;
            this.sqlite = sqlite;
            this.postgres = postgres ?? sqlite;
        }
    }

    public class Database : Object {
        private Sqlite.Database? sqlite_connection;
        private Postgres.Database? postgres_connection;

        public Database.sqlite (string path) throws DatabaseError {
            Sqlite.Database connection;
            if (Sqlite.Database.open (path, out connection) != Sqlite.OK)
                throw new DatabaseError.CONNECTION (connection.errmsg ());
            sqlite_connection = (owned) connection;
            sqlite_connection.busy_timeout (3000);
            query ("PRAGMA foreign_keys = ON");
        }

        public Database.postgres (string connection_string) throws DatabaseError {
            postgres_connection = Postgres.connect_db (connection_string);
            if (postgres_connection.get_status () != Postgres.ConnectionStatus.OK)
                throw new DatabaseError.CONNECTION (postgres_connection.get_error_message ());
        }

        /** Executes one SQL statement. Use $1, $2, etc. for parameters on both backends. */
        public GenericArray<Row> query (string sql, string[] values = {}) throws DatabaseError {
            var rows = new GenericArray<Row> ();
            if (postgres_connection != null) {
                var result = postgres_connection.exec_params (sql, values.length, null, values, null, null, 0);
                var status = result.get_status ();
                if (status != Postgres.ExecStatus.COMMAND_OK && status != Postgres.ExecStatus.TUPLES_OK)
                    throw new DatabaseError.QUERY (result.get_error_message ());
                for (int i = 0; i < result.get_n_tuples (); i++) {
                    var row = new Row (result.get_n_fields ());
                    for (int j = 0; j < result.get_n_fields (); j++)
                        row.put (j, result.is_null (i, j) ? null : result.get_value (i, j));
                    rows.add (row);
                }
                return rows;
            }

            Sqlite.Statement statement;
            unowned string tail;
            if (sqlite_connection.prepare_v2 (sql, -1, out statement, out tail) != Sqlite.OK)
                throw new DatabaseError.QUERY (sqlite_connection.errmsg ());
            if (statement == null || tail.strip () != "" || statement.bind_parameter_count () != values.length)
                throw new DatabaseError.QUERY ("Instruction SQL ou paramètres invalides");
            for (int i = 0; i < values.length; i++) {
                int index = statement.bind_parameter_index ("$%d".printf (i + 1));
                if (statement.bind_text (index, values[i]) != Sqlite.OK)
                    throw new DatabaseError.QUERY (sqlite_connection.errmsg ());
            }
            int status;
            while ((status = statement.step ()) == Sqlite.ROW) {
                var row = new Row (statement.column_count ());
                for (int i = 0; i < statement.column_count (); i++)
                    row.put (i, statement.column_text (i));
                rows.add (row);
            }
            if (status != Sqlite.DONE)
                throw new DatabaseError.QUERY (sqlite_connection.errmsg ());
            return rows;
        }

        public void migrate (Migration[] changes) throws DatabaseError {
            for (int i = 0; i < changes.length; i++) {
                if (changes[i].version != i + 1)
                    throw new DatabaseError.MIGRATION ("Les migrations doivent être numérotées de 1 à N");
            }
            query (postgres_connection == null ? "BEGIN IMMEDIATE" : "BEGIN");
            try {
                if (postgres_connection != null)
                    query ("SELECT pg_advisory_xact_lock(1985, 76701)");
                query ("CREATE TABLE IF NOT EXISTS vr_migrations (version INTEGER PRIMARY KEY)");
                var applied = query ("SELECT version FROM vr_migrations ORDER BY version");
                if (applied.length > changes.length)
                    throw new DatabaseError.MIGRATION ("La base utilise une version plus récente");
                for (uint i = 0; i < applied.length; i++) {
                    if (applied[i].get (0) != (i + 1).to_string ())
                        throw new DatabaseError.MIGRATION ("Historique de migrations incohérent");
                }
                for (int i = (int) applied.length; i < changes.length; i++) {
                    foreach (string sql in postgres_connection == null ? changes[i].sqlite : changes[i].postgres)
                        query (sql);
                    query ("INSERT INTO vr_migrations (version) VALUES ($1)", { changes[i].version.to_string () });
                }
                query ("COMMIT");
            } catch (DatabaseError error) {
                try { query ("ROLLBACK"); }
                catch (DatabaseError rollback) { warning ("%s", rollback.message); }
                throw error;
            }
        }
    }

    public class TextField : Object {
        public string name { get; private set; }
        public string label { get; private set; }
        public int max_length { get; private set; }

        public TextField (string name, string label, int max_length = 200) {
            this.name = name;
            this.label = label;
            this.max_length = max_length;
        }
    }

    /** Small relational model for records with an integer ID and required text fields. */
    public class Model : Object {
        private string table;
        private TextField[] fields;
        private string columns;
        public string label { get; private set; }

        public Model (string table, string label, TextField[] fields) throws DatabaseError {
            if (!is_identifier (table) || table == "vr_migrations" || fields.length == 0)
                throw new DatabaseError.INVALID_MODEL ("Table ou champs invalides");
            this.table = quote (table);
            this.label = label;
            this.fields = fields;
            var names = new GenericSet<string> (str_hash, str_equal);
            names.add ("id");
            var list = new StringBuilder ();
            foreach (var field in fields) {
                if (!is_identifier (field.name) || !names.add (field.name) || field.max_length <= 0)
                    throw new DatabaseError.INVALID_MODEL ("Champ invalide : " + field.name);
                if (list.len != 0)
                    list.append (", ");
                list.append (quote (field.name));
            }
            columns = list.str;
        }

        // Return a copy so callers cannot change the column order used by the model.
        public TextField[] get_fields () { return fields; }

        private static bool is_identifier (string value) {
            return Regex.match_simple ("^[a-z][a-z0-9_]{0,62}\\z", value);
        }

        private static string quote (string identifier) { return "\"%s\"".printf (identifier); }

        /** Capture this migration at development time; keep its SQL unchanged once deployed. */
        public Migration create_table (int version) {
            var definitions = new StringBuilder ();
            foreach (var field in fields) {
                string name = quote (field.name);
                definitions.append_printf (", %s TEXT NOT NULL CHECK (length(%s) BETWEEN 1 AND %d)",
                    name, name, field.max_length);
            }
            var sql = "CREATE TABLE " + table + " (id ";
            return new Migration (version,
                { sql + "INTEGER PRIMARY KEY" + definitions.str + ")" },
                { sql + "BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY" + definitions.str + ")" });
        }

        public GenericArray<Row> list (Database db, int limit = 100, int offset = 0) throws DatabaseError {
            if (limit < 1 || limit > 1000 || offset < 0)
                throw new DatabaseError.INVALID_VALUE ("Pagination invalide");
            return db.query ("SELECT id, " + columns + " FROM " + table + " ORDER BY id DESC LIMIT $1 OFFSET $2",
                { limit.to_string (), offset.to_string () });
        }

        public int64 insert (Database db, string[] values) throws DatabaseError {
            validate (values);
            string[] placeholders = {};
            for (int i = 0; i < values.length; i++)
                placeholders += "$%d".printf (i + 1);
            var rows = db.query ("INSERT INTO " + table + " (" + columns + ") VALUES ("
                + string.joinv (", ", placeholders) + ") RETURNING id", values);
            return int64.parse (rows[0].get (0));
        }

        public bool update (Database db, int64 id, string[] values) throws DatabaseError {
            validate (values);
            string[] assignments = {};
            for (int i = 0; i < fields.length; i++)
                assignments += "%s = $%d".printf (quote (fields[i].name), i + 1);
            string[] parameters = values;
            parameters += id.to_string ();
            var rows = db.query ("UPDATE " + table + " SET " + string.joinv (", ", assignments)
                + " WHERE id = $%d RETURNING id".printf (parameters.length), parameters);
            return rows.length != 0;
        }

        public bool remove (Database db, int64 id) throws DatabaseError {
            return db.query ("DELETE FROM " + table + " WHERE id = $1 RETURNING id",
                { id.to_string () }).length != 0;
        }

        private void validate (string[] values) throws DatabaseError {
            if (values.length != fields.length)
                throw new DatabaseError.INVALID_VALUE ("Nombre de champs incorrect");
            for (int i = 0; i < fields.length; i++) {
                string value = values[i];
                if (!value.validate () || value.strip () == "" || value.char_count () > fields[i].max_length)
                    throw new DatabaseError.INVALID_VALUE ("Valeur invalide pour " + fields[i].label);
            }
        }
    }
}
