using ValaReborn;

private class Html : Component {
    private string content;
    public Html (string content) { this.content = content; }
    public override string render () { return content; }
}

private class Counter : Component {
    private int state;
    public override string? wasm_module { owned get { return "/_vr/counter.wasm"; } }
    public override int browser_state { get { return state; } }
    public override string? save_circuit_state () { return state.to_string (); }
    public override bool restore_circuit_state (string snapshot) { return int.try_parse (snapshot, out state); }

    public override string render () {
        return counter_view ().replace ("{{state}}", state.to_string ());
    }

    public override bool dispatch (int event_id) {
        if (event_id != 1)
            return false;
        state = counter_dispatch (state, event_id);
        return true;
    }
}

private class LocalList : Component {
    private string state;

    public LocalList (string initial = "") {
        assert (initial.validate () && vr_text_validate (initial));
        state = initial;
    }

    public override string? wasm_module { owned get { return "/_vr/local_list.wasm"; } }
    public override string? browser_state_text { owned get { return state; } }

    public override string render () {
        return vr_text_view (state);
    }

    public override bool dispatch_payload (int event_id, string payload) {
        string? next = vr_text_dispatch (state, event_id, payload);
        if (next == null)
            return false;
        state = (owned) next;
        return true;
    }
}

private class Notice : Component {
    public override RenderMode? get_render_mode () { return RenderMode.STATIC; }
    public override string render () {
        return "<h2>SSR statique</h2><p>Ce composant déclare lui-même son mode de rendu.</p>";
    }
}

private class DynamicPackingLine : Component {
    private string article;
    private int quantity;
    public int packed { get; private set; }
    public signal void quantity_changed (int delta);

    public DynamicPackingLine (string article, int quantity, int initial = 0) {
        this.article = article;
        this.quantity = quantity;
        this.packed = initial;
    }

    public void set_quantity (int next_quantity) {
        if (quantity == next_quantity)
            return;
        quantity = next_quantity;
        if (packed > quantity) {
            int delta = quantity - packed;
            packed = quantity;
            quantity_changed (delta);
        }
        request_render ();
    }

    public override string render () {
        string label = Markup.escape_text (article);
        return ("<section><h2>%s</h2><output>%d / %d</output>"
            + "<label>Note <input type=\"text\" aria-label=\"Note %s\"></label>"
            + "<button type=\"button\" data-vr-event=\"1\">Emballer</button>"
            + "<button type=\"button\" data-vr-event=\"2\">Retirer</button></section>")
            .printf (label, packed, quantity, label);
    }

    public override bool dispatch (int event_id) {
        if (event_id == 1) {
            if (packed < quantity) {
                packed++;
                quantity_changed (1);
            }
            return true;
        }
        if (event_id == 2) {
            if (packed > 0) {
                packed--;
                quantity_changed (-1);
            }
            return true;
        }
        return false;
    }
}

private class LineSpec : Object {
    public string key;
    public string article;
    public int quantity;
    public weak DynamicPackingLine? mounted;

    public LineSpec (string key, string article, int quantity) {
        this.key = key;
        this.article = article;
        this.quantity = quantity;
    }
}

private class DynamicPackingOrder : Component {
    private GenericArray<LineSpec> specs = new GenericArray<LineSpec> ();
    private bool inserted;

    public DynamicPackingOrder () {
        specs.add (new LineSpec ("carnets", "Carnets", 3));
        specs.add (new LineSpec ("stylos", "Stylos", 2));
    }

    private void on_line_changed (int delta) {
        request_render ();
    }

    public override string render () {
        int packed = 0;
        int total = 0;
        for (uint i = 0; i < specs.length; i++) {
            total += specs[i].quantity;
            if (specs[i].mounted != null)
                packed += specs[i].mounted.packed;
        }
        string status = total > 0 && packed == total ? "Prête" : "En cours";
        return ("<h1>Lignes dynamiques</h1><output aria-live=\"polite\">%d / %d — %s</output>"
            + "<div><button type=\"button\" data-vr-event=\"1\">Ajouter en tête</button>"
            + "<button type=\"button\" data-vr-event=\"2\">Inverser l’ordre</button>"
            + "<button type=\"button\" data-vr-event=\"3\">Retirer la première</button>"
            + "<button type=\"button\" data-vr-event=\"4\">Augmenter l’objectif</button></div>")
            .printf (packed, total, status);
    }

