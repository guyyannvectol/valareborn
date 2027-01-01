namespace ValaReborn {
    /**
     * Portable SQL full-text search index over one or more TextField columns of a Model.
     * Uses SQLite FTS5 (synchronized by triggers, with safe fallback if FTS5 is absent)
     * and PostgreSQL GIN expression indexes with to_tsvector('simple', ...) / plainto_tsquery('simple', ...).
     */
    public class FullTextIndex : Object {
        private const int MAX_QUERY_BYTES = 4096;
        private const int MAX_QUERY_TOKENS = 64;

        public Model model { get; private set; }
        public string name { get; private set; }
        private string[] indexed_columns;
        internal string quoted_name { get; private set; }

        public FullTextIndex (Model model, string name, string[] columns) throws DatabaseError {
            if (!Model.is_identifier (name) || name == "vr_migrations"
                || name.has_prefix ("sqlite_") || name == model.table_name)
                throw new DatabaseError.INVALID_MODEL ("Nom d’index plein texte invalide : " + name);
            if (columns.length == 0)
                throw new DatabaseError.INVALID_MODEL ("Un index plein texte requiert au moins une colonne");

            var model_fields = new HashTable<string, unowned Field> (str_hash, str_equal);
            foreach (var field in model.get_columns ())
                model_fields.insert (field.name, field);

            var seen = new GenericSet<string> (str_hash, str_equal);
            var clean = new string[columns.length];
            for (int i = 0; i < columns.length; i++) {
                string? col = columns[i];
                if (col == null || !seen.add (col))
                    throw new DatabaseError.INVALID_MODEL ("Colonne plein texte invalide ou en double : " + (col ?? ""));
                unowned Field? field = model_fields.lookup (col);
                if (field == null || !(field is TextField))
                    throw new DatabaseError.INVALID_MODEL (
                        "L’index plein texte accepte uniquement des colonnes TextField du modèle : " + col);
                clean[i] = col;
            }

            this.model = model;
            this.name = name;
            this.quoted_name = Model.quote (name);
            this.indexed_columns = clean;
        }

        public string[] get_columns () {
            var copy = new string[indexed_columns.length];
            for (int i = 0; i < indexed_columns.length; i++)
                copy[i] = indexed_columns[i];
            return copy;
        }

        /**
         * Additive, reversible migration creating the SQLite FTS5 virtual table + sync triggers
         * and the PostgreSQL GIN expression index.
         */
        public Migration migration (int version) {
            var quoted_cols = new string[indexed_columns.length];
            var new_cols = new string[indexed_columns.length];
            var old_cols = new string[indexed_columns.length];
            for (int i = 0; i < indexed_columns.length; i++) {
                string q = Model.quote (indexed_columns[i]);
                quoted_cols[i] = q;
                new_cols[i] = "new." + q;
                old_cols[i] = "old." + q;
            }
            string col_list = string.joinv (", ", quoted_cols);
            string new_list = string.joinv (", ", new_cols);
            string old_list = string.joinv (", ", old_cols);
            string ai_trigger = Model.quote (name + "_ai");
            string ad_trigger = Model.quote (name + "_ad");
            string au_trigger = Model.quote (name + "_au");

            string[] sqlite_up = {
                "CREATE VIRTUAL TABLE %s USING fts5(%s, content='%s', content_rowid='id', tokenize='unicode61 remove_diacritics 0')"
                    .printf (quoted_name, col_list, model.table_name),
                "CREATE TRIGGER %s AFTER INSERT ON %s BEGIN INSERT INTO %s(rowid, %s) VALUES (new.id, %s); END"
                    .printf (ai_trigger, model.table, quoted_name, col_list, new_list),
                "CREATE TRIGGER %s AFTER DELETE ON %s BEGIN INSERT INTO %s(%s, rowid, %s) VALUES ('delete', old.id, %s); END"
                    .printf (ad_trigger, model.table, quoted_name, quoted_name, col_list, old_list),
                "CREATE TRIGGER %s AFTER UPDATE ON %s BEGIN INSERT INTO %s(%s, rowid, %s) VALUES ('delete', old.id, %s); INSERT INTO %s(rowid, %s) VALUES (new.id, %s); END"
                    .printf (au_trigger, model.table, quoted_name, quoted_name, col_list, old_list,
                        quoted_name, col_list, new_list),
                "INSERT INTO %s(%s) VALUES ('rebuild')".printf (quoted_name, quoted_name)
            };
            string[] sqlite_down = {
                "DROP TRIGGER IF EXISTS " + ai_trigger,
                "DROP TRIGGER IF EXISTS " + ad_trigger,
                "DROP TRIGGER IF EXISTS " + au_trigger,
                "DROP TABLE IF EXISTS " + quoted_name
            };

            string[] postgres_up = {
                "CREATE INDEX %s ON %s USING GIN (%s)".printf (
                    quoted_name, model.table, postgres_vector_sql (null))
            };
            string[] postgres_down = {
                "DROP INDEX IF EXISTS " + quoted_name
            };

            return new Migration (version, sqlite_up, postgres_up)
                .with_rollback (sqlite_down, postgres_down);
        }

        /** Rebuild the full-text index (repopulates SQLite FTS5; verifies PostgreSQL GIN index). */
        public void rebuild (Database db) throws DatabaseError {
            if (db.is_postgres) {
                var found = db.query (
                    "SELECT 1 FROM pg_catalog.pg_class c "
                    + "JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace "
                    + "WHERE c.relname = $1 AND n.nspname = current_schema() AND c.relkind = 'i'",
                    { name });
                if (found.length == 0)
                    throw new DatabaseError.QUERY ("Index plein texte introuvable : " + name);
                return;
            }
            if (!sqlite_has_fts5 (db))
                return;
            db.query ("INSERT INTO %s(%s) VALUES ('rebuild')".printf (quoted_name, quoted_name));
        }

        /** Convenience full-text search ordered by relevance, optionally combined with ORM filters. */
        public GenericArray<Row> search (Database db, string terms, int limit = 100, int offset = 0,
                                         Filter[] filters = {}) throws DatabaseError {
            return model.query ()
                .where (filters)
                .search (this, terms)
                .limit (limit)
                .offset (offset)
                .list (db);
        }

        /**
         * Convert arbitrary user input into a safe FTS5 MATCH expression (double-quoted word tokens
         * joined by implicit AND), preventing FTS5 syntax errors on quotes, operators or punctuation.
         * Returns an empty string if the input contains no searchable tokens.
         */
        public static string sanitize_query (string terms) throws DatabaseError {
            string[] tokens = tokenize (terms);
            return format_fts5_query (tokens);
        }

        internal static string[] tokenize (string terms) throws DatabaseError {
            if (!terms.validate () || terms.length > MAX_QUERY_BYTES)
                throw new DatabaseError.INVALID_VALUE ("Requête de recherche plein texte invalide");
            string[] tokens = {};
            var current = new StringBuilder ();
            int index = 0;
            unichar c;
            while (terms.get_next_char (ref index, out c)) {
                if (c.isalnum ()) {
                    current.append_unichar (c);
                } else if (current.len > 0) {
                    tokens += current.str;
                    current.truncate (0);
                    if (tokens.length >= MAX_QUERY_TOKENS)
                        break;
                }
            }
            if (current.len > 0 && tokens.length < MAX_QUERY_TOKENS)
                tokens += current.str;
            return tokens;
        }

        internal static string format_fts5_query (string[] tokens) {
            if (tokens.length == 0)
                return "";
            var builder = new StringBuilder ();
            for (int i = 0; i < tokens.length; i++) {
                if (i != 0)
                    builder.append_c (' ');
                builder.append_c ('"');
                builder.append (tokens[i].replace ("\"", "\"\""));
                builder.append_c ('"');
            }
            return builder.str;
        }

        internal static bool sqlite_has_fts5 (Database db) throws DatabaseError {
            return db.query (
                "SELECT 1 FROM pragma_compile_options WHERE compile_options = 'ENABLE_FTS5'").length != 0;
        }

        internal string postgres_vector_sql (string? alias) {
            var parts = new string[indexed_columns.length];
            for (int i = 0; i < indexed_columns.length; i++) {
                string col = (alias == null ? "" : alias + ".") + Model.quote (indexed_columns[i]);
                parts[i] = "coalesce(" + col + ", '')";
            }
            return "to_tsvector('simple', " + string.joinv (" || ' ' || ", parts) + ")";
        }

        internal string sqlite_fallback_where (string alias, string[] tokens,
                                               ref string?[] parameters) throws DatabaseError {
            var all_tokens = new StringBuilder ();
            foreach (string token in tokens) {
                string escaped = token.replace ("\\", "\\\\").replace ("%", "\\%").replace ("_", "\\_");
                string param = Model.bind_filter ("%" + escaped + "%", ref parameters);
                var any_col = new StringBuilder ();
                foreach (string col_name in indexed_columns) {
                    if (any_col.len != 0)
                        any_col.append (" OR ");
                    any_col.append_printf ("LOWER(coalesce(%s.%s, '')) LIKE LOWER(%s) ESCAPE '\\'",
                        alias, Model.quote (col_name), param);
                }
                if (all_tokens.len != 0)
                    all_tokens.append (" AND ");
                all_tokens.append ("(" + any_col.str + ")");
            }
            return "(" + all_tokens.str + ")";
        }
    }
}
