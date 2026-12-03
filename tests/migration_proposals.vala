using ValaReborn;

private Model make_tasks (Model projects, string variant) throws DatabaseError {
    Field[] fields = {};
    if (variant != "removed")
        fields += variant == "type"
            ? (Field) new IntegerField ("title", "Titre")
            : new TextField (variant == "renamed" ? "summary" : "title", "Titre",
                variant == "length" ? 300 : 200);
    fields += new ForeignKey ("project_id", "Projet", projects, variant == "nullability");
    if (variant != "before") {
        var estimate = variant == "unsupported" ? new IntegerField ("estimate", "Estimation")
            : new IntegerField.optional ("estimate", "Estimation");
        assert (estimate.nullable == (variant != "unsupported"));
        fields += estimate;
    }
    if (variant == "multiple")
        fields += new IntegerField.optional ("cost", "Coût");
    if (variant == "reverse") {
        Field first = fields[0];
        fields[0] = fields[2];
        fields[2] = first;
    }
    return new Model.with_fields ("tasks", "Tâches", fields);
}

private void snapshot (Model projects, Model tags, string variant) throws DatabaseError {
    var tasks = make_tasks (projects, variant);
    var links = new ManyToMany ("task_tags", tasks, variant == "relation" ? projects : tags);
    Model[] models = { projects, tags, tasks };
    if (variant == "added-table")
        models += new Model ("other", "Autre", { new TextField ("name", "Nom") });
    else if (variant == "removed-table")
        models = { projects, tasks };
    else if (variant == "reverse")
        models = { tasks, tags, projects };
    print ("%s", ModelSnapshot.capture (models, variant == "removed-table"
        ? new ManyToMany[0] : new ManyToMany[] { links }));
}

#if GENERATED
private void check_upgrade (Database db, Model tasks, ManyToMany links, bool repeat) throws DatabaseError {
    var rows = tasks.list_related (db, { "project_id.name" }, 10, 0, {}, "id", false);
    assert (rows.length == 2);
    assert (rows[0].get_integer (0) == 1 && rows[0].get (1) == "Maquette"
        && rows[0].get_integer (2) == 1 && rows[0].get (4) == "Refonte");
    assert (rows[1].get_integer (0) == 2 && rows[1].get (1) == "Prototype"
        && rows[1].get_integer (2) == 1 && rows[1].get (4) == "Refonte");
    assert (rows[1].get (3) == null);
    if (repeat)
        assert (rows[0].get_integer (3) == int64.MAX);
    else
        assert (rows[0].get (3) == null);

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
#endif

private void exercise (Model projects, Model tags, string command, string schema) throws Error {
    assert (Regex.match_simple ("^proposals_[0-9a-f]{32}\\z", schema));
    string? dsn = Environment.get_variable ("VR_TEST_POSTGRES");
    var db = dsn == null ? new Database.sqlite ("tasks.sqlite") : new Database.postgres (dsn);
    if (dsn != null) {
        if (command == "cleanup") {
            db.query ("DROP SCHEMA IF EXISTS " + schema + " CASCADE");
            return;
        }
        if (command == "seed")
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
        var links = new ManyToMany ("task_tags", tasks, tags);
        history += migration_5 ();
        db.migrate (history);
        check_upgrade (db, tasks, links, command == "again");
        if (command == "apply") {
            assert (tasks.update (db, 1, { "Maquette", "1", int64.MAX.to_string () }));
            assert (tasks.update (db, 2, { "Prototype", "1", null }));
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