    public override ValaReborn.Mount[]? get_children () {
        var result = new ValaReborn.Mount[specs.length];
        for (uint i = 0; i < specs.length; i++) {
            var spec = specs[i];
            result[i] = new ValaReborn.Mount.keyed (spec.key, () => {
                var line = new DynamicPackingLine (spec.article, spec.quantity);
                line.quantity_changed.connect (on_line_changed);
                spec.mounted = line;
                return line;
            }, existing => {
                var line = (DynamicPackingLine) existing;
                spec.mounted = line;
                line.set_quantity (spec.quantity);
            });
        }
        return result;
    }

    public override bool dispatch (int event_id) {
        switch (event_id) {
            case 1:
                if (inserted)
                    return true;
                inserted = true;
                specs.insert (0, new LineSpec ("classeurs", "Classeurs", 4));
                return true;
            case 2:
                for (uint i = 0; i < specs.length / 2; i++) {
                    uint j = specs.length - 1 - i;
                    var tmp = specs[i];
                    specs[i] = specs[j];
                    specs[j] = tmp;
                }
                return true;
            case 3:
                if (specs.length > 0)
                    specs.remove_index (0);
                return true;
            case 4:
                for (uint i = 0; i < specs.length; i++) {
                    if (specs[i].key == "stylos") {
                        specs[i].quantity += 2;
                        break;
                    }
                }
                return true;
            default:
                return false;
        }
    }
}

private void add_resource (ValaReborn.Application app, string path, string resource, string type) throws Error {
    app.add_asset (path, type, resources_lookup_data ("/valareborn/" + resource, 0));
}

private ValaReborn.Mount browser_counter (string key, RenderMode? mode = null) {
    var mount = new ValaReborn.Mount (new Counter (), mode);
    mount.dev_state_key = key + ":v1";
    return mount;
}

private ValaReborn.Mount list_section (string title, string key, RenderMode mode,
                                     string initial = "", bool prerender = true) {
    return component_section (title, key, new LocalList (initial), mode, prerender);
}

private ValaReborn.Mount component_section (string title, string key, Component component,
                                           RenderMode mode, bool prerender = true) {
    var mount = new ValaReborn.Mount (component, mode, prerender);
    mount.dev_state_key = key + ":v1";
    return new ValaReborn.Mount (new Html ("<h2>%s</h2>".printf (Markup.escape_text (title))),
        RenderMode.STATIC, null, { mount });
}

// Public demo data, independent of the projects managed by the admin.
private bool? demo_project_active (string? id) {
    switch (id) {
        case "atlas": return true;
        case "boreal": return false;
        default: return null;
    }
}

private bool request_id (HttpRequest request) {
    request.message.get_response_headers ().replace ("X-Request-ID", Uuid.string_random ());
    return true;
}

private void add_project_routes (ValaReborn.Application app, string nav) throws RouteError {
    app.add_page_route ("/demo/projets/{id}/", "Projet de démonstration — ValaReborn", request => {
        var id = request.param ("id");
        bool? active = demo_project_active (id);
        if (active == null)
            return null;
        return new ValaReborn.Mount (new Html (nav + ("<h1>Projet %s</h1><p>État : %s</p>"
            + "<p><a href=\"/api/demo/projets/%s/\" data-vr-full-load>Voir le JSON</a></p>")
            .printf (Markup.escape_text (id), active ? "actif" : "archivé", id)), RenderMode.STATIC);
    }).use (request_id);

    app.add_route ("/api/demo/projets/{id}/", { "GET", "HEAD" }, request => {
        var id = request.param ("id");
        bool? active = demo_project_active (id);
        if (active == null) {
            request.respond (404, "application/json", "{\"error\":\"Projet introuvable\"}");
            return;
        }
        request.respond (200, "application/json",
            "{\"id\":\"%s\",\"active\":%s}".printf (id, active ? "true" : "false"));
    }).use (request_id);
}

