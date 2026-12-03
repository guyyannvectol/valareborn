using ValaReborn;

private const int NOTES_MAX = 4;
private const string NOTES_AT_LIMIT = "é🙂漢ß";
private const string NOTES_TOO_LONG = "é🙂漢ßx";

private Model make_tasks (Model projects, string variant) throws DatabaseError {
    Field[] fields = {};
    if (variant != "removed")
        fields += variant == "type"
            ? (Field) new IntegerField ("title", "Titre")
            : new TextField (variant == "renamed" ? "summary" : "title", "Titre",
                variant == "length" ? 300 : 200);
    fields += new ForeignKey ("project_id", "Projet", projects, variant == "nullability");
    if (variant != "before" && variant != "text-only") {
        var estimate = variant == "unsupported" ? new IntegerField ("estimate", "Estimation")
            : new IntegerField.optional ("estimate", "Estimation");
        assert (estimate.nullable == (variant != "unsupported"));
        fields += estimate;
    }
    if (variant == "multiple")
        fields += new IntegerField.optional ("cost", "Coût");
    if (variant != "before" && variant != "integer-only") {
        fields += variant == "required-text" ? new TextField ("notes", "Notes", NOTES_MAX)
            : new TextField.optional ("notes", "Notes", variant == "optional-length" ? NOTES_MAX + 1 : NOTES_MAX);
    }
    if (variant == "reverse" || variant == "indexes-reverse") {
        fields = { fields[3], fields[2], fields[1], fields[0] };
    }
    return new Model.with_fields ("tasks", "Tâches", fields);
}

private void snapshot (Model projects, Model tags, string variant) throws DatabaseError {
    var project_model = variant == "optional-length"
        ? new Model ("projects", "Projets", { new TextField ("name", "Nom"),
            new TextField.optional ("summary", "Résumé") })
        : projects;
    var tasks = make_tasks (project_model, variant);
    if (variant == "indexes" || variant == "indexes-reverse") {
        if (variant == "indexes-reverse") {
            tasks.add_index ("tasks_title_idx", { "title" });
            tasks.add_index ("tasks_notes_idx", { "notes", "project_id" });
        } else {
            tasks.add_index ("tasks_notes_idx", { "notes", "project_id" });
            tasks.add_index ("tasks_title_idx", { "title" });
        }
    } else if (variant == "index-renamed") {
        tasks.add_index ("tasks_notes_v2_idx", { "notes", "project_id" });
        tasks.add_index ("tasks_title_idx", { "title" });
    } else if (variant == "index-changed") {
        tasks.add_index ("tasks_notes_idx", { "project_id", "notes" });
        tasks.add_index ("tasks_title_idx", { "title" });
    } else if (variant == "index-removed") {
        tasks.add_index ("tasks_title_idx", { "title" });
        tasks.add_index ("tasks_project_idx", { "project_id" });
    } else if (variant == "index-collision") {
        tasks.add_index ("task_tags", { "title" });
    } else if (variant == "index-unknown-column") {
        tasks.add_index ("tasks_missing_idx", { "missing" });
    } else if (variant == "index-duplicate-name") {
        tasks.add_index ("shared_idx", { "title" });
        project_model.add_index ("shared_idx", { "id" });
    }
    var links = new ManyToMany ("task_tags", tasks, variant == "relation" ? project_model : tags);
    Model[] models = { project_model, tags, tasks };
    if (variant == "added-table")
        models += new Model ("other", "Autre", { new TextField ("name", "Nom") });
    else if (variant == "removed-table")
        models = { project_model, tasks };
    else if (variant == "reverse" || variant == "indexes-reverse")
        models = { tasks, tags, project_model };
    print ("%s", ModelSnapshot.capture (models, variant == "removed-table"
        ? new ManyToMany[0] : new ManyToMany[] { links }));
}

#if GENERATED
private void check_index (Database db, bool sqlite) throws DatabaseError {
    if (sqlite) {
        var index = db.query ("SELECT [unique] FROM pragma_index_list('tasks') WHERE name = 'tasks_notes_idx'");
        assert (index.length == 1 && index[0].get_integer (0) == 0);
        var columns = db.query ("SELECT name FROM pragma_index_info('tasks_notes_idx') ORDER BY seqno");
        assert (columns.length == 2 && columns[0].get (0) == "notes" && columns[1].get (0) == "project_id");
    } else {
        var index = db.query ("SELECT indexdef FROM pg_indexes WHERE schemaname = current_schema()"
            + " AND tablename = 'tasks' AND indexname = 'tasks_notes_idx'");
        assert (index.length == 1 && index[0].get (0).has_prefix ("CREATE INDEX ")
            && index[0].get (0).has_suffix (" USING btree (notes, project_id)"));
    }
}

private void check_upgrade (Database db, Model tasks, ManyToMany links, bool repeat) throws DatabaseError {
    var rows = tasks.list_related (db, { "project_id.name" }, 10, 0, {}, "id", false);
    assert (rows.length == 2);
    assert (rows[0].get_integer (0) == 1 && rows[0].get (1) == "Maquette"
        && rows[0].get_integer (2) == 1 && rows[0].get (5) == "Refonte");
    assert (rows[1].get_integer (0) == 2 && rows[1].get (1) == "Prototype"
        && rows[1].get_integer (2) == 1 && rows[1].get (5) == "Refonte");
    assert (rows[1].get (3) == null && rows[1].get (4) == null);
    if (repeat) {
        assert (rows[0].get_integer (3) == int64.MAX);
        assert (rows[0].get (4) == NOTES_AT_LIMIT);
    } else {
        assert (rows[0].get (3) == null && rows[0].get (4) == null);
    }

    var tags = links.list (db, 1);
    assert (tags.length == 1 && tags[0].get_integer (0) == 1 && tags[0].get (1) == "Urgent");
    var history = db.query ("SELECT version FROM vr_migrations ORDER BY version");
    assert (history.length == 5);
    for (int i = 0; i < history.length; i++)
        assert (history[i].get_integer (0) == i + 1);
    try {
        db.query ("DELETE FROM projects WHERE id = 1");
        assert_not_reached ();
    } catch (DatabaseError.CONSTRAINT expected) {
    }
}

