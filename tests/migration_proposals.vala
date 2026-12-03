using ValaReborn;

private const int NOTES_MAX = 4;
private const string NOTES_AT_LIMIT = "é🙂漢ß";
private const string NOTES_TOO_LONG = "é🙂漢ßx";
private const string LONG_JUNCTION = "release_artifacts_for_distribution_and_reference_testing";

private Model make_tasks (Model projects, string variant, Model? releases = null) throws DatabaseError {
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
            : new TextField.optional (variant == "unique-indexes" ? "details" : "notes", "Notes",
                variant == "optional-length" ? NOTES_MAX + 1 : NOTES_MAX);
    }
    if (variant == "reverse" || variant == "indexes-reverse") {
        fields = { fields[3], fields[2], fields[1], fields[0] };
    }
    if (releases != null) {
        fields += new ForeignKey ("review_project_id", "Projet de relecture", projects, true);
        fields += new ForeignKey ("release_id", "Version", releases, true);
    }
    return new Model.with_fields ("tasks", "Tâches", fields);
}

private void snapshot (Model projects, Model tags, string variant) throws DatabaseError {
    var project_model = variant == "optional-length"
        ? new Model ("projects", "Projets", { new TextField ("name", "Nom"),
            new TextField.optional ("summary", "Résumé") })
        : projects;
    Model? releases = null;
    if (variant == "tables") {
        releases = new Model.with_fields ("releases", "Versions", {
            new TextField ("name", "Nom", 20),
            new IntegerField ("build", "Build"),
            new IntegerField.optional ("size", "Taille")
        });
    }
    var tasks = make_tasks (project_model, variant, releases);
    if (variant == "indexes" || variant == "indexes-reverse" || variant == "tables") {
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
    } else if (variant == "unique-indexes") {
        tasks.add_index ("tasks_notes_idx", { "details", "project_id" });
        tasks.add_unique_index ("tasks_project_details_unique", { "project_id", "details" });
        project_model.add_unique_index ("projects_name_unique", { "name" });
    } else if (variant == "unique-index-collision") {
        tasks.add_index ("tasks_title_idx", { "title" });
        tasks.add_unique_index ("tasks_title_idx", { "title" });
    }
    var links = new ManyToMany ("task_tags", tasks, variant == "relation" ? project_model : tags);
    ManyToMany[] relations = { links };
    Model[] models = { project_model, tags, tasks };
    if (releases != null) {
        tasks.add_index ("tasks_review_release_idx", { "review_project_id", "release_id" });
        var artifacts = new Model.with_fields ("artifacts", "Artefacts", {
            new BooleanField ("ready", "Prêt"),
            new ForeignKey ("release_id", "Version", releases),
            new ForeignKey ("project_id", "Projet", project_model, true),
            new TextField.optional ("label", "Libellé", 4)
        });
        artifacts.add_index ("artifacts_release_project_idx", { "release_id", "project_id" });
        relations += new ManyToMany ("task_artifacts", tasks, artifacts);
        relations += new ManyToMany (LONG_JUNCTION, releases, artifacts);
        models += artifacts;
        models += releases;
        models += new Model ("other", "Autre", { new TextField ("name", "Nom") });
    } else if (variant == "removed-table")
        models = { project_model, tasks };
    else if (variant == "reverse" || variant == "indexes-reverse")
        models = { tasks, tags, project_model };
    print ("%s", ModelSnapshot.capture (models, variant == "removed-table" ? new ManyToMany[0] : relations));
}

#if GENERATED
private void check_index (Database db, bool sqlite, string table, string name, string[] expected_columns,
                          bool unique = false)
                          throws DatabaseError {
    if (sqlite) {
        var index = db.query ("SELECT [unique] FROM pragma_index_list($1) WHERE name = $2", { table, name });
        assert (index.length == 1 && index[0].get_integer (0) == (unique ? 1 : 0));
        var columns = db.query ("SELECT name FROM pragma_index_info($1) ORDER BY seqno", { name });
        assert (columns.length == expected_columns.length);
        for (int i = 0; i < columns.length; i++)
            assert (columns[i].get (0) == expected_columns[i]);
    } else {
        var index = db.query ("SELECT indexdef FROM pg_indexes WHERE schemaname = current_schema()"
            + " AND tablename = $1 AND indexname = $2", { table, name });
        assert (index.length == 1 && index[0].get (0).has_prefix (unique ? "CREATE UNIQUE INDEX " : "CREATE INDEX ")
            && index[0].get (0).has_suffix (" USING btree (" + string.joinv (", ", expected_columns) + ")"));
    }
}