private ValaReborn.Application demo (bool development) throws Error {
    var app = new ValaReborn.Application ();
    app.render_mode = RenderMode.INTERACTIVE_SERVER;
    app.pwa = !development;
    add_resource (app, "/_vr/counter.wasm", "counter.wasm", "application/wasm");
    add_resource (app, "/_vr/local_list.wasm", "local_list.wasm", "application/wasm");
    app.add_asset ("/_demo/element.txt", "text/plain; charset=utf-8", new Bytes ("Exemple chargé".data));
    DeclarativeList.register (app);
    PreparationParity.register (app);
    InteractiveForm.register (app);
    app.add_page ("/preparation/", "Préparation de commande — ValaReborn", PackingOrder.create_order);
    app.add_page ("/lignes/", "Lignes dynamiques — ValaReborn", () =>
        new ValaReborn.Mount (new DynamicPackingOrder (), RenderMode.INTERACTIVE_SERVER));
    app.add_page ("/preparation-parite/", "Parité de préparation — ValaReborn", () => new ValaReborn.Mount (
        new Html ("<h1>Parité de préparation</h1><p>Le même composant .vr sur Serveur, WebAssembly et Auto.</p>"),
        RenderMode.STATIC, null, {
            component_section ("Serveur interactif", "parity-server", new PreparationParity (),
                RenderMode.INTERACTIVE_SERVER),
            component_section ("WebAssembly interactif", "parity-wasm", new PreparationParity (),
                RenderMode.INTERACTIVE_WEBASSEMBLY),
            component_section ("Auto interactif", "parity-auto", new PreparationParity (),
                RenderMode.INTERACTIVE_AUTO)
        }));
    if (!development) {
        add_resource (app, "/manifest.webmanifest", "manifest.webmanifest", "application/manifest+json");
        add_resource (app, "/sw.js", "sw.js", "text/javascript; charset=utf-8");
    }
    add_resource (app, "/icon.svg", "icon.svg", "image/svg+xml");

    string nav = "<nav><a href=\"/\">Accueil</a><a href=\"/mix/\">Modes mixtes</a>"
        + "<a href=\"/listes/\">Listes locales</a>"
        + "<a href=\"/liste-declarative/\">Liste déclarative</a>"
        + "<a href=\"/demo/projets/atlas/\">Projet Atlas</a>"
        + "<a href=\"/demo/projets/boreal/\">Projet Boréal</a>"
        + "<a href=\"/demo/formulaire/\" data-vr-full-load>Formulaire</a>"
        + "<a href=\"/offline/\" data-vr-full-load>Hors ligne</a>"
        + "<a href=\"/a-propos/\" data-vr-full-load>À propos</a>";
    nav += "<a href=\"/admin/\" data-vr-full-load>Admin : tâches</a>"
        + "<a href=\"/admin/projects/\" data-vr-full-load>Admin : projets</a>"
        + "<a href=\"/admin/tags/\" data-vr-full-load>Admin : étiquettes</a></nav>";
    add_project_routes (app, nav);
    add_form_demo (app);
    app.add_page ("/", "ValaReborn", () => new ValaReborn.Mount (
        new Html (nav + "<h1>ValaReborn</h1><p>Le compteur hérite du mode global : serveur interactif.</p>"),
        null, null, { new ValaReborn.Mount (new Counter ()) }));
    app.add_page ("/mix/", "Modes de rendu — ValaReborn", () => new ValaReborn.Mount (
        new Html (nav + "<h1>Modes mixtes</h1><p>Les quatre modes sur une même page.</p>"), RenderMode.STATIC,
        null, {
            new ValaReborn.Mount (new Notice ()),
            section ("Serveur interactif", RenderMode.INTERACTIVE_SERVER),
            section ("WebAssembly interactif", RenderMode.INTERACTIVE_WEBASSEMBLY),
            section ("Auto interactif", RenderMode.INTERACTIVE_AUTO)
        }));
    app.add_page ("/auto/", "Auto — ValaReborn", () => browser_counter ("auto"), RenderMode.INTERACTIVE_AUTO);
    app.add_page ("/listes/", "Listes locales — ValaReborn", () => new ValaReborn.Mount (
        new Html (nav + "<h1>Listes locales</h1><p>La même liste Vala sur les deux hôtes.</p>"),
        RenderMode.STATIC, null, {
            list_section ("Serveur interactif", "list-server", RenderMode.INTERACTIVE_SERVER),
            list_section ("WebAssembly interactif", "list-wasm", RenderMode.INTERACTIVE_WEBASSEMBLY),
            list_section ("Auto interactif", "list-auto", RenderMode.INTERACTIVE_AUTO)
        }));
    app.add_page ("/liste-declarative/", "Liste déclarative — ValaReborn", () => new ValaReborn.Mount (
        new Html (nav + "<h1>Liste déclarative</h1><p>Le même composant .vr dans trois modes de rendu.</p>"),
        RenderMode.STATIC, null, {
            component_section ("Serveur interactif", "declarative-server", new DeclarativeList (),
                RenderMode.INTERACTIVE_SERVER),
            component_section ("WebAssembly interactif", "declarative-wasm", new DeclarativeList (),
                RenderMode.INTERACTIVE_WEBASSEMBLY),
            component_section ("Deuxième instance WebAssembly", "declarative-wasm-2", new DeclarativeList (),
                RenderMode.INTERACTIVE_WEBASSEMBLY),
            component_section ("Auto interactif", "declarative-auto", new DeclarativeList (),
                RenderMode.INTERACTIVE_AUTO)
        }));
    app.add_page ("/sans-prerendu/", "Sans prérendu — ValaReborn", () =>
        new ValaReborn.Mount (new Counter (), RenderMode.INTERACTIVE_SERVER, false));
    app.add_resumable_page ("/reprise/", "Compteur avec reprise — ValaReborn", () =>
        new ValaReborn.Mount (new Counter (), RenderMode.INTERACTIVE_SERVER));
    app.add_page ("/a-propos/", "À propos — ValaReborn", () => new ValaReborn.Mount (
        new Html ("<h1>À propos</h1><p>Cette page est exportable en HTML statique.</p>"
            + "<p><a href=\"/offline/\">Démonstration hors ligne</a></p>")), RenderMode.STATIC, true);
    app.add_page ("/offline/", "Composants hors ligne — ValaReborn", () => new ValaReborn.Mount (
        new Html ("<h1>Composants hors ligne</h1><p>Le même code Vala tourne dans WebAssembly.</p>"
            + "<p><a href=\"/a-propos/\">À propos</a></p>"),
        null, null, {
            browser_counter ("offline", RenderMode.INTERACTIVE_WEBASSEMBLY),
            list_section ("Première liste", "offline-list-1", RenderMode.INTERACTIVE_WEBASSEMBLY),
            list_section ("Deuxième liste", "offline-list-2", RenderMode.INTERACTIVE_WEBASSEMBLY,
                "0Déjà : 東京 🌱\n", false)
        }),
        RenderMode.STATIC, true);
    return app;
}

