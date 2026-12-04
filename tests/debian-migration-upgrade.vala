using ValaReborn;

int main (string[] args) {
    try {
        var projects = new Model ("projects", "Projets", { new TextField ("name", "Nom") });
        var tasks_at_creation = new Model.with_fields ("tasks", "Tâches", {
            new TextField ("title", "Titre"),
            new ForeignKey ("project_id", "Projet", projects)
        });
        var tasks = new Model.with_fields ("tasks", "Tâches", {
            new TextField ("title", "Titre"),
            new ForeignKey ("project_id", "Projet", projects),
            new TextField ("status", "Statut", 20)
        });
        tasks.add_index ("tasks_title_idx", { "title" });
        #if CANDIDATE
            tasks.add_unique_index ("tasks_project_title_unique", { "project_id", "title" });
        #endif
        if (args[1] == "snapshot") {
            print ("%s", ModelSnapshot.capture ({ projects, tasks }));
            return 0;
        }

        string? dsn = Environment.get_variable ("VR_DATABASE_URL");
        var db = dsn == null ? new Database.sqlite ("project.sqlite") : new Database.postgres (dsn);
        Migration[] history = { projects.create_table (1), tasks_at_creation.create_table (2),
            new Migration.schema (3, {
                new SchemaOperation.add_required_text_column ("tasks", "status", 20, "À relire"),
                new SchemaOperation.create_index ("tasks", "tasks_title_idx", { "title" })
            }) };
        if (args[1] == "seed") {
            db.migrate (history);
            string project = projects.insert (db, { "Refonte" }).to_string ();
            tasks.insert (db, { "Maquette", project, "Relue" });
            db.query ("INSERT INTO tasks (title, project_id) VALUES ('Maquette', $1)", { project });
            return 0;
        }
        if (args[1] == "before-upgrade") {
            var existing = db.query ("SELECT title, status FROM tasks ORDER BY id");
            assert (existing.length == 2 && existing[0].get (0) == "Maquette" && existing[0].get (1) == "Relue"
                && existing[1].get (0) == "Maquette" && existing[1].get (1) == "À relire");
            assert (db.query ("SELECT version FROM vr_migrations").length == 3);
            return 0;
        }
        if (args[1] == "resolve-duplicate") {
            db.query ("UPDATE tasks SET title = 'Prototype' WHERE id = 2");
            return 0;
        }
        #if REVIEWED
            history += migration_4 ();
            if (args[1] == "conflict") {
                try {
                    db.migrate (history);
                    assert_not_reached ();
                } catch (DatabaseError.CONSTRAINT expected) {}
                return 0;
            }
            if (args[1] == "migrate") {
                db.migrate (history);
                return 0;
            }
            if (args[1] == "verify") {
                var existing = db.query ("SELECT t.title, t.status, p.name FROM tasks t"
                    + " JOIN projects p ON t.project_id = p.id ORDER BY t.id");
                assert (existing.length == 2 && existing[0].get (0) == "Maquette" && existing[0].get (1) == "Relue"
                    && existing[1].get (0) == "Prototype" && existing[1].get (1) == "À relire");
                assert (existing[0].get (2) == "Refonte" && existing[1].get (2) == "Refonte");
                var applied = db.query ("SELECT version FROM vr_migrations ORDER BY version");
                assert (applied.length == 4 && applied[3].get_integer (0) == 4);
                try {
                    db.query ("INSERT INTO tasks (title, project_id) VALUES ('Maquette', 1)");
                    assert_not_reached ();
                } catch (DatabaseError.CONSTRAINT expected) {}
                string other = projects.insert (db, { "Autre projet" }).to_string ();
                db.query ("INSERT INTO tasks (title, project_id) VALUES ('Maquette', $1)", { other });
                var added = db.query ("SELECT status FROM tasks WHERE project_id = $1", { other });
                assert (added.length == 1 && added[0].get (0) == "À relire");
                return 0;
            }
        #endif
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
    }
    return 1;
}
