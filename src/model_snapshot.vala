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

            var snapshot = new StringBuilder ("valareborn-model-snapshot\t1\n");
            foreach (unowned string table in model_tables) {
                unowned Model model = models_by_table[table];
                snapshot.append_printf ("table\t%s\n", table);
                var columns = new List<string> ();
                foreach (var field in model.get_columns ())
                    columns.prepend (describe_column (table, field, models_by_table));
                columns.sort (strcmp);
                foreach (unowned string column in columns)
                    snapshot.append (column);
            }

            var relations_by_table = new HashTable<string, ManyToMany> (str_hash, str_equal);
            foreach (var relation in relations) {
                string table = relation.table_name;
                if (models_by_table.contains (table) || relations_by_table.contains (table))
                    throw new DatabaseError.INVALID_MODEL ("Table en double : " + table);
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
            return snapshot.str;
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