private ValaReborn.Mount section (string title, RenderMode mode) {
    // Sibling components can choose different modes under a static parent.
    return new ValaReborn.Mount (new Html ("<h2>%s</h2>".printf (Markup.escape_text (title))),
        null, null, { browser_counter (mode.to_string (), mode) });
}

private void dev_file (ValaReborn.Application app, string path, string file, string type) {
    app.add_handler (path, (server, message, request_path, query) => {
        if (request_path != path) {
            message.set_status (404, null);
            return;
        }
        if (message.get_method () != "GET" && message.get_method () != "HEAD") {
            message.get_response_headers ().replace ("Allow", "GET, HEAD");
            message.set_status (405, null);
            return;
        }
        message.get_response_headers ().replace ("Cache-Control", "no-store");
        message.get_response_headers ().replace ("X-Content-Type-Options", "nosniff");
        try {
            uint8[] data;
            FileUtils.get_data (file, out data);
            message.set_response (type, Soup.MemoryUse.COPY, data);
            message.set_status (200, null);
        } catch (FileError error) {
            message.set_status (503, null);
        }
    });
}

private Database open_database () throws DatabaseError {
    string? connection = Environment.get_variable ("VR_DATABASE_URL");
    return connection == null || connection == ""
        ? new Database.sqlite (Environment.get_variable ("VR_SQLITE") ?? "valareborn.db")
        : new Database.postgres (connection);
}

