namespace ValaReborn {
    internal class ColumnChange : Object {
        private string table;
        private string quoted_table;
        private string quoted_column;
        private SchemaColumn[] previous;
        private SchemaColumn replacement;
        private Field before;
        private Field after;

        internal ColumnChange (string table, SchemaColumn[] previous, SchemaColumn replacement)
                               throws DatabaseError {
            quoted_table = SchemaOperation.quote_table (table);
            this.table = table;
            new SchemaOperation.create_table (table, previous);
            this.previous = previous;
            this.replacement = replacement;
            quoted_column = Model.quote (replacement.name);
            Field? source = null;
            var target = replacement.scalar_field;
            foreach (var column in previous) {
                if (column.name == replacement.name)
                    source = column.scalar_field;
            }
            if (source == null || target == null || (target is TextField && !((TextField) target).has_valid_max_length ()))
                throw new DatabaseError.MIGRATION ("Le changement exige une colonne texte ou entière existante");
            before = source;
            after = target;
        }

        internal void apply_sqlite (Database db) throws DatabaseError {
            var actual = db.query ("SELECT sql FROM main.sqlite_schema WHERE type = 'table' AND name = $1", { table });
            if (actual.length != 1)
                throw new DatabaseError.MIGRATION ("Le schéma SQLite ne correspond pas à la déclaration : " + table);
            string definition = sqlite_definition (actual[0].get (0));
            var temporary = db.query ("SELECT name FROM temp.sqlite_schema WHERE name = $1", { table });
            if (temporary.length != 0)
                throw new DatabaseError.MIGRATION ("Un objet temporaire masque la table : " + table);
            var objects = db.query ("SELECT sql FROM main.sqlite_schema WHERE tbl_name = $1 "
                + "AND type IN ('index', 'trigger') AND sql IS NOT NULL ORDER BY type, name", { table });
            string staging = "vr_rewrite_" + Uuid.string_random ().replace ("-", "");
            string write_target = Model.quote (staging);
            var names = new StringBuilder ("id");
            var expressions = new StringBuilder ("id");
            foreach (var column in previous) {
                string identifier = Model.quote (column.name);
                names.append (", " + identifier);
                expressions.append (", " + (column.name == before.name ? conversion () : identifier));
            }
            verify_integer_conversion (db, "main." + quoted_table, "BINARY");
            db.query ("CREATE TABLE main." + write_target + definition);
            db.query ("INSERT INTO main." + write_target + " (" + names.str + ") SELECT " + expressions.str
                + " FROM main." + quoted_table);
            db.query ("DROP TABLE main." + quoted_table);
            db.query ("ALTER TABLE main." + write_target + " RENAME TO " + quoted_table);
            foreach (var entry in objects)
                db.query (entry.get (0));
        }

        private string sqlite_definition (string sql) throws DatabaseError {
            string create = "CREATE TABLE " + quoted_table;
            const string primary_key = " (id INTEGER PRIMARY KEY, ";
            if (sql.has_prefix (create) && sql.index_of (primary_key, create.length) == create.length) {
                var seen = new GenericSet<string> (str_hash, str_equal);
                int position = create.length + primary_key.length;
                int start = -1, end = -1;
                for (int i = 0; i < previous.length; i++) {
                    foreach (var column in previous) {
                        if (seen.contains (column.name))
                            continue;
                        string definition = column.definition (true);
                        if (column.scalar_field is IntegerField && sql.index_of (definition, position) != position)
                            definition = definition.replace (" BIGINT", " INTEGER");
                        if (sql.index_of (definition, position) != position)
                            continue;
                        seen.add (column.name);
                        if (column.name == replacement.name) {
                            start = position;
                            end = position + definition.length;
                        }
                        position += definition.length;
                        break;
                    }
                    if (i < previous.length - 1 && sql.index_of (", ", position) == position)
                        position += 2;
                    else
                        break;
                }
                if (seen.length == previous.length && position == sql.length - 1 && sql[position] == ')' && start >= 0)
                    return sql.substring (create.length, start - create.length) + replacement.definition (true)
                        + sql.substring (end);
            }
            throw new DatabaseError.MIGRATION ("Le schéma SQLite ne correspond pas à la déclaration : " + table);
        }