private void check_new_tables (Database db, bool sqlite, bool repeat) throws DatabaseError {
    check_index (db, sqlite, "artifacts", "artifacts_release_project_idx", { "release_id", "project_id" });
    if (!repeat) {
        assert (db.query ("INSERT INTO releases (name, build) VALUES ('Première', 42) RETURNING id")[0]
            .get_integer (0) == 1);
        assert (db.query ("INSERT INTO artifacts (ready, release_id, project_id) VALUES (1, 1, 1) RETURNING id")[0]
            .get_integer (0) == 1);
        db.query ("INSERT INTO artifacts (ready, release_id) VALUES (0, 1)");
        foreach (string sql in new string[] {
            "UPDATE artifacts SET release_id = 999 WHERE id = 1",
            "UPDATE artifacts SET project_id = 999 WHERE id = 1",
            "UPDATE artifacts SET release_id = NULL WHERE id = 1",
            "DELETE FROM releases WHERE id = 1",
            "UPDATE artifacts SET ready = 2 WHERE id = 1",
            "UPDATE artifacts SET label = 'longer' WHERE id = 1",
            "UPDATE releases SET build = NULL WHERE id = 1"
        }) {
            try {
                db.query (sql);
                assert_not_reached ();
            } catch (DatabaseError.CONSTRAINT expected) {}
        }
    }
    var rows = db.query ("SELECT a.ready, a.label, r.name, r.build, r.size, p.name FROM artifacts a"
        + " JOIN releases r ON r.id = a.release_id LEFT JOIN projects p ON p.id = a.project_id ORDER BY a.id");
    assert (rows.length == 2 && rows[0].get_boolean (0) == true && rows[0].get (1) == null
        && rows[0].get (2) == "Première" && rows[0].get_integer (3) == 42 && rows[0].get (4) == null
        && rows[0].get (5) == "Refonte" && rows[1].get_boolean (0) == false && rows[1].get (5) == null);
    assert (db.query ("SELECT id FROM other").length == 0);
}

private void check_nullable_foreign_keys (Database db, Model projects, bool sqlite, bool repeat)
                                          throws DatabaseError {
    check_index (db, sqlite, "tasks", "tasks_review_release_idx", { "review_project_id", "release_id" });
    const string QUERY = "SELECT title, review_project_id, release_id FROM tasks ORDER BY id";
    if (!repeat) {
        var old_rows = db.query (QUERY);
        assert (old_rows.length == 2);
        foreach (var row in old_rows)
            assert (row.get (1) == null && row.get (2) == null);
        assert (projects.insert (db, { "Relecture" }) == 2);
        db.query ("UPDATE tasks SET review_project_id = 2, release_id = 1 WHERE id = 1");
        foreach (string sql in new string[] {
            "UPDATE tasks SET review_project_id = 999 WHERE id = 1",
            "UPDATE tasks SET release_id = 999 WHERE id = 1",
            "DELETE FROM projects WHERE id = 2"
        }) {
            try {
                db.query (sql);
                assert_not_reached ();
            } catch (DatabaseError.CONSTRAINT expected) {}
        }
        db.query ("UPDATE tasks SET review_project_id = 2, release_id = 1 WHERE id = 2");
        db.query ("UPDATE tasks SET review_project_id = NULL, release_id = NULL WHERE id = 2");
    }
    var rows = db.query (QUERY);
    assert (rows.length == 2 && rows[0].get (0) == "Maquette" && rows[0].get_integer (1) == 2
        && rows[0].get_integer (2) == 1 && rows[1].get (0) == "Prototype"
        && rows[1].get (1) == null && rows[1].get (2) == null);
}