private void migrate_database (Database database) throws DatabaseError {
    // Keep published migrations independent from later edits to the models.
    database.migrate ({
        new Migration (1,
            { "CREATE TABLE tasks (id INTEGER PRIMARY KEY, title TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200))" },
            { "CREATE TABLE tasks (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, "
                + "title TEXT NOT NULL CHECK (length(title) BETWEEN 1 AND 200))" }),
        new Migration (2,
            { "CREATE TABLE projects (id INTEGER PRIMARY KEY, name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200))" },
            { "CREATE TABLE projects (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, "
                + "name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200))" }),
        new Migration (3, {
            "ALTER TABLE tasks ADD COLUMN done SMALLINT NOT NULL DEFAULT 0 CHECK (done IN (0, 1))",
            "ALTER TABLE tasks ADD COLUMN project_id BIGINT REFERENCES projects (id) ON DELETE RESTRICT",
            "CREATE INDEX tasks_project_id_idx ON tasks (project_id)"
        }),
        AuthStore.migration (4),
        new Migration (5,
            { "CREATE TABLE tags (id INTEGER PRIMARY KEY, name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200))" },
            { "CREATE TABLE tags (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, "
                + "name TEXT NOT NULL CHECK (length(name) BETWEEN 1 AND 200))" }),
        new Migration (6, {
            "CREATE TABLE task_tags (source_id BIGINT NOT NULL REFERENCES tasks (id) ON DELETE CASCADE,"
                + " target_id BIGINT NOT NULL REFERENCES tags (id) ON DELETE CASCADE,"
                + " PRIMARY KEY (source_id, target_id))",
            "CREATE INDEX task_tags_target_idx ON task_tags (target_id)"
        }),
        new Migration.schema (7, {
            new SchemaOperation.add_nullable_column ("tasks", "notes", SchemaColumnType.TEXT),
            new SchemaOperation.rename_column ("projects", "name", "title"),
            new SchemaOperation.create_index ("projects", "projects_title_idx", { "title" })
        }),
        AdminAudit.migration (8)
    });
}