        internal void apply_postgres (Database db) throws DatabaseError {
            db.query ("LOCK TABLE ONLY " + quoted_table + " IN ACCESS EXCLUSIVE MODE");
            var columns = db.query ("SELECT a.atttypid = $3::regtype, a.attnotnull, a.atthasdef "
                + "FROM pg_catalog.pg_attribute a JOIN pg_catalog.pg_class t ON t.oid = a.attrelid "
                + "WHERE a.attrelid = $1::regclass AND t.relkind = 'r' AND a.attname = $2 "
                + "AND a.attnum > 0 AND NOT a.attisdropped AND t.relpersistence <> 't' "
                + "AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_inherits "
                + "WHERE inhrelid = t.oid OR inhparent = t.oid)",
                { quoted_table, before.name, postgres_type (before) });
            if (columns.length != 1 || columns[0].get (0) != "t"
                || columns[0].get (1) != (before.nullable ? "f" : "t") || columns[0].get (2) != "f")
                throw new DatabaseError.MIGRATION ("La colonne PostgreSQL ne correspond pas à la déclaration : " + before.name);

            var old_text = before as TextField;
            var new_text = after as TextField;
            bool change_check = old_text?.max_length != new_text?.max_length;
            if (old_text != null) {
                string length = "length(" + quoted_column + ")";
                // Deparser quotes identifiers only when needed.
                string check = "((%s >= 1) AND (%s <= %d))".printf (length, length, old_text.max_length);
                string simple_check = check.replace ("\"", "");
                var matching = db.query ("SELECT conname FROM pg_catalog.pg_constraint "
                    + "WHERE conrelid = $1::regclass AND contype = 'c' AND convalidated "
                    + "AND pg_catalog.pg_get_expr(conbin, conrelid) IN ($2, $3)", { quoted_table, check, simple_check });
                if (matching.length != 1)
                    throw new DatabaseError.MIGRATION ("Contrainte texte PostgreSQL inattendue : " + before.name);
                if (change_check) {
                    string name = "\"" + matching[0].get (0).replace ("\"", "\"\"") + "\"";
                    db.query ("ALTER TABLE " + quoted_table + " DROP CONSTRAINT " + name);
                }
            }
            verify_integer_conversion (db, quoted_table, "\"C\"");
            string alter = "ALTER TABLE " + quoted_table + " ALTER COLUMN " + quoted_column;
            if (before.get_type () != after.get_type ())
                db.query (alter + " TYPE " + postgres_type (after) + " USING " + conversion ());
            if (before.nullable != after.nullable)
                db.query (alter + (after.nullable ? " DROP NOT NULL" : " SET NOT NULL"));
            if (new_text != null && change_check)
                db.query ("ALTER TABLE " + quoted_table + " ADD CHECK (length(" + quoted_column + ") BETWEEN 1 AND "
                    + new_text.max_length.to_string () + ")");
        }

        private void verify_integer_conversion (Database db, string source, string collation) throws DatabaseError {
            if (before is TextField && after is IntegerField
                && db.query ("SELECT id FROM " + source + " WHERE " + quoted_column + " IS NOT NULL AND "
                    + "CAST(" + conversion () + " AS TEXT) COLLATE " + collation + " <> " + quoted_column
                    + " LIMIT 1").length != 0)
                throw new DatabaseError.INVALID_VALUE ("Conversion entière sans perte impossible : " + before.name);
        }

        private string conversion () {
            return before.get_type () == after.get_type () ? quoted_column
                : "CAST(" + quoted_column + " AS " + postgres_type (after) + ")";
        }

        private static string postgres_type (Field field) {
            return (field is TextField) ? "TEXT" : "BIGINT";
        }
    }
}
