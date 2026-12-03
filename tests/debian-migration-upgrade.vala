using ValaReborn;

int main (string[] args) {
    try {
        var projects = new Model ("projects", "Projets", { new TextField ("name", "Nom") });
        var old_tasks = new Model.with_fields ("tasks", "Tâches", {
            new TextField ("title", "Titre"),
            new ForeignKey ("project_id", "Projet", projects),
            new TextField.optional ("notes", "Notes", 120)
        });
        #if CANDIDATE
            var releases = new Model ("releases", "Versions", { new TextField ("name", "Nom") });
            var artifacts = new Model.with_fields ("artifacts", "Artefacts", {
                new ForeignKey ("release_id", "Version", releases),
                new ForeignKey ("project_id", "Projet", projects)
            });
            artifacts.add_index ("artifacts_project_idx", { "project_id" });
            var tasks = new Model.with_fields ("tasks", "Tâches", {
                new TextField ("title", "Titre"),
                new ForeignKey ("project_id", "Projet", projects),
                new TextField.optional ("details", "Détails", 120),
                new ForeignKey ("release_id", "Version", releases, true)
            });
            var links = new ManyToMany ("task_artifacts", tasks, artifacts);
        #endif
        if (args[1] == "snapshot") {
            #if CANDIDATE
                print ("%s", ModelSnapshot.capture ({ projects, tasks, releases, artifacts }, { links }));
            #else
                print ("%s", ModelSnapshot.capture ({ projects, old_tasks }));
            #endif
            return 0;
        }

        string? dsn = Environment.get_variable ("VR_DATABASE_URL");
        var db = dsn == null ? new Database.sqlite ("project.sqlite") : new Database.postgres (dsn);
        Migration[] history = { projects.create_table (1), old_tasks.create_table (2) };
        if (args[1] == "seed") {
            db.migrate (history);
            string project = projects.insert (db, { "Refonte" }).to_string ();
            old_tasks.insert (db, { "Maquette", project, "Relue" });
            return 0;
        }
        if (args[1] == "before-upgrade") {
            var existing = db.query ("SELECT notes FROM tasks");
            assert (existing.length == 1 && existing[0].get (0) == "Relue");
            assert (db.query ("SELECT version FROM vr_migrations").length == 2);
            return 0;
        }
        #if REVIEWED
            if (args[1] == "migrate") {
                history += migration_3 ();
                db.migrate (history);
                return 0;
            }
            if (args[1] == "verify") {
                var existing = db.query ("SELECT t.title, t.details, t.release_id, p.name FROM tasks t"
                    + " JOIN projects p ON t.project_id = p.id");
                assert (existing.length == 1 && existing[0].get (0) == "Maquette" && existing[0].get (1) == "Relue"
                    && existing[0].get (2) == null && existing[0].get (3) == "Refonte");
                var applied = db.query ("SELECT version FROM vr_migrations ORDER BY version");
                assert (applied.length == 3 && applied[2].get_integer (0) == 3);
                int64 release = releases.insert (db, { "Première" });
                int64 artifact = artifacts.insert (db, { release.to_string (), "1" });
                links.add (db, 1, artifact);
                assert (links.list (db, 1).length == 1);
                return 0;
            }
        #endif
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
    }
    return 1;
}
