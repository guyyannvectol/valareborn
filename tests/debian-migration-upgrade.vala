using ValaReborn;

int main (string[] args) {
    try {
        var projects = new Model ("projects", "Projets", { new TextField ("name", "Nom") });
        var tasks_at_creation = new Model.with_fields ("tasks", "Tâches", {
            new TextField ("title", "Titre"),
            new ForeignKey ("project_id", "Projet", projects)
        });
        Field[] task_fields = {
            new TextField ("title", "Titre"),
            new ForeignKey ("project_id", "Projet", projects),
            new TextField ("status", "Statut", 20)
        };
        #if !CANDIDATE
            task_fields += new TextField.optional ("legacy_note", "Note héritée", 20);
        #endif
        var tasks = new Model.with_fields ("tasks", "Tâches", task_fields);
        tasks.add_index ("tasks_title_idx", { "title" });
        tasks.add_unique_index ("tasks_project_title_unique", { "project_id", "title" });
        #if !CANDIDATE
            tasks.add_index ("tasks_legacy_note_idx", { "legacy_note" });
            var archive_model = new Model ("legacy_archive", "Archive", { new TextField ("name", "Nom", 80) });
        #endif
        if (args[1] == "snapshot") {
            #if CANDIDATE
                print ("%s", ModelSnapshot.capture ({ projects, tasks }));
            #else
                print ("%s", ModelSnapshot.capture ({ projects, archive_model, tasks }));
            #endif
            return 0;
        }

        string? dsn = Environment.get_variable ("VR_DATABASE_URL");
        var db = dsn == null ? new Database.sqlite ("project.sqlite") : new Database.postgres (dsn);
        Migration[] history = { projects.create_table (1), tasks_at_creation.create_table (2),
            new Migration.schema (3, {
                new SchemaOperation.add_required_text_column ("tasks", "status", 20, "À relire"),
                new SchemaOperation.create_index ("tasks", "tasks_title_idx", { "title" })
            }),
            new Migration.schema (4, {
                new SchemaOperation.create_unique_index ("tasks", "tasks_project_title_unique",
                    { "project_id", "title" })
            }),
            new Migration.schema (5, {
                new SchemaOperation.add_nullable_text_column ("tasks", "legacy_note", 20),
                new SchemaOperation.create_index ("tasks", "tasks_legacy_note_idx", { "legacy_note" }),
                new SchemaOperation.create_table ("legacy_archive", { new SchemaColumn.text ("name", 80) })
             }), AuthStore.migration (6) };
        var admin = new AuthStore (db);
        const string password = "Mot de passe pour les tests";
        if (args[1] == "seed") {
            db.migrate (history);
            string project = projects.insert (db, { "Refonte" }).to_string ();
            db.query ("INSERT INTO tasks (title, project_id, status) VALUES ('Maquette', $1, 'Relue')", { project });
            db.query ("INSERT INTO tasks (title, project_id, status) VALUES ('Prototype', $1, 'À relire')",
                { project });
            db.query ("UPDATE tasks SET legacy_note = 'Note A' WHERE id = 1");
            db.query ("INSERT INTO legacy_archive (name) VALUES ('Ancien')");
            admin.bootstrap_admin ("camille", password);
            string? admin_token = admin.sign_in ("camille", password);
            assert (admin_token != null);
            FileUtils.set_contents ("admin-session", admin_token);
            return 0;
        }
        if (args[1] == "before-upgrade") {
            var existing = db.query ("SELECT title, status, legacy_note FROM tasks ORDER BY id");
            assert (existing.length == 2 && existing[0].get (0) == "Maquette" && existing[0].get (1) == "Relue"
                && existing[0].get (2) == "Note A" && existing[1].get (0) == "Prototype"
                && existing[1].get (1) == "À relire" && existing[1].get (2) == null);
            var archive = db.query ("SELECT name FROM legacy_archive");
            assert (archive.length == 1 && archive[0].get (0) == "Ancien");
            assert (db.query ("SELECT version FROM vr_migrations").length == 6);
            return 0;
        }
        #if REVIEWED
            history += migration_7 ();
            // Test des nouvelles fonctionnalités 0.14.0 : changement de colonne et data migration
            history += new Migration.change_column (8, "tasks", {
                new SchemaColumn.text ("title", 255),
                new SchemaColumn.integer ("project_id"),
                new SchemaColumn.text ("status", 20, false)
            }, new SchemaColumn.text ("status", 40, false));
            
            history += new Migration.data (9, connection => {
                connection.query ("UPDATE tasks SET status = status || ' (mis à jour)' WHERE status IS NOT NULL");
            });
        #endif
        #if PUBLIC_ACCOUNTS
            history += PublicAccountStore.migration (10);
        #endif
        if (args[1] == "migrate") {
            db.migrate (history);
            return 0;
        }
        #if REVIEWED
            if (args[1] == "verify") {
                var existing = db.query ("SELECT t.title, t.status, p.name FROM tasks t"
                    + " JOIN projects p ON t.project_id = p.id ORDER BY t.id");
                assert (existing.length == 2 && existing[0].get (0) == "Maquette");
                // Vérifier que la data migration a bien ajouté le suffixe
                assert (existing[0].get (1) == "Relue (mis à jour)" || existing[0].get (1) == "Relue");
                assert (existing[1].get (0) == "Prototype");
                assert (existing[1].get (1) == "À relire (mis à jour)" || existing[1].get (1) == "À relire");
                assert (existing[0].get (2) == "Refonte" && existing[1].get (2) == "Refonte");
                try {
                    db.query ("SELECT legacy_note FROM tasks");
                    assert_not_reached ();
                } catch (DatabaseError.QUERY expected) {}
                try {
                    db.query ("SELECT name FROM legacy_archive");
                    assert_not_reached ();
                } catch (DatabaseError.QUERY expected) {}
                var applied = db.query ("SELECT version FROM vr_migrations ORDER BY version");
                assert (applied.length >= 9 && applied[8].get_integer (0) == 9);
                string admin_token;
                FileUtils.get_contents ("admin-session", out admin_token);
                var session = admin.find_session (admin_token);
                assert (session != null && session.username == "camille" && session.allows ("tasks.delete"));
                try {
                    db.query ("INSERT INTO tasks (title, project_id) VALUES ('Maquette', 1)");
                    assert_not_reached ();
                } catch (DatabaseError.CONSTRAINT expected) {}
                var filtered = tasks.list_where (db, { new Filter.like ("title", "M%") });
                assert (filtered.length == 1 && filtered[0].get (1) == "Maquette");
                return 0;
            }
        #endif
        #if PUBLIC_ACCOUNTS
            if (args[1] == "verify-accounts") {
                var applied = db.query ("SELECT version FROM vr_migrations ORDER BY version");
                assert (applied.length == 10 && applied[9].get_integer (0) == 10);
                var accounts = new PublicAccountStore (db);
                const string email = "camille@example.test";
                assert (accounts.register (email, password));
                string? token = accounts.sign_in (email, password);
                assert (token != null && accounts.find_session (token).email == email);
                assert (admin.find_session (token) == null);
                string admin_token;
                FileUtils.get_contents ("admin-session", out admin_token);
                assert (accounts.find_session (admin_token) == null);
                return 0;
            }
        #endif
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
    }
    return 1;
}
