namespace ValaReborn {
    public sealed class ModelSnapshot : Object {
        private ModelSnapshot () {}

        /** Captures the declared model schema, without connecting to a database. */
        public static string capture (Model[] models, ManyToMany[] relations = {}) throws DatabaseError {
            var models_by_table = new HashTable<string, Model> (str_hash, str_equal);
            foreach (var model in models) {
                if (models_by_table.contains (model.table_name))
                    throw new DatabaseError.INVALID_MODEL ("Table en double : " + model.table_name);
                models_by_table.insert (model.table_name, model);
            }
            var model_tables = models_by_table.get_keys ();
            model_tables.sort (strcmp);

            var snapshot = new StringBuilder ();
            var indexes = new HashTable<string, string> (str_hash, str_equal);
            int format_version = 1;
            foreach (unowned string table in model_tables) {
                unowned Model model = models_by_table[table];
                snapshot.append_printf ("table\t%s\n", table);
                var columns = new List<string> ();
                foreach (var field in model.get_columns ())
                    columns.prepend (describe_column (table, field, models_by_table));
                columns.sort (strcmp);
                foreach (unowned string column in columns)
                    snapshot.append (column);
                foreach (unowned ModelIndex index in model.get_indexes ()) {
                    if (models_by_table.contains (index.name) || indexes.contains (index.name))
                        throw new DatabaseError.INVALID_MODEL ("Nom d’index déjà utilisé : " + index.name);
                    format_version = int.max (format_version, index.unique ? 3 : 2);
                    indexes.insert (index.name, "%s\t%s\t%s\t%s\n".printf (index.unique ? "unique_index" : "index",
                        table, index.name,
                        string.joinv ("\t", index.columns)));
                }
            }

            var relations_by_table = new HashTable<string, ManyToMany> (str_hash, str_equal);
            foreach (var relation in relations) {
                string table = relation.table_name;
                if (models_by_table.contains (table) || relations_by_table.contains (table))
                    throw new DatabaseError.INVALID_MODEL ("Table en double : " + table);
                if (indexes.contains (table))
                    throw new DatabaseError.INVALID_MODEL ("Nom d’index déjà utilisé : " + table);
                require_model (models_by_table, relation.source);
                require_model (models_by_table, relation.target);
                relations_by_table.insert (table, relation);
            }
            var relation_tables = relations_by_table.get_keys ();
            relation_tables.sort (strcmp);
            foreach (unowned string table in relation_tables) {
                unowned ManyToMany relation = relations_by_table[table];
                snapshot.append_printf ("relation\t%s\t%s\t%s\n", table,
                    relation.source.table_name, relation.target.table_name);
            }
            var index_names = indexes.get_keys ();
            index_names.sort (strcmp);
            foreach (unowned string name in index_names)
                snapshot.append (indexes[name]);
            return "valareborn-model-snapshot\t%d\n".printf (format_version) + snapshot.str;
        }

        private static string describe_column (string table, Field field, HashTable<string, Model> models)
                                               throws DatabaseError {
            Type field_type = field.get_type ();
            string kind;
            string parameter = "";
            // A subclass can override SQL constraints; only these exact types are represented.
            if (field_type == typeof (TextField)) {
                kind = "text";
                parameter = "\t%d".printf (((TextField) field).max_length);
            } else if (field_type == typeof (IntegerField)) {
                kind = "integer";
            } else if (field_type == typeof (BooleanField)) {
                kind = "boolean";
            } else if (field_type == typeof (ForeignKey)) {
                kind = "foreign_key";
                var target = ((ForeignKey) field).target;
                require_model (models, target);
                parameter = "\t" + target.table_name;
            } else {
                throw new DatabaseError.INVALID_MODEL ("Type de champ non pris en charge : "
                    + table + "." + field.name);
            }
            return "column\t%s\t%s\t%s\t%s%s\n".printf (table, field.name,
                kind, field.nullable ? "nullable" : "required", parameter);
        }

        private static void require_model (HashTable<string, Model> models, Model model) throws DatabaseError {
            if (models.lookup (model.table_name) != model)
                throw new DatabaseError.INVALID_MODEL ("Modèle référencé absent de l’instantané : " + model.table_name);
        }
    }
}
