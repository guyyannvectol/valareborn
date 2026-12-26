namespace ValaReborn {
    public enum MigrationStepStatus {
        APPLIED,
        PENDING,
        ROLLBACK
    }

    /** One inspected step in a forward or rollback migration plan. */
    public class MigrationPlanStep : Object {
        public int version { get; private set; }
        public string name { get; private set; }
        public int[] dependencies;
        public MigrationStepStatus status { get; private set; }
        public string[] statements { get; private set; }
        public bool has_data_work { get; private set; }
        public bool reversible { get; private set; }

        internal MigrationPlanStep (int version, string name, int[] dependencies,
                                    MigrationStepStatus status, string[] statements,
                                    bool has_data_work, bool reversible) {
            this.version = version;
            this.name = name;
            this.dependencies = dependencies;
            this.status = status;
            this.statements = statements;
            this.has_data_work = has_data_work;
            this.reversible = reversible;
        }
    }

    /** Read-only preview of pending migrations or a rollback plan for a Database. */
    public class MigrationPlan : Object {
        public bool is_postgres { get; private set; }
        public int current_version { get; private set; }
        public int target_version { get; private set; }
        public MigrationPlanStep[] steps;

        internal MigrationPlan (bool is_postgres, int current_version, int target_version,
                                MigrationPlanStep[] steps) {
            this.is_postgres = is_postgres;
            this.current_version = current_version;
            this.target_version = target_version;
            this.steps = steps;
        }

        public MigrationPlanStep[] pending_steps () {
            MigrationPlanStep[] result = {};
            foreach (var step in steps) {
                if (step.status != MigrationStepStatus.APPLIED)
                    result += step;
            }
            return result;
        }

        /** Render a deterministic SQL preview of all non-applied steps in execution order. */
        public string format_sql () {
            var out_sql = new StringBuilder ();
            out_sql.append_printf ("-- Plan de migration (%s) : v%d -> v%d\n",
                is_postgres ? "PostgreSQL" : "SQLite", current_version, target_version);
            var active = pending_steps ();
            if (active.length == 0) {
                out_sql.append ("-- Aucune opération à exécuter.\n");
                return out_sql.str;
            }
            foreach (var step in active) {
                string kind = step.status == MigrationStepStatus.ROLLBACK ? "rollback" : "pending";
                string label = step.name == "" ? "" : " (" + step.name + ")";
                out_sql.append_printf ("-- Migration v%d%s [%s, %s]\n",
                    step.version, label, kind, step.reversible ? "réversible" : "irréversible");
                if (step.dependencies.length > 0) {
                    string[] deps = new string[step.dependencies.length];
                    for (int i = 0; i < step.dependencies.length; i++)
                        deps[i] = "v%d".printf (step.dependencies[i]);
                    out_sql.append_printf ("-- Dépendances : %s\n", string.joinv (", ", deps));
                }
                if (step.status == MigrationStepStatus.ROLLBACK && step.has_data_work)
                    out_sql.append ("-- [callback de retour arrière de données]\n");
                foreach (string sql in step.statements) {
                    out_sql.append (sql);
                    if (!sql.has_suffix (";"))
                        out_sql.append_c (';');
                    out_sql.append_c ('\n');
                }
                if (step.status == MigrationStepStatus.PENDING && step.has_data_work)
                    out_sql.append ("-- [callback de reprise de données]\n");
            }
            return out_sql.str;
        }

        /** Render a concise human-readable status table of every step. */
        public string format_summary () {
            var summary = new StringBuilder ();
            summary.append_printf ("Moteur : %s | Version courante : v%d | Cible : v%d\n",
                is_postgres ? "PostgreSQL" : "SQLite", current_version, target_version);
            foreach (var step in steps) {
                string status_label;
                switch (step.status) {
                    case MigrationStepStatus.APPLIED: status_label = "APPLIQUÉE"; break;
                    case MigrationStepStatus.PENDING: status_label = "EN ATTENTE"; break;
                    case MigrationStepStatus.ROLLBACK: status_label = "RETOUR ARRIÈRE"; break;
                    default: status_label = "?"; break;
                }
                string label = step.name == "" ? "" : " " + step.name;
                summary.append_printf ("- v%d%s [%s] (%d SQL%s, %s)\n",
                    step.version, label, status_label, step.statements.length,
                    step.has_data_work ? " + données" : "",
                    step.reversible ? "réversible" : "irréversible");
            }
            return summary.str;
        }
    }

    /**
     * Portable logical backup and transactional restore for declared Model and ManyToMany tables.
     * Works identically on SQLite and PostgreSQL and resets PostgreSQL identity sequences after restore.
     */
    public sealed class DatabaseBackup : Object {
        private DatabaseBackup () {}

        /** Capture all rows of models and relations plus applied migration versions as JSON. */
        public static string capture (Database db, Model[] models, ManyToMany[] relations = {}) throws DatabaseError {
            Model[] ordered = order_models (models, relations);
            var builder = new Json.Builder ();
            db.transaction (conn => {
                var migrations = conn.applied_migration_versions ();
                builder.begin_object ();
                builder.set_member_name ("format");
                builder.add_int_value (1);
                builder.set_member_name ("migrations");
                builder.begin_array ();
                foreach (int v in migrations)
                    builder.add_int_value (v);
                builder.end_array ();

                builder.set_member_name ("tables");
                builder.begin_object ();
                foreach (var model in ordered) {
                    builder.set_member_name (model.table_name);
                    builder.begin_object ();
                    var fields = model.get_columns ();
                    builder.set_member_name ("columns");
                    builder.begin_array ();
                    builder.add_string_value ("id");
                    foreach (var field in fields)
                        builder.add_string_value (field.name);
                    builder.end_array ();

                    var rows = conn.query ("SELECT " + model.record_columns ("t0")
                        + " FROM " + model.table + " AS t0 ORDER BY t0.id");
                    builder.set_member_name ("rows");
                    builder.begin_array ();
                    for (uint r = 0; r < rows.length; r++) {
                        builder.begin_array ();
                        for (int c = 0; c <= fields.length; c++) {
                            string? cell = rows[r].get (c);
                            if (cell == null)
                                builder.add_null_value ();
                            else
                                builder.add_string_value (cell);
                        }
                        builder.end_array ();
                    }
                    builder.end_array ();
                    builder.end_object ();
                }
                builder.end_object ();

                builder.set_member_name ("relations");
                builder.begin_object ();
                foreach (var relation in relations) {
                    builder.set_member_name (relation.table_name);
                    builder.begin_array ();
                    var links = conn.query ("SELECT source_id, target_id FROM " + relation.table
                        + " ORDER BY source_id, target_id");
                    for (uint r = 0; r < links.length; r++) {
                        builder.begin_array ();
                        builder.add_string_value (links[r].get (0));
                        builder.add_string_value (links[r].get (1));
                        builder.end_array ();
                    }
                    builder.end_array ();
                }
                builder.end_object ();
                builder.end_object ();
            });

            var generator = new Json.Generator ();
            generator.set_root (builder.get_root ());
            return generator.to_data (null);
        }

        /**
         * Atomically replace all rows of the declared models and relations from a captured JSON backup.
         * Preserves original primary keys and synchronizes PostgreSQL identity sequences.
         */
        public static void restore (Database db, Model[] models, ManyToMany[] relations, string backup_json)
                                    throws DatabaseError {
            Model[] ordered = order_models (models, relations);
            var parser = new Json.Parser ();
            try {
                if (!parser.load_from_data (backup_json))
                    throw new DatabaseError.MIGRATION ("Sauvegarde JSON invalide");
            } catch (Error error) {
                throw new DatabaseError.MIGRATION ("Sauvegarde JSON invalide : " + error.message);
            }
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                throw new DatabaseError.MIGRATION ("Objet racine JSON attendu");
            var obj = root.get_object ();
            if (!obj.has_member ("format") || obj.get_int_member ("format") != 1
                || !obj.has_member ("tables") || !obj.has_member ("relations"))
                throw new DatabaseError.MIGRATION ("Format de sauvegarde non pris en charge");
            var tables_obj = obj.get_object_member ("tables");
            var relations_obj = obj.get_object_member ("relations");

            foreach (var model in ordered) {
                if (!tables_obj.has_member (model.table_name))
                    throw new DatabaseError.MIGRATION ("Table absente de la sauvegarde : " + model.table_name);
            }
            foreach (var relation in relations) {
                if (!relations_obj.has_member (relation.table_name))
                    throw new DatabaseError.MIGRATION ("Relation absente de la sauvegarde : " + relation.table_name);
            }

            db.transaction (conn => {
                // Delete children before parents to satisfy foreign keys.
                foreach (var relation in relations)
                    conn.query ("DELETE FROM " + relation.table);
                for (int i = ordered.length - 1; i >= 0; i--)
                    conn.query ("DELETE FROM " + ordered[i].table);

                // Re-insert parents before children preserving original IDs.
                foreach (var model in ordered) {
                    var table_node = tables_obj.get_object_member (model.table_name);
                    var expected_cols = table_node.get_array_member ("columns");
                    var fields = model.get_columns ();
                    if (expected_cols.get_length () != fields.length + 1
                        || expected_cols.get_string_element (0) != "id")
                        throw new DatabaseError.MIGRATION ("Colonnes incompatibles pour la table : " + model.table_name);
                    string[] col_names = { "\"id\"" };
                    string[] placeholders = { "$1" };
                    for (int i = 0; i < fields.length; i++) {
                        if (expected_cols.get_string_element (i + 1) != fields[i].name)
                            throw new DatabaseError.MIGRATION (
                                "Colonne incompatible dans la sauvegarde : " + model.table_name + "." + fields[i].name);
                        col_names += Model.quote (fields[i].name);
                        placeholders += "$%d".printf (i + 2);
                    }
                    string insert_sql = "INSERT INTO " + model.table + " (" + string.joinv (", ", col_names)
                        + ") VALUES (" + string.joinv (", ", placeholders) + ")";
                    var rows = table_node.get_array_member ("rows");
                    for (uint r = 0; r < rows.get_length (); r++) {
                        var row_arr = rows.get_array_element (r);
                        if (row_arr.get_length () != fields.length + 1)
                            throw new DatabaseError.MIGRATION ("Largeur de ligne invalide dans : " + model.table_name);
                        string?[] params = new string?[fields.length + 1];
                        int64 id_val = 0;
                        var id_node = row_arr.get_element (0);
                        if (id_node.is_null () || !parse_decimal (id_node.get_string (), out id_val) || id_val <= 0)
                            throw new DatabaseError.MIGRATION ("Identifiant invalide dans la sauvegarde : " + model.table_name);
                        params[0] = id_val.to_string ();
                        for (int c = 0; c < fields.length; c++) {
                            var cell = row_arr.get_element (c + 1);
                            params[c + 1] = cell.is_null () ? null : fields[c].normalize (cell.get_string ());
                        }
                        conn.query (insert_sql, params);
                    }
                    if (conn.is_postgres) {
                        var seq = conn.query ("SELECT pg_get_serial_sequence(current_schema() || '.' || $1, 'id')",
                            { model.table_name });
                        if (seq.length == 1 && seq[0].get (0) != null) {
                            conn.query ("SELECT setval($1, COALESCE((SELECT MAX(id) FROM " + model.table
                                + "), 1), EXISTS (SELECT 1 FROM " + model.table + "))",
                                { seq[0].get (0) });
                        }
                    }
                }

                foreach (var relation in relations) {
                    var links = relations_obj.get_array_member (relation.table_name);
                    for (uint r = 0; r < links.get_length (); r++) {
                        var pair = links.get_array_element (r);
                        if (pair.get_length () != 2)
                            throw new DatabaseError.MIGRATION ("Lien invalide dans : " + relation.table_name);
                        int64 src = 0, tgt = 0;
                        if (!parse_decimal (pair.get_string_element (0), out src) || src <= 0
                            || !parse_decimal (pair.get_string_element (1), out tgt) || tgt <= 0)
                            throw new DatabaseError.MIGRATION ("Identifiant de lien invalide dans : " + relation.table_name);
                        conn.query ("INSERT INTO " + relation.table + " (source_id, target_id) VALUES ($1, $2)",
                            { src.to_string (), tgt.to_string () });
                    }
                }
            });
        }

        private static Model[] order_models (Model[] models, ManyToMany[] relations) throws DatabaseError {
            var by_name = new HashTable<string, Model> (str_hash, str_equal);
            foreach (var model in models) {
                if (by_name.contains (model.table_name))
                    throw new DatabaseError.INVALID_MODEL ("Table en double : " + model.table_name);
                by_name.insert (model.table_name, model);
            }
            var seen_rel = new GenericSet<string> (str_hash, str_equal);
            foreach (var relation in relations) {
                if (by_name.contains (relation.table_name) || seen_rel.contains (relation.table_name))
                    throw new DatabaseError.INVALID_MODEL ("Table de liaison en double : " + relation.table_name);
                if (by_name.lookup (relation.source.table_name) != relation.source
                    || by_name.lookup (relation.target.table_name) != relation.target)
                    throw new DatabaseError.INVALID_MODEL ("Modèle lié absent de la sauvegarde : " + relation.table_name);
                seen_rel.add (relation.table_name);
            }

            var indegree = new HashTable<string, int> (str_hash, str_equal);
            var dependents = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
            foreach (var model in models) {
                indegree.insert (model.table_name, 0);
                dependents.insert (model.table_name, new GenericArray<string> ());
            }
            foreach (var model in models) {
                var deps_seen = new GenericSet<string> (str_hash, str_equal);
                foreach (var field in model.get_columns ()) {
                    var fk = field as ForeignKey;
                    if (fk == null)
                        continue;
                    if (by_name.lookup (fk.target.table_name) != fk.target)
                        throw new DatabaseError.INVALID_MODEL (
                            "Modèle référencé absent de la sauvegarde : " + fk.target.table_name);
                    if (fk.target.table_name == model.table_name || deps_seen.contains (fk.target.table_name))
                        continue;
                    deps_seen.add (fk.target.table_name);
                    dependents.lookup (fk.target.table_name).add (model.table_name);
                    indegree.insert (model.table_name, indegree.lookup (model.table_name) + 1);
                }
            }

            Model[] ordered = {};
            var remaining = new GenericSet<string> (str_hash, str_equal);
            foreach (var model in models)
                remaining.add (model.table_name);
            while (remaining.length > 0) {
                string? next_name = null;
                foreach (unowned string name in remaining.get_values ()) {
                    if (indegree.lookup (name) == 0 && (next_name == null || strcmp (name, next_name) < 0))
                        next_name = name;
                }
                if (next_name == null)
                    throw new DatabaseError.MIGRATION ("Dépendance cyclique entre modèles lors de la sauvegarde");
                remaining.remove (next_name);
                ordered += by_name.lookup (next_name);
                var deps = dependents.lookup (next_name);
                for (uint i = 0; i < deps.length; i++)
                    indegree.insert (deps[i], indegree.lookup (deps[i]) - 1);
            }
            return ordered;
        }
    }
}
