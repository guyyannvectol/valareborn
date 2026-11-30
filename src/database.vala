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
        public GenericArray<Row> query (string sql, string?[] values = {}) throws DatabaseError {
            var rows = new GenericArray<Row> ();
            if (postgres_connection != null) {
                // libpq treats null entries as SQL NULL; its VAPI declares a non-null element type.
                var result = postgres_connection.exec_params (sql, values.length, null,
                    (string[]) values, null, null, 0);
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

        protected override string sql_type () { return "TEXT"; }

        protected override string constraints (bool sqlite) {
            return " CHECK (length(%s) BETWEEN 1 AND %d)".printf (quoted_name (), max_length);
        }

        protected override string? normalize_value (string value) {
            return value.validate () && value.strip () != "" && value.char_count () <= max_length ? value : null;
        }
    }

    public class IntegerField : Field {
        public IntegerField (string name, string label) { base (name, label); }

        protected override string sql_type () { return "BIGINT"; }

        protected override string constraints (bool sqlite) {
            return sqlite ? " CHECK (typeof(%s) = 'integer')".printf (quoted_name ()) : "";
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

    /** Metadata and parameterized operations for records with an integer ID. */
    public class Model : Object {
        internal string table { get; private set; }
        internal string table_name { get; private set; }
        private Field[] fields;
        private HashTable<string, Field> field_by_name = new HashTable<string, Field> (str_hash, str_equal);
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
                    || (text != null && text.max_length <= 0))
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

        private static bool is_identifier (string value) {
            return Regex.match_simple ("^[a-z][a-z0-9_]{0,62}\\z", value);
        }

        internal static string quote (string identifier) { return "\"%s\"".printf (identifier); }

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
         * Use foreign_key.column for a direct relation. Missing targets yield NULL.
         */
        public GenericArray<Row> list_related (Database db, string[] projection = {},
                                               int limit = 100, int offset = 0,
                                               EqualFilter[] filters = {}, string order_by = "id",
                                               bool descending = true) throws DatabaseError {
            if (limit < 1 || limit > 1000 || offset < 0)
                throw new DatabaseError.INVALID_VALUE ("Pagination invalide");
            var aliases = new HashTable<string, string> (str_hash, str_equal);
            var joins = new StringBuilder ();
            var select = new StringBuilder ("SELECT t0.id");
            foreach (var field in fields)
                select.append (", t0." + field.quoted_name ());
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
            string sort = resolve_column (order_by, aliases, joins, null);
            string direction = descending ? " DESC" : " ASC";
            return db.query (select.str + " FROM " + table + " AS t0" + joins.str + where.str
                + " ORDER BY " + sort + direction + " NULLS LAST"
                + (order_by == "id" ? "" : ", t0.id DESC") + " LIMIT $1 OFFSET $2", parameters);
        }

        private string resolve_column (string path, HashTable<string, string> aliases, StringBuilder joins,
                                       out unowned Field? field) throws DatabaseError {
            var parts = path.split (".", 2);
            string column = path;
            unowned Model source = this;
            unowned ForeignKey? relation = null;
            if (parts.length == 2) {
                relation = field_by_name.lookup (parts[0]) as ForeignKey;
                if (relation == null)
                    throw new DatabaseError.INVALID_VALUE ("Relation inconnue : " + path);
                source = relation.target;
                column = parts[1];
            }
            field = source.field_by_name.lookup (column);
            if (field == null && column != "id")
                throw new DatabaseError.INVALID_VALUE ("Colonne inconnue : " + path);

            string alias = "t0";
            if (relation != null) {
                alias = aliases.lookup (relation.name) ?? "";
                if (alias == "") {
                    alias = "t%u".printf (aliases.size () + 1);
                    aliases.insert (relation.name, alias);
                    joins.append (" LEFT JOIN " + source.table + " AS " + alias + " ON "
                        + alias + ".id = t0." + relation.quoted_name ());
                }
            }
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
