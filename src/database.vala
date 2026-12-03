namespace ValaReborn {
    public errordomain DatabaseError {
        CONNECTION,
        QUERY,
        MIGRATION,
        INVALID_MODEL,
        INVALID_VALUE,
        CONSTRAINT
    }

    internal static bool parse_decimal (string value, out int64 number) {
        return int64.try_parse (value, out number, null, 10) && value != "";
    }

    public class Row : Object {
        private string?[] cells;

        internal Row (int width) { cells = new string?[width]; }
        internal void put (int index, string? value) { cells[index] = value; }
        public new unowned string? get (int index) { return cells[index]; }

        public int64? get_integer (int index) {
            int64 value = 0;
            string? cell = cells[index];
            if (cell != null && parse_decimal (cell, out value))
                return value;
            return null;
        }

        public bool? get_boolean (int index) {
            if (cells[index] == "1")
                return true;
            if (cells[index] == "0")
                return false;
            return null;
        }
    }

    public enum SchemaColumnType {
        TEXT,
        BIGINT
    }

    public sealed class SchemaOperation : Object {
        private string sqlite;
        private string postgres;

        private SchemaOperation () {}

        public SchemaOperation.add_nullable_column (string table, string column, SchemaColumnType type)
                                                    throws DatabaseError {
            string quoted_table = quote_table (table);
            string quoted_column = quote_identifier (column);
            string prefix = "ALTER TABLE %s ADD COLUMN %s ".printf (quoted_table, quoted_column);
            string sql_type;
            switch (type) {
                case SchemaColumnType.TEXT:
                    sql_type = "TEXT";
                    break;
                case SchemaColumnType.BIGINT:
                    sql_type = "BIGINT";
                    break;
                default:
                    throw new DatabaseError.MIGRATION ("Type de colonne invalide");
            }
            // SQLite INTEGER is signed 64-bit and also works with STRICT tables.
            sqlite = prefix + (type == SchemaColumnType.BIGINT ? "INTEGER" : sql_type);
            postgres = prefix + sql_type;
        }

        public SchemaOperation.add_nullable_integer_column (string table, string column) throws DatabaseError {
            this.add_nullable_column (table, column, SchemaColumnType.BIGINT);
            sqlite += IntegerField.sqlite_integer_check (Model.quote (column), true);
        }

        public SchemaOperation.add_nullable_text_column (string table, string column, int max_length)
                                                         throws DatabaseError {
            string prefix = "ALTER TABLE " + quote_table (table) + " ADD COLUMN ";
            quote_identifier (column);
            var field = new TextField.optional (column, column, max_length);
            if (!field.has_valid_max_length ())
                throw new DatabaseError.MIGRATION ("Longueur maximale invalide : " + column);
            sqlite = prefix + field.column_definition (true);
            postgres = prefix + field.column_definition (false);
        }

        public SchemaOperation.rename_column (string table, string old_column, string new_column)
                                              throws DatabaseError {
            sqlite = "ALTER TABLE %s RENAME COLUMN %s TO %s".printf (
                quote_table (table), quote_identifier (old_column), quote_identifier (new_column));
            postgres = sqlite;
        }

        public SchemaOperation.create_index (string table, string index_name, string[] columns)
                                             throws DatabaseError {
            string quoted_table = quote_table (table);
            string quoted_index = quote_identifier (index_name);
            if (index_name == "vr_migrations")
                throw new DatabaseError.MIGRATION ("Nom d’index réservé");
            if (columns.length == 0)
                throw new DatabaseError.MIGRATION ("Un index doit comporter au moins une colonne");

            var sqlite_columns = new string[columns.length];
            var postgres_columns = new string[columns.length];
            for (int i = 0; i < columns.length; i++) {
                postgres_columns[i] = quote_identifier (columns[i]);
                // SQLite can interpret an unknown double-quoted column as a string literal.
                sqlite_columns[i] = "[" + columns[i] + "]";
            }
            string prefix = "CREATE INDEX %s ON %s (".printf (quoted_index, quoted_table);
            sqlite = prefix + string.joinv (", ", sqlite_columns) + ")";
            postgres = prefix + string.joinv (", ", postgres_columns) + ")";
        }

        internal unowned string statement (bool for_sqlite) {
            return for_sqlite ? sqlite : postgres;
        }

        private static string quote_table (string table) throws DatabaseError {
            if (table == "vr_migrations")
                throw new DatabaseError.MIGRATION ("Table de migrations réservée");
            return quote_identifier (table);
        }

        private static string quote_identifier (string identifier) throws DatabaseError {
            if (!Model.is_identifier (identifier))
                throw new DatabaseError.MIGRATION ("Identifiant invalide : " + identifier);
            return Model.quote (identifier);
        }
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

        public Migration.schema (int version, SchemaOperation[] operations) {
            this.version = version;
            sqlite = new string[operations.length];
            postgres = new string[operations.length];
            for (int i = 0; i < operations.length; i++) {
                sqlite[i] = operations[i].statement (true);
                postgres[i] = operations[i].statement (false);
            }
        }
    }

    public class Database : Object {
        private Sqlite.Database? sqlite_connection;
        private Postgres.Database? postgres_connection;
        private string connection_spec;
        private bool is_postgres;
        private bool sqlite_session_changed;

        public Database.sqlite (string path) throws DatabaseError {
            connection_spec = path == "" || path == ":memory:" || path.has_prefix ("file:") || Path.is_absolute (path)
                ? path : Path.build_filename (Environment.get_current_dir (), path);
            Sqlite.Database connection;
            if (Sqlite.Database.open (path, out connection) != Sqlite.OK)
                throw new DatabaseError.CONNECTION (connection.errmsg ());
            sqlite_connection = (owned) connection;
            sqlite_connection.busy_timeout (3000);
            query ("PRAGMA foreign_keys = ON");
        }

        public Database.postgres (string connection_string) throws DatabaseError {
            is_postgres = true;
            connection_spec = connection_string;
            postgres_connection = Postgres.connect_db (connection_string);
            if (postgres_connection.get_status () != Postgres.ConnectionStatus.OK)
                throw new DatabaseError.CONNECTION (postgres_connection.get_error_message ());
        }

        internal Database open_peer () throws DatabaseError {
            if (!is_postgres && (connection_spec == "" || connection_spec == ":memory:"
                || connection_spec.has_prefix ("file:")))
                throw new DatabaseError.CONNECTION ("Les travaux asynchrones SQLite exigent un fichier partagé");
            if (is_postgres)
                return new Database.postgres (connection_spec);
            var peer = new Database.sqlite (connection_spec);
            if (peer.sqlite_connection.set_authorizer (peer.track_sqlite_session) != Sqlite.OK)
                throw new DatabaseError.CONNECTION ("Impossible de suivre l’état de la connexion SQLite");
            return peer;
        }

        private int track_sqlite_session (Sqlite.Action action, string? first, string? second,
                                          string? schema, string? trigger) {
            // Conservatively retire peers with potentially connection-local settings or objects.
            if (action == Sqlite.Action.PRAGMA || action == Sqlite.Action.ATTACH
                || action == Sqlite.Action.DETACH || schema == "temp")
                sqlite_session_changed = true;
            return Sqlite.OK;
        }

        internal bool reset_peer () {
            try {
                if (postgres_connection == null) {
                    if (sqlite_session_changed)
                        return false;
                    switch (sqlite_connection.errcode () & 0xff) {
                        case Sqlite.IOERR:
                        case Sqlite.CORRUPT:
                        case Sqlite.NOTADB:
                        case Sqlite.CANTOPEN:
                        case Sqlite.PROTOCOL:
                            return false;
                    }
                    if (sqlite_connection.get_autocommit () == 0)
                        query ("ROLLBACK");
                    return sqlite_connection.get_autocommit () != 0;
                }
                var status = postgres_connection.get_transaction_status ();
                if (status == Postgres.TransactionStatus.UNKNOWN || status == Postgres.TransactionStatus.ACTIVE)
                    return false;
                if (status != Postgres.TransactionStatus.IDLE)
                    query ("ROLLBACK");
                // Clear session-level state as well (GUCs, temp tables, advisory locks, LISTEN).
                query ("DISCARD ALL");
                return true;
            } catch (DatabaseError error) {
                // The worker discards the connection. In particular, do not replay the job.
                return false;
            }
        }

        /** Executes one SQL statement. Use $1, $2, etc. for parameters on both backends. */
        public GenericArray<Row> query (string sql, string?[] values = {}) throws DatabaseError {
            var rows = new GenericArray<Row> ();
            if (postgres_connection != null) {
                // libpq treats null entries as SQL NULL; its VAPI declares a non-null element type.
                Postgres.Result? result = postgres_connection.exec_params (sql, values.length, null,
                    (string[]) values, null, null, 0);
                if (result == null)
                    throw new DatabaseError.CONNECTION (postgres_connection.get_error_message ());
                var status = result.get_status ();
                if (status != Postgres.ExecStatus.COMMAND_OK && status != Postgres.ExecStatus.TUPLES_OK) {
                    string? state = result.get_error_field (Postgres.FieldCode.SQLSTATE);
                    if (state != null && state.has_prefix ("23"))
                        throw new DatabaseError.CONSTRAINT (result.get_error_message ());
                    throw new DatabaseError.QUERY (result.get_error_message ());
                }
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
                int bound = values[i] == null ? statement.bind_null (index) : statement.bind_text (index, values[i]);
                if (bound != Sqlite.OK)
                    throw new DatabaseError.QUERY (sqlite_connection.errmsg ());
            }
            int status;
            while ((status = statement.step ()) == Sqlite.ROW) {
                var row = new Row (statement.column_count ());
                for (int i = 0; i < statement.column_count (); i++)
                    row.put (i, statement.column_text (i));
                rows.add (row);
            }
            if ((status & 0xff) == Sqlite.CONSTRAINT)
                throw new DatabaseError.CONSTRAINT (sqlite_connection.errmsg ());
            if (status != Sqlite.DONE)
                throw new DatabaseError.QUERY (sqlite_connection.errmsg ());
            return rows;
        }

        internal delegate bool WriteOperation () throws DatabaseError;

        internal bool write (WriteOperation operation) throws DatabaseError {
            bool in_transaction = postgres_connection == null ? sqlite_connection.get_autocommit () == 0
                : postgres_connection.get_transaction_status () != Postgres.TransactionStatus.IDLE;
            if (in_transaction)
                throw new DatabaseError.QUERY ("Une transaction est déjà ouverte");
            query (postgres_connection == null ? "BEGIN IMMEDIATE" : "BEGIN ISOLATION LEVEL READ COMMITTED");
            try {
                bool result = operation ();
                query ("COMMIT");
                return result;
            } catch (DatabaseError error) {
                try { query ("ROLLBACK"); }
                catch (DatabaseError rollback) { warning ("%s", rollback.message); }
                throw error;
            }
        }

        internal bool lock_record (Model model, int64 id) throws DatabaseError {
            // PostgreSQL serializes writers for this source while allowing FK key-share locks.
            // SQLite already holds the database write lock from BEGIN IMMEDIATE.
            return query ("SELECT id FROM " + model.table + " WHERE id = $1"
                + (postgres_connection == null ? "" : " FOR NO KEY UPDATE"), { id.to_string () }).length != 0;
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

    public abstract class Field : Object {
        public string name { get; private set; }
        public string label { get; private set; }
        public bool nullable { get; private set; }

        protected Field (string name, string label, bool nullable = false) {
            this.name = name;
            this.label = label;
            this.nullable = nullable;
        }

        internal string column_definition (bool sqlite) {
            return quoted_name () + " " + sql_type () + (nullable ? "" : " NOT NULL") + constraints (sqlite);
        }

        internal string quoted_name () { return Model.quote (name); }

        protected abstract string sql_type ();
        protected virtual string constraints (bool sqlite) { return ""; }
        protected abstract string? normalize_value (string value);

        internal string? normalize (string? value) throws DatabaseError {
            if (value == null && nullable)
                return null;
            string? normalized = value == null ? null : normalize_value (value);
            if (normalized == null)
                throw new DatabaseError.INVALID_VALUE ("Valeur invalide pour " + label);
            return normalized;
        }
    }

    public class TextField : Field {
        public int max_length { get; private set; }

        public TextField (string name, string label, int max_length = 200) {
            base (name, label);
            this.max_length = max_length;
        }

        public TextField.optional (string name, string label, int max_length = 200) {
            base (name, label, true);
            this.max_length = max_length;
        }

        internal bool has_valid_max_length () { return max_length > 0; }

        protected override string sql_type () { return "TEXT"; }

        protected override string constraints (bool sqlite) {
            string column = quoted_name ();
            string length_check = "length(%s) BETWEEN 1 AND %d".printf (column, max_length);
            // SQLite length() stops at the first NUL; PostgreSQL cannot store NUL in text.
            if (sqlite && nullable)
                return " CHECK (%s IS NULL OR (typeof(%s) = 'text' AND instr(%s, char(0)) = 0 AND %s))"
                    .printf (column, column, column, length_check);
            return " CHECK (" + length_check + ")";
        }

        protected override string? normalize_value (string value) {
            return value.validate () && value.strip () != "" && value.char_count () <= max_length ? value : null;
        }
    }

    public class IntegerField : Field {
        public IntegerField (string name, string label) { base (name, label); }

        public IntegerField.optional (string name, string label) { base (name, label, true); }

        protected override string sql_type () { return "BIGINT"; }

        protected override string constraints (bool sqlite) {
            return sqlite ? sqlite_integer_check (quoted_name (), nullable) : "";
        }

        internal static string sqlite_integer_check (string column, bool allows_null) {
            string null_check = allows_null ? column + " IS NULL OR " : "";
            return " CHECK (%stypeof(%s) = 'integer')".printf (null_check, column);
        }

        protected override string? normalize_value (string value) {
            int64 number;
            return parse_decimal (value, out number) ? number.to_string () : null;
        }
    }

    /** Stored as 0/1 on both databases, including when passed to raw SQL. */
    public class BooleanField : Field {
        public BooleanField (string name, string label) { base (name, label); }

        protected override string sql_type () { return "SMALLINT"; }

        protected override string constraints (bool sqlite) {
            return " CHECK (%s IN (0, 1))".printf (quoted_name ());
        }

        protected override string? normalize_value (string value) {
            return value == "0" || value == "1" ? value : null;
        }
    }

    public class ForeignKey : Field {
        public Model target { get; private set; }

        public ForeignKey (string name, string label, Model target, bool nullable = false) {
            base (name, label, nullable);
            this.target = target;
        }

        protected override string sql_type () { return "BIGINT"; }

        protected override string constraints (bool sqlite) {
            return " REFERENCES " + target.table + " (id) ON DELETE RESTRICT";
        }

        protected override string? normalize_value (string value) {
            int64 id;
            return parse_decimal (value, out id) && id > 0 ? id.to_string () : null;
        }
    }

    public class EqualFilter : Object {
        public string column { get; private set; }
        public string? value { get; private set; }

        public EqualFilter (string column, string? value) {
            this.column = column;
            this.value = value;
        }
    }

    /** A directed association backed by a junction table with source_id and target_id. */
    public class ManyToMany : Object {
        public Model source { get; private set; }
        public Model target { get; private set; }
        internal string table { get; private set; }
        internal string table_name { get; private set; }

        public ManyToMany (string table, Model source, Model target) throws DatabaseError {
            if (!Model.is_identifier (table) || table == "vr_migrations"
                || table == source.table_name || table == target.table_name)
                throw new DatabaseError.INVALID_MODEL ("Table de liaison invalide");
            this.table_name = table;
            this.table = Model.quote (table);
            this.source = source;
            this.target = target;
        }

        /** Both foreign keys cascade on deletion; the endpoint records are independent. */
        public Migration create_table (int version) {
            string index_name = table_name + "_target_idx";
            if (index_name.length > 63)
                index_name = table_name.substring (0, 35) + "_"
                    + Checksum.compute_for_string (ChecksumType.SHA256, table_name).substring (0, 16) + "_target_idx";
            return new Migration (version, {
                "CREATE TABLE " + table
                    + " (source_id BIGINT NOT NULL REFERENCES " + source.table + " (id) ON DELETE CASCADE,"
                    + " target_id BIGINT NOT NULL REFERENCES " + target.table + " (id) ON DELETE CASCADE,"
                    + " PRIMARY KEY (source_id, target_id))",
                "CREATE INDEX " + Model.quote (index_name) + " ON " + table + " (target_id)"
            });
        }

        /** Target rows in ascending target ID order, with the usual Model column layout. */
        public GenericArray<Row> list (Database db, int64 source_id) throws DatabaseError {
            string id = positive_id (source_id);
            return db.query ("SELECT " + target.record_columns ("t") + target_join ()
                + " WHERE link.source_id = $1 ORDER BY link.target_id", { id });
        }

        /** One query for up to 1000 IDs. Rows start with source ID, then the target record. */
        public GenericArray<Row> list_batch (Database db, int64[] source_ids) throws DatabaseError {
            if (source_ids.length > 1000)
                throw new DatabaseError.INVALID_VALUE ("Trop d’identifiants pour un lot");
            if (source_ids.length == 0)
                return new GenericArray<Row> ();
            string?[] parameters = new string?[source_ids.length];
            string[] placeholders = new string[source_ids.length];
            for (int i = 0; i < source_ids.length; i++) {
                parameters[i] = positive_id (source_ids[i]);
                placeholders[i] = "$%d".printf (i + 1);
            }
            return db.query ("SELECT link.source_id, " + target.record_columns ("t") + target_join ()
                + " WHERE link.source_id IN (" + string.joinv (", ", placeholders) + ")"
                + " ORDER BY link.source_id, link.target_id", parameters);
        }

        private string target_join () {
            return " FROM " + table + " AS link JOIN " + target.table + " AS t ON t.id = link.target_id";
        }

        /** Returns false if the pair already exists. */
        public bool add (Database db, int64 source_id, int64 target_id) throws DatabaseError {
            return db.write (() => {
                lock_source (db, source_id);
                return insert_link (db, source_id, target_id);
            });
        }

        /** Returns false if the pair is absent. */
        public bool remove (Database db, int64 source_id, int64 target_id) throws DatabaseError {
            return db.write (() => {
                lock_source (db, source_id);
                return db.query ("DELETE FROM " + table + " WHERE source_id = $1 AND target_id = $2"
                    + " RETURNING target_id", { source_id.to_string (), positive_id (target_id) }).length != 0;
            });
        }

        /** Replaces the set atomically. Duplicate IDs collapse; an empty set clears the links. */
        public void replace (Database db, int64 source_id, int64[] target_ids) throws DatabaseError {
            db.write (() => {
                replace_in_transaction (db, source_id, target_ids);
                return true;
            });
        }

        internal void replace_in_transaction (Database db, int64 source_id, int64[] target_ids) throws DatabaseError {
            lock_source (db, source_id);
            db.query ("DELETE FROM " + table + " WHERE source_id = $1", { source_id.to_string () });
            foreach (int64 target_id in target_ids)
                insert_link (db, source_id, target_id);
        }

        private bool insert_link (Database db, int64 source_id, int64 target_id) throws DatabaseError {
            return db.query ("INSERT INTO " + table + " (source_id, target_id) VALUES ($1, $2)"
                + " ON CONFLICT (source_id, target_id) DO NOTHING RETURNING target_id",
                { source_id.to_string (), positive_id (target_id) }).length != 0;
        }

        private void lock_source (Database db, int64 source_id) throws DatabaseError {
            positive_id (source_id);
            if (!db.lock_record (source, source_id))
                throw new DatabaseError.CONSTRAINT ("Enregistrement source inexistant");
        }

        internal static string positive_id (int64 id) throws DatabaseError {
            if (id <= 0)
                throw new DatabaseError.INVALID_VALUE ("Identifiant invalide");
            return id.to_string ();
        }
    }

    public class MembershipFilter : Object {
        public ManyToMany relation { get; private set; }
        public int64 target_id { get; private set; }

        public MembershipFilter (ManyToMany relation, int64 target_id) {
            this.relation = relation;
            this.target_id = target_id;
        }
    }

    internal sealed class ModelIndex : Object {
        internal string name;
        internal string[] columns;

        internal ModelIndex (string name, string[] columns) {
            this.name = name;
            this.columns = columns;
        }
    }

    /** Metadata and parameterized operations for records with an integer ID. */
    public class Model : Object {
        internal string table { get; private set; }
        internal string table_name { get; private set; }
        private Field[] fields;
        private HashTable<string, Field> field_by_name = new HashTable<string, Field> (str_hash, str_equal);
        private HashTable<string, ModelIndex> indexes = new HashTable<string, ModelIndex> (str_hash, str_equal);
        private string columns;
        public string label { get; private set; }

        public Model (string table, string label, TextField[] fields) throws DatabaseError {
            Field[] columns = new Field[fields.length];
            for (int i = 0; i < fields.length; i++)
                columns[i] = fields[i];
            initialize (table, label, columns);
        }

        public Model.with_fields (string table, string label, Field[] fields) throws DatabaseError {
            initialize (table, label, fields);
        }

        private void initialize (string table, string label, Field[] fields) throws DatabaseError {
            if (!is_identifier (table) || table == "vr_migrations" || fields.length == 0)
                throw new DatabaseError.INVALID_MODEL ("Table ou champs invalides");
            this.table_name = table;
            this.table = quote (table);
            this.label = label;
            this.fields = fields;
            var list = new StringBuilder ();
            foreach (var field in fields) {
                var text = field as TextField;
                if (!is_identifier (field.name) || field.name == "id" || field_by_name.contains (field.name)
                    || (text != null && !text.has_valid_max_length ()))
                    throw new DatabaseError.INVALID_MODEL ("Champ invalide : " + field.name);
                field_by_name.insert (field.name, field);
                if (list.len != 0)
                    list.append (", ");
                list.append (field.quoted_name ());
            }
            columns = list.str;
        }

        /** Text fields in declaration order. Use get_columns() for mixed models. */
        public TextField[] get_fields () {
            TextField[] text_fields = {};
            foreach (var field in fields) {
                var text = field as TextField;
                if (text != null)
                    text_fields += text;
            }
            return text_fields;
        }

        public Field[] get_columns () { return fields; }

        /** Declares an ordinary index for ModelSnapshot; creation requires a migration. */
        public void add_index (string name, string[] index_columns) throws DatabaseError {
            if (!is_identifier (name) || name == "vr_migrations" || name.has_prefix ("sqlite_")
                || name == table_name || indexes.contains (name) || index_columns.length == 0)
                throw new DatabaseError.INVALID_MODEL ("Index invalide ou en double : " + name);
            var seen = new HashTable<string, bool> (str_hash, str_equal);
            foreach (string? column in index_columns) {
                if (column == null || (column != "id" && !field_by_name.contains (column)) || !seen.add (column))
                    throw new DatabaseError.INVALID_MODEL ("Colonne d’index invalide ou en double : " + (column ?? ""));
            }
            indexes.insert (name, new ModelIndex (name, index_columns));
        }

        internal List<unowned ModelIndex> get_indexes () { return indexes.get_values (); }

        internal static bool is_identifier (string value) {
            return Regex.match_simple ("^[a-z][a-z0-9_]{0,62}\\z", value);
        }

        internal static string quote (string identifier) { return "\"%s\"".printf (identifier); }

        internal string record_columns (string alias) {
            var list = new StringBuilder (alias + ".id");
            foreach (var field in fields)
                list.append (", " + alias + "." + field.quoted_name ());
            return list.str;
        }

        /** Capture this migration at development time; keep its SQL unchanged once deployed. */
        public Migration create_table (int version) {
            var sqlite = new StringBuilder ();
            var postgres = new StringBuilder ();
            foreach (var field in fields) {
                sqlite.append (", " + field.column_definition (true));
                postgres.append (", " + field.column_definition (false));
            }
            var sql = "CREATE TABLE " + table + " (id ";
            return new Migration (version,
                { sql + "INTEGER PRIMARY KEY" + sqlite.str + ")" },
                { sql + "BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY" + postgres.str + ")" });
        }

        public GenericArray<Row> list (Database db, int limit = 100, int offset = 0,
                                       EqualFilter[] filters = {}) throws DatabaseError {
            foreach (var filter in filters) {
                if (filter.column != "id" && !field_by_name.contains (filter.column))
                    throw new DatabaseError.INVALID_VALUE ("Colonne inconnue : " + filter.column);
            }
            return list_related (db, {}, limit, offset, filters);
        }

        /**
         * Lists base rows followed by the requested columns, in projection order.
         * Dotted paths follow foreign keys to a field or id. Missing targets yield NULL.
         */
        public GenericArray<Row> list_related (Database db, string[] projection = {},
                                                int limit = 100, int offset = 0,
                                                EqualFilter[] filters = {}, string order_by = "id",
                                                bool descending = true) throws DatabaseError {
            return list_with_memberships (db, {}, projection, limit, offset, filters, order_by, descending);
        }

        /** Like list_related, with additional AND filters on junction-table membership. */
        public GenericArray<Row> list_with_memberships (Database db, MembershipFilter[] memberships,
                                                        string[] projection = {}, int limit = 100, int offset = 0,
                                                        EqualFilter[] filters = {}, string order_by = "id",
                                                        bool descending = true) throws DatabaseError {
            if (limit < 1 || limit > 1000 || offset < 0)
                throw new DatabaseError.INVALID_VALUE ("Pagination invalide");
            var aliases = new HashTable<string, string> (str_hash, str_equal);
            var joins = new StringBuilder ();
            var select = new StringBuilder ("SELECT " + record_columns ("t0"));
            foreach (string path in projection)
                select.append (", " + resolve_column (path, aliases, joins, null));

            string?[] parameters = { limit.to_string (), offset.to_string () };
            var where = new StringBuilder ();
            for (int i = 0; i < filters.length; i++) {
                var filter = filters[i];
                unowned Field? field;
                string column = resolve_column (filter.column, aliases, joins, out field);
                where.append (i == 0 ? " WHERE " : " AND ");
                where.append (column);
                if (filter.value == null) {
                    where.append (" IS NULL");
                } else {
                    if (field == null) {
                        int64 id;
                        if (!parse_decimal (filter.value, out id))
                            throw new DatabaseError.INVALID_VALUE ("Identifiant invalide");
                        parameters += id.to_string ();
                    } else {
                        parameters += field.normalize (filter.value);
                    }
                    where.append_printf (" = $%d", parameters.length);
                }
            }
            foreach (var membership in memberships) {
                if (membership.relation.source != this)
                    throw new DatabaseError.INVALID_MODEL ("La relation appartient à un autre modèle source");
                parameters += ManyToMany.positive_id (membership.target_id);
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append_printf ("EXISTS (SELECT 1 FROM %s AS link"
                    + " WHERE link.source_id = t0.id AND link.target_id = $%d)",
                    membership.relation.table, parameters.length);
            }
            string sort = resolve_column (order_by, aliases, joins, null);
            string direction = descending ? " DESC" : " ASC";
            // The base primary key cannot be NULL. PostgreSQL can use a backward
            // primary-key scan for DESC, but not for DESC NULLS LAST.
            string null_order = order_by == "id" ? "" : " NULLS LAST";
            return db.query (select.str + " FROM " + table + " AS t0" + joins.str + where.str
                + " ORDER BY " + sort + direction + null_order
                + (order_by == "id" ? "" : ", t0.id DESC") + " LIMIT $1 OFFSET $2", parameters);
        }

        private string resolve_column (string path, HashTable<string, string> aliases, StringBuilder joins,
                                       out unowned Field? field) throws DatabaseError {
            var parts = path.split (".");
            unowned Model source = this;
            string alias = "t0";
            string prefix = "";
            for (int i = 0; i < parts.length - 1; i++) {
                unowned ForeignKey? relation = source.field_by_name.lookup (parts[i]) as ForeignKey;
                if (relation == null)
                    throw new DatabaseError.INVALID_VALUE ("Relation inconnue : " + path);
                source = relation.target;
                prefix += i == 0 ? relation.name : "." + relation.name;
                string? target_alias = aliases.lookup (prefix);
                if (target_alias == null) {
                    target_alias = "t%u".printf (aliases.size () + 1);
                    aliases.insert (prefix, target_alias);
                    joins.append (" LEFT JOIN " + source.table + " AS " + target_alias + " ON "
                        + target_alias + ".id = " + alias + "." + relation.quoted_name ());
                }
                alias = target_alias;
            }

            string column = parts.length == 0 ? path : parts[parts.length - 1];
            field = source.field_by_name.lookup (column);
            if (field == null && column != "id")
                throw new DatabaseError.INVALID_VALUE ("Colonne inconnue : " + path);
            return alias + "." + quote (column);
        }

        public int64 insert (Database db, string?[] values) throws DatabaseError {
            string?[] parameters = normalize (values);
            string[] placeholders = {};
            for (int i = 0; i < values.length; i++)
                placeholders += "$%d".printf (i + 1);
            var rows = db.query ("INSERT INTO " + table + " (" + columns + ") VALUES ("
                + string.joinv (", ", placeholders) + ") RETURNING id", parameters);
            int64? id = rows.length == 0 ? null : rows[0].get_integer (0);
            if (id == null)
                throw new DatabaseError.QUERY ("L’insertion n’a pas retourné d’identifiant");
            return id;
        }

        public bool update (Database db, int64 id, string?[] values) throws DatabaseError {
            string?[] parameters = normalize (values);
            string[] assignments = {};
            for (int i = 0; i < fields.length; i++)
                assignments += "%s = $%d".printf (quote (fields[i].name), i + 1);
            parameters += id.to_string ();
            var rows = db.query ("UPDATE " + table + " SET " + string.joinv (", ", assignments)
                + " WHERE id = $%d RETURNING id".printf (parameters.length), parameters);
            return rows.length != 0;
        }

        public bool remove (Database db, int64 id) throws DatabaseError {
            return db.query ("DELETE FROM " + table + " WHERE id = $1 RETURNING id",
                { id.to_string () }).length != 0;
        }

        private string?[] normalize (string?[] values) throws DatabaseError {
            if (values.length != fields.length)
                throw new DatabaseError.INVALID_VALUE ("Nombre de champs incorrect");
            string?[] parameters = new string?[fields.length];
            for (int i = 0; i < fields.length; i++)
                parameters[i] = fields[i].normalize (values[i]);
            return parameters;
        }
    }
}