private void check_new_relations (Database db, bool sqlite, bool repeat) throws DatabaseError {
    check_index (db, sqlite, "task_artifacts", "task_artifacts_target_idx", { "target_id" });
    check_index (db, sqlite, LONG_JUNCTION, "release_artifacts_for_distribution__dfbe07846adc42bc_target_idx",
        { "target_id" });
    const string QUERY = "SELECT source_id, target_id FROM task_artifacts";
    if (!repeat) {
        assert (db.query (QUERY).length == 0);
        db.query ("INSERT INTO task_artifacts VALUES (1, 1)");
        foreach (string values in new string[] { "(1, 1)", "(999, 1)", "(1, 999)" }) {
            try {
                db.query ("INSERT INTO task_artifacts VALUES " + values);
                assert_not_reached ();
            } catch (DatabaseError.CONSTRAINT expected) {}
        }
        string task = db.query ("INSERT INTO tasks (title, project_id) VALUES ('Temporaire', 1) RETURNING id")[0]
            .get (0);
        string artifact = db.query ("INSERT INTO artifacts (ready, release_id) VALUES (0, 1) RETURNING id")[0]
            .get (0);
        db.query ("INSERT INTO task_artifacts VALUES ($1, 2), (2, $2)", { task, artifact });
        db.query ("DELETE FROM tasks WHERE id = $1", { task });
        db.query ("DELETE FROM artifacts WHERE id = $1", { artifact });
        assert (db.query ("SELECT id FROM tasks WHERE id = 2").length == 1);
        assert (db.query ("SELECT id FROM artifacts WHERE id = 2").length == 1);
    }
    var rows = db.query (QUERY);
    assert (rows.length == 1 && rows[0].get_integer (0) == 1 && rows[0].get_integer (1) == 1);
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

private void check_rename (Database db, bool sqlite) throws DatabaseError {
    check_index (db, sqlite, "tasks", "tasks_notes_idx", { "details", "project_id" });
    var rows = db.query ("SELECT t.title, t.details, t.duration, p.name FROM tasks t"
        + " JOIN projects p ON p.id = t.project_id ORDER BY t.id");
    assert (rows.length == 2 && rows[0].get (0) == "Maquette" && rows[0].get (1) == NOTES_AT_LIMIT
        && rows[0].get_integer (2) == int64.MAX && rows[0].get (3) == "Refonte");
    assert (rows[1].get (0) == "Prototype" && rows[1].get (1) == null && rows[1].get (2) == null);
    var history = db.query ("SELECT version FROM vr_migrations ORDER BY version");
    assert (history.length == 6 && history[5].get_integer (0) == 6);
    try {
        db.query ("SELECT notes FROM tasks");
        assert_not_reached ();
    } catch (DatabaseError.QUERY expected) {}
    try {
        db.query ("UPDATE tasks SET details = $1 WHERE id = 1", { NOTES_TOO_LONG });
        assert_not_reached ();
    } catch (DatabaseError.CONSTRAINT expected) {}
}

private void check_unique_indexes (Database db, bool sqlite, Migration[] history) throws DatabaseError {
    db.query ("UPDATE tasks SET details = $1 WHERE id = 2", { NOTES_AT_LIMIT });
    try {
        db.migrate (history);
        assert_not_reached ();
    } catch (DatabaseError.CONSTRAINT expected) {}
    var versions = db.query ("SELECT version FROM vr_migrations ORDER BY version");
    assert (versions.length == 7 && versions[6].get_integer (0) == 7);
    assert (db.query ("SELECT id FROM tasks WHERE details = $1", { NOTES_AT_LIMIT }).length == 2);
    string index_query = sqlite ? "SELECT name FROM sqlite_master WHERE type = 'index' AND name IN ($1, $2)"
        : "SELECT indexname FROM pg_indexes WHERE schemaname = current_schema() AND indexname IN ($1, $2)";
    assert (db.query (index_query, { "projects_name_unique", "tasks_project_details_unique" }).length == 0);

    db.query ("UPDATE tasks SET details = NULL WHERE id = 2");
    db.migrate (history);
    db.migrate (history);
    versions = db.query ("SELECT version FROM vr_migrations ORDER BY version");
    assert (versions.length == 8 && versions[7].get_integer (0) == 8);
    check_index (db, sqlite, "projects", "projects_name_unique", { "name" }, true);
    check_index (db, sqlite, "tasks", "tasks_project_details_unique", { "project_id", "details" }, true);
    try {
        db.query ("INSERT INTO projects (name) VALUES ('Refonte')");
        assert_not_reached ();
    } catch (DatabaseError.CONSTRAINT expected) {}
    try {
        db.query ("INSERT INTO tasks (title, project_id, details) VALUES ('Doublon', 1, $1)", { NOTES_AT_LIMIT });
        assert_not_reached ();
    } catch (DatabaseError.CONSTRAINT expected) {}
    var project = db.query ("INSERT INTO projects (name) VALUES ('Autre projet') RETURNING id");
    db.query ("INSERT INTO tasks (title, project_id, details) VALUES ('Autre projet', $1, $2)",
        { project[0].get (0), NOTES_AT_LIMIT });
    db.query ("INSERT INTO tasks (title, project_id) VALUES ('Détails facultatifs', 1)");
    assert (db.query ("SELECT id FROM tasks WHERE project_id = 1 AND details IS NULL").length == 3);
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
        if (command == "unique") {
            history += migration_6 ();
            history += migration_7 ();
            history += migration_8 ();
            check_unique_indexes (db, dsn == null, history);
            return;
        }
        if (command == "rename" || command == "required") {
            history += migration_6 ();
            db.migrate (history);
            check_rename (db, dsn == null);
            if (command == "required") {
                history += migration_7 ();
                db.migrate (history);
                db.migrate (history);
                db.query ("INSERT INTO tasks (title, project_id) VALUES ('Suivi', 1)");
                var rows = db.query ("SELECT archived, balance, status FROM tasks ORDER BY id");
                assert (rows.length == 3);
                foreach (var row in rows) {
                    assert (row.get_boolean (0) == false && row.get_integer (1) == int64.MIN
                        && row.get (2) == "L'été\\ok");
                }
                try {
                    db.query ("UPDATE tasks SET status = NULL WHERE id = 1");
                    assert_not_reached ();
                } catch (DatabaseError.CONSTRAINT expected) {}
            }
            return;
        }
        db.migrate (history);
        bool repeat = command == "again";
        check_index (db, dsn == null, "tasks", "tasks_notes_idx", { "notes", "project_id" });
        check_upgrade (db, tasks, links, repeat);
        check_new_tables (db, dsn == null, repeat);
        check_nullable_foreign_keys (db, projects, dsn == null, repeat);
        check_new_relations (db, dsn == null, repeat);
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