private void check_optional_text (Database db, Model tasks, bool sqlite) throws DatabaseError {
    assert (tasks.update (db, 1, { "Maquette", "1", int64.MAX.to_string (), null }));
    assert (db.query ("SELECT notes FROM tasks WHERE id = 1")[0].get (0) == null);
    foreach (string invalid in new string[] { "", " \t", NOTES_TOO_LONG }) {
        try {
            tasks.update (db, 1, { "Maquette", "1", null, invalid });
            assert_not_reached ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
    }
    assert (tasks.update (db, 1, { "Maquette", "1", int64.MAX.to_string (), NOTES_AT_LIMIT }));
    assert (db.query ("SELECT notes FROM tasks WHERE id = 1")[0].get (0) == NOTES_AT_LIMIT);
    db.query ("UPDATE tasks SET notes = NULL WHERE id = 1");
    db.query ("UPDATE tasks SET notes = $1 WHERE id = 1", { NOTES_AT_LIMIT });
    foreach (string invalid in new string[] { "", NOTES_TOO_LONG }) {
        try {
            db.query ("UPDATE tasks SET notes = $1 WHERE id = 1", { invalid });
            assert_not_reached ();
        } catch (DatabaseError.CONSTRAINT expected) {
        }
    }
    if (sqlite) {
        foreach (string invalid in new string[] { "X'61'", "'ab' || char(0) || 'cdef'" }) {
            try {
                db.query ("UPDATE tasks SET notes = " + invalid + " WHERE id = 1");
                assert_not_reached ();
            } catch (DatabaseError.CONSTRAINT expected) {
            }
        }
    }
    assert (db.query ("SELECT notes FROM tasks WHERE id = 1")[0].get (0) == NOTES_AT_LIMIT);
}

private void check_optional_text_definition () throws DatabaseError {
    try {
        new Model ("invalid", "Invalide", { new TextField.optional ("notes", "Notes", 0) });
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}
    try {
        new SchemaOperation.add_nullable_text_column ("tasks", "notes", 0);
        assert_not_reached ();
    } catch (DatabaseError.MIGRATION expected) {}
}
#endif

private void exercise (Model projects, Model tags, string command, string schema) throws Error {
    assert (Regex.match_simple ("^proposals_[0-9a-f]{32}\\z", schema));
    string? dsn = Environment.get_variable ("VR_TEST_POSTGRES");
    var db = dsn == null ? new Database.sqlite (command == "fresh" ? ":memory:" : "tasks.sqlite")
        : new Database.postgres (dsn);
    if (dsn != null) {
        if (command == "cleanup") {
            db.query ("DROP SCHEMA IF EXISTS " + schema + " CASCADE");
            return;
        }
        if (command == "seed" || command == "fresh")
            db.query ("CREATE SCHEMA " + schema);
        db.query ("SET search_path TO " + schema);
    }
    var old_tasks = make_tasks (projects, "before");
    var old_links = new ManyToMany ("task_tags", old_tasks, tags);
    Migration[] history = { projects.create_table (1), old_tasks.create_table (2),
        tags.create_table (3), old_links.create_table (4) };
    if (command == "seed") {
        db.migrate (history);
        string project = projects.insert (db, { "Refonte" }).to_string ();
        int64 first = old_tasks.insert (db, { "Maquette", project });
        old_tasks.insert (db, { "Prototype", project });
        old_links.add (db, first, tags.insert (db, { "Urgent" }));
        return;
    }
    #if GENERATED
        var tasks = make_tasks (projects, "after");
        if (command == "fresh") {
            check_optional_text_definition ();
            db.migrate ({ projects.create_table (1), tasks.create_table (2) });
            var project = projects.insert (db, { "Refonte" });
            assert (tasks.insert (db, { "Maquette", project.to_string (), null, null }) == 1);
            check_optional_text (db, tasks, dsn == null);
            return;
        }
        var links = new ManyToMany ("task_tags", tasks, tags);
        history += migration_5 ();
        db.migrate (history);
        check_index (db, dsn == null);
        check_upgrade (db, tasks, links, command == "again");
        if (command == "apply") {
            check_optional_text (db, tasks, dsn == null);
            if (dsn == null) {
                try {
                    db.query ("UPDATE tasks SET estimate = 'not an integer' WHERE id = 1");
                    assert_not_reached ();
                } catch (DatabaseError.CONSTRAINT expected) {
                }
            }
        }
    #else
        assert_not_reached ();
    #endif
}

int main (string[] args) {
    try {
        var projects = new Model ("projects", "Projets", { new TextField ("name", "Nom") });
        var tags = new Model ("tags", "Étiquettes", { new TextField ("name", "Nom") });
        if (args[1] == "snapshot")
            snapshot (projects, tags, args[2]);
        else
            exercise (projects, tags, args[1], args[2]);
        return 0;
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
}