private void admin (ValaReborn.Application app) throws Error {
    var database = open_database ();
    int workers = 0, queue_capacity = 0;
    if (!int.try_parse (Environment.get_variable ("VR_DB_WORKERS") ?? DatabaseExecutor.DEFAULT_WORKERS.to_string (),
                        out workers)
        || !int.try_parse (Environment.get_variable ("VR_DB_QUEUE")
                           ?? DatabaseExecutor.DEFAULT_QUEUE_CAPACITY.to_string (), out queue_capacity))
        throw new IOError.INVALID_ARGUMENT ("VR_DB_WORKERS ou VR_DB_QUEUE invalide");
    var executor = new DatabaseExecutor (workers, queue_capacity);
    migrate_database (database);
    var auth = new AdminAuth.with_executor (app, new AuthStore (database), "/admin/", executor);
    var projects = new Model ("projects", "Projets", { new TextField ("title", "Nom") });
    var tasks = new Model.with_fields ("tasks", "Tâches", {
        new TextField ("title", "Titre"),
        new BooleanField ("done", "Terminée"),
        new ForeignKey ("project_id", "Projet", projects, true)
    });
    var tags = new Model ("tags", "Étiquettes", { new TextField ("name", "Nom") });
    var task_tags = new ManyToMany ("task_tags", tasks, tags);
    mount_admin_with_relation (app, "/admin/", database, task_tags, "Étiquettes", auth);
    mount_admin (app, "/admin/projects/", database, projects, auth);
    mount_admin (app, "/admin/tags/", database, tags, auth);
    mount_admin_with_policy (app, "/admin/etiquette-personnelle/", database, tags, auth,
        new AdminModelPolicy ((session, action) => {
            return new Filter[] { new Filter ("name", session.username) };
        }, true));

    // Shared authorization policy across admin bulk actions and HTTP API routes.
    var shared_policy = new AccessPolicy ();
    shared_policy.allow_scope ("tasks", (principal, resource, action) => {
        if (principal.kind != PrincipalKind.ADMIN || principal.admin_session == null)
            return null;
        if (!principal.allows_permission ("tasks." + action))
            return null;
        if (principal.allows_permission ("tasks.all"))
            return new Filter[0];
        return new Filter[] { new Filter ("project_id.title", principal.identifier) };
    });
    var tasks_policy = shared_policy.for_admin (tasks, true);
    tasks_policy.add_bulk_action (new AdminBulkAction ("mark_done", "Marquer comme terminées", "update",
        (db, model, id, session) => {
            return db.query ("UPDATE tasks SET done = 1 WHERE id = $1 AND done = 0 RETURNING id",
                { id.to_string () }).length == 1;
        }));
    tasks_policy.add_bulk_action (new AdminBulkAction.delete ());
    mount_admin_with_policy (app, "/admin/taches-politique/", database, tasks, auth, tasks_policy);

    app.add_route ("/api/politique/taches/", { "GET" }, request => {
        try {
            Filter[]? scope = shared_policy.scope_for (request.principal, "tasks", "view");
            if (scope == null) {
                request.respond (403, "application/json", "{\"error\":\"Accès refusé\"}");
                return;
            }
            var rows = tasks.query ().where (scope).order ("id", false).list (database);
            var json = new StringBuilder ("[");
            for (uint i = 0; i < rows.length; i++) {
                if (i != 0)
                    json.append_c (',');
                json.append_printf ("{\"id\":%s,\"done\":%s}", rows[i].get (0),
                    rows[i].get_boolean (2) == true ? "true" : "false");
            }
            json.append_c (']');
            request.respond (200, "application/json", json.str);
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => {
        try {
            string? token = AdminAuth.session_token (request.message);
            if (token == null) {
                string? auth_header = request.message.get_request_headers ().get_one ("Authorization");
                if (auth_header != null && auth_header.has_prefix ("Bearer "))
                    token = auth_header.substring ("Bearer ".length);
            }
            var session = new AuthStore (database).find_session (token);
            return session == null ? null : new AccessPrincipal.from_admin (session);
        } catch (DatabaseError error) {
            return null;
        }
    }, "tasks", "view"));
    app.add_route ("/api/politique/taches/{id}/", { "GET" }, request => {
        try {
            int64 task_id;
            if (!int64.try_parse (request.param ("id") ?? "", out task_id) || task_id <= 0) {
                request.respond (400, "application/json", "{\"error\":\"Identifiant invalide\"}");
                return;
            }
            if (!shared_policy.can_access_record (database, request.principal, tasks, "view", task_id)) {
                request.respond (403, "application/json", "{\"error\":\"Accès refusé\"}");
                return;
            }
            var row = tasks.query ().filter (new Filter ("id", task_id.to_string ())).first (database);
            if (row == null) {
                request.respond (404, "application/json", "{\"error\":\"Introuvable\"}");
                return;
            }
            request.respond (200, "application/json",
                "{\"id\":%s,\"done\":%s}".printf (row.get (0), row.get_boolean (2) == true ? "true" : "false"));
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => {
        try {
            string? token = AdminAuth.session_token (request.message);
            if (token == null) {
                string? auth_header = request.message.get_request_headers ().get_one ("Authorization");
                if (auth_header != null && auth_header.has_prefix ("Bearer "))
                    token = auth_header.substring ("Bearer ".length);
            }
            var session = new AuthStore (database).find_session (token);
            return session == null ? null : new AccessPrincipal.from_admin (session);
        } catch (DatabaseError error) {
            return null;
        }
    }, "tasks", "view", "id"));

    if (Environment.get_variable ("VR_DB_METRICS") == "1") {
        app.add_route ("/_demo/db-metrics", { "GET" }, request => {
            request.respond (200, "text/plain; version=0.0.4; charset=utf-8", executor.format_metrics ());
        });
    }
}

private string read_account_password () throws IOError {
    if (Posix.isatty (stdin.fileno ()))
        throw new IOError.INVALID_ARGUMENT ("Fournir le mot de passe sur l’entrée standard (voir le README).");
    var password = new StringBuilder ();
    int byte_read;
    while ((byte_read = stdin.getc ()) != FileStream.EOF && byte_read != '\n') {
        if (byte_read == 0 || password.len >= 1024)
            throw new IOError.INVALID_ARGUMENT ("Mot de passe invalide");
        password.append_c ((char) byte_read);
    }
    if (stdin.error () != 0)
        throw new IOError.FAILED ("Impossible de lire le mot de passe");
    return password.str;
}

private int account_command (string[] args) throws Error {
    string command = args.length >= 3 ? args[2] : "";
    bool create = args.length == 4 && (command == "bootstrap" || command == "create");
    bool permission = args.length == 5 && (command == "grant" || command == "revoke");
    if (!create && !permission) {
        stderr.printf ("Usage : %s account [bootstrap | create] IDENTIFIANT < MOT_DE_PASSE\n"
            + "        %s account [grant | revoke] IDENTIFIANT PERMISSION\n", args[0], args[0]);
        return 2;
    }
    var database = open_database ();
    migrate_database (database);
    var store = new AuthStore (database);
    if (create) {
        string password = read_account_password ();
        if (command == "bootstrap")
            store.bootstrap_admin (args[3], password);
        else
            store.create_account (args[3], password);
        stdout.printf ("Compte créé : %s\n", args[3]);
    } else {
        store.set_permission (args[3], args[4], command == "grant");
        stdout.printf ("Permissions mises à jour pour %s.\n", args[3]);
    }
    return 0;
}

public int main (string[] args) {
    try {
        if (args.length == 2 && args[1] == "dev") {
            string executable = FileUtils.read_link ("/proc/self/exe");
            string script = Path.build_filename (Path.get_dirname (executable), "valareborn-dev.py");
            if (!FileUtils.test (script, FileTest.IS_REGULAR))
                throw new IOError.NOT_FOUND ("Lancer dev avec l’exécutable du dossier de build Meson.");
            Posix.execvp ("python3", { "python3", script });
            throw new IOError.FAILED ("Impossible de lancer python3 : %s", strerror (Posix.errno));
        }
        if (args.length == 2 && args[1] == "migrate") {
            migrate_database (open_database ());
            stdout.printf ("Base de données à jour.\n");
            return 0;
        }
        if (args.length >= 2 && args[1] == "account")
            return account_command (args);
        bool development = args.length == 4 && args[1] == "dev-worker";
        var app = demo (development);
        if (args.length == 3 && args[1] == "export") {
            app.export_static (args[2]);
            return 0;
        }
        if (!development && (args.length > 2 || (args.length == 2 && args[1] != "serve"))) {
            stderr.printf ("Usage : %s [serve | dev | migrate | export DOSSIER | account …]\n", args[0]);
            return 2;
        }
        Development? dev = null;
        if (development) {
            dev = new Development (app, args[2], args[3]);
            dev_file (app, "/_vr/style.css", Path.build_filename (args[2], "style.css"), "text/css; charset=utf-8");
        }
        int port;
        if (!int.try_parse (Environment.get_variable ("PORT") ?? "8080", out port) || port < 1 || port > 65535)
            throw new IOError.INVALID_ARGUMENT ("PORT invalide");
        if (!development)
            app.set_circuit_instance (Environment.get_variable ("VR_INSTANCE_ID"));
        admin (app);
        string? redis_host = Environment.get_variable ("VR_REDIS_HOST");
        int redis_port;
        if (!int.try_parse (Environment.get_variable ("VR_REDIS_PORT") ?? "6379", out redis_port)
            || redis_port < 1 || redis_port > 65535)
            throw new IOError.INVALID_ARGUMENT ("VR_REDIS_PORT invalide");
        var redis = redis_host == null || redis_host == "" ? null : new RedisClient (redis_host, (uint16) redis_port);
        if (redis != null && !development)
            app.enable_circuit_recovery (redis, "valareborn-demo-v1");
        app.add_channel ("/ws/annonces", new ChannelGroup ("annonces", redis));
        app.listen ((uint) port, !development && Environment.get_variable ("VR_BIND_ALL") == "1",
            development ? null : Environment.get_variable ("VR_ORIGIN"));
        if (dev != null)
            dev.await_publication ();
        stdout.printf ("ValaReborn : http://localhost:%d\n", port);
        new MainLoop ().run ();
        return 0;
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
}
