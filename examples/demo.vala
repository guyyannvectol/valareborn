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

private LogLevel parse_log_level (string? raw) {
    switch ((raw ?? "info").down ()) {
        case "debug": return LogLevel.DEBUG;
        case "warn":
        case "warning": return LogLevel.WARN;
        case "error": return LogLevel.ERROR;
        default: return LogLevel.INFO;
    }
}

private StructuredLogger? create_demo_logger () throws IOError {
    LogLevel level = parse_log_level (Environment.get_variable ("VR_LOG_LEVEL"));
    string? path = Environment.get_variable ("VR_LOG_FILE");
    if (path != null && path != "")
        return new StructuredLogger.to_file (path, level);
    if (Environment.get_variable ("VR_LOG_JSON") == "1")
        return new StructuredLogger (level);
    return null;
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
    }).use (Observability.correlation_middleware ());

    app.add_route ("/api/demo/projets/{id}/", { "GET", "HEAD" }, request => {
        var id = request.param ("id");
        bool? active = demo_project_active (id);
        if (active == null) {
            request.respond (404, "application/json", "{\"error\":\"Projet introuvable\"}");
            return;
        }
        request.respond (200, "application/json",
            "{\"id\":\"%s\",\"active\":%s}".printf (id, active ? "true" : "false"));
    }).use (Observability.correlation_middleware ());
}

private string json_quote (string value) {
    var out_buf = new StringBuilder ("\"");
    for (int i = 0; i < value.length; i++) {
        char c = value[i];
        switch (c) {
            case '"': out_buf.append ("\\\""); break;
            case '\\': out_buf.append ("\\\\"); break;
            case '\n': out_buf.append ("\\n"); break;
            case '\r': out_buf.append ("\\r"); break;
            case '\t': out_buf.append ("\\t"); break;
            default: out_buf.append_c (c); break;
        }
    }
    out_buf.append_c ('"');
    return out_buf.str;
}

private MessageCatalog build_demo_catalog () throws I18nError {
    var catalog = new MessageCatalog ("fr");
    catalog.load_json ("fr", """{
        "title": "Suivi multilingue",
        "greeting": "Bonjour {name}",
        "total": "Montant : {amount} €",
        "updated": "Mise à jour : {date}",
        "add": "Ajouter",
        "reset": "Réinitialiser",
        "items": {
            "one": "{count} article",
            "other": "{count} articles"
        }
    }""");
    catalog.load_json ("en", """{
        "title": "Multilingual tracker",
        "greeting": "Hello {name}",
        "total": "Amount: {amount} EUR",
        "updated": "Updated: {date}",
        "add": "Add",
        "reset": "Reset",
        "items": {
            "one": "{count} item",
            "other": "{count} items"
        }
    }""");
    return catalog;
}

private void add_i18n_routes (ValaReborn.Application app) throws Error {
    var catalog = build_demo_catalog ();
    unowned ValaReborn.Application application = app;
    app.add_route ("/i18n/", { "GET", "HEAD" }, request => {
        var tr = catalog.for_request (request);
        int64 count = 0;
        string? raw_count = request.query_param ("count");
        if (raw_count != null)
            int64.try_parse (raw_count, out count);
        if (count < 0)
            count = 0;
        string name = request.query_param ("name") ?? "Atelier";
        application.respond_page (request.message, tr.t ("title") + " — ValaReborn",
            new ValaReborn.Mount (new LocalizedNotice (catalog, tr.locale, name, count),
                RenderMode.INTERACTIVE_SERVER),
            RenderMode.INTERACTIVE_SERVER, 200, tr.locale);
    }).use (I18n.locale_middleware (catalog));

    app.add_route ("/api/i18n/resume/", { "GET" }, request => {
        var tr = catalog.for_request (request);
        int64 count = 0;
        string? raw_count = request.query_param ("count");
        if (raw_count != null)
            int64.try_parse (raw_count, out count);
        var dt = new DateTime.utc (2026, 12, 26, 14, 30, 0);
        string body = "{\"locale\":%s,\"items\":%s,\"formatted_count\":%s,\"formatted_date\":%s}".printf (
            json_quote (tr.locale),
            json_quote (tr.n ("items", count)),
            json_quote (tr.format_integer (count)),
            json_quote (tr.format_date (dt)));
        request.respond (200, "application/json; charset=utf-8", body);
    }).use (I18n.locale_middleware (catalog));
}

private ValaReborn.Application demo (bool development) throws Error {
    var app = new ValaReborn.Application ();
    var proxies = TrustedProxies.parse (Environment.get_variable ("VR_TRUSTED_PROXIES"));
    if (proxies != null) {
        app.trusted_proxies = proxies;
        app.security_headers = new SecurityHeaders ();
        app.security_headers.trusted_proxies = proxies;
    }
    app.render_mode = RenderMode.INTERACTIVE_SERVER;
    app.pwa = !development;
    add_resource (app, "/_vr/counter.wasm", "counter.wasm", "application/wasm");
    add_resource (app, "/_vr/local_list.wasm", "local_list.wasm", "application/wasm");
    app.add_asset ("/_demo/element.txt", "text/plain; charset=utf-8", new Bytes ("Exemple chargé".data));
    DeclarativeList.register (app);
    PreparationParity.register (app);
    FilteredListParity.register (app);
    InteractiveForm.register (app);
    app.add_page ("/preparation/", "Préparation de commande — ValaReborn", () =>
        new PackingOrder (0, 0, "Commande 1042").mount_order ());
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
    app.add_page ("/liste-parite/", "Parité liste filtrée — ValaReborn", () => new ValaReborn.Mount (
        new Html ("<h1>Parité liste filtrée</h1><p>Combinaison @state + champs scalaires sur Serveur, WebAssembly et Auto.</p>"),
        RenderMode.STATIC, null, {
            component_section ("Serveur interactif", "list-parity-server", new FilteredListParity (),
                RenderMode.INTERACTIVE_SERVER),
            component_section ("WebAssembly interactif", "list-parity-wasm", new FilteredListParity (),
                RenderMode.INTERACTIVE_WEBASSEMBLY),
            component_section ("Auto interactif", "list-parity-auto", new FilteredListParity (),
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
    add_i18n_routes (app);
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

private FullTextIndex create_tasks_search_index (Model tasks) throws DatabaseError {
    return new FullTextIndex (tasks, "tasks_fts", { "title" });
}

private void migrate_database (Database database) throws DatabaseError {
    var tasks_for_index = new Model ("tasks", "Tâches", { new TextField ("title", "Titre") });
    var tasks_fts = create_tasks_search_index (tasks_for_index);
    // Keep published migrations independent from later edits to the models.
    Migration[] changes = {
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
        new Migration (8,
            { "CREATE TABLE vr_admin_audit (id INTEGER PRIMARY KEY, actor TEXT NOT NULL, model TEXT NOT NULL, "
                + "action TEXT NOT NULL, record_id BIGINT NOT NULL, occurred_at BIGINT NOT NULL)" },
            { "CREATE TABLE vr_admin_audit (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, actor TEXT NOT NULL, "
                + "model TEXT NOT NULL, action TEXT NOT NULL, record_id BIGINT NOT NULL, occurred_at BIGINT NOT NULL)" }),
        JobQueue.migration (9),
        MediaStore.migration (10),
        AdminAudit.correlation_migration (11),
        tasks_fts.migration (12)
    };
    string mode = Environment.get_variable ("VR_ADMIN_GROUPS") ?? "0";
    if (mode == "1" || mode == "schema")
        changes += AdminGroups.migration (13).depends_on ({ 4, 8, 11 });
    else if (mode != "0")
        throw new DatabaseError.INVALID_VALUE ("VR_ADMIN_GROUPS : 0, schema ou 1");
    database.migrate (changes);
}

private AuthStore demo_auth (Database database) {
    return Environment.get_variable ("VR_ADMIN_GROUPS") == "1"
        ? new AuthStore.with_groups (database) : new AuthStore (database);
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
    executor.logger = app.logger;
    migrate_database (database);
    var store = demo_auth (database);
    var auth = new AdminAuth.with_executor (app, store, "/admin/",
        Environment.get_variable ("VR_ADMIN_SYNC") == "1" ? null : executor);
    if (Environment.get_variable ("VR_ADMIN_GROUPS") == "1")
        mount_admin_groups (app, "/admin/groups/", auth);
    var projects = new Model ("projects", "Projets", { new TextField ("title", "Nom") });
    var tasks = new Model.with_fields ("tasks", "Tâches", {
        new TextField ("title", "Titre"),
        new BooleanField ("done", "Terminée"),
        new ForeignKey ("project_id", "Projet", projects, true)
    });
    var tags = new Model ("tags", "Étiquettes", { new TextField ("name", "Nom") });
    var task_tags = new ManyToMany ("task_tags", tasks, tags);
    mount_admin (app, "/admin/projects/", database, projects, auth);
    mount_admin (app, "/admin/tags/", database, tags, auth);
    mount_admin_with_policy (app, "/admin/etiquette-personnelle/", database, tags, auth,
        new AdminModelPolicy ((session, action) => {
            return new Filter[] { new Filter ("name", session.username) };
        }, true));

    // Shared authorization policy across admin bulk actions, HTTP API routes, jobs and media.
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
    shared_policy.allow_scope (MediaStore.RESOURCE_NAME, (principal, resource, action) => {
        if (principal.kind != PrincipalKind.ADMIN || principal.admin_session == null)
            return null;
        if (!principal.allows_permission ("media." + action))
            return null;
        if (principal.allows_permission ("media.all"))
            return new Filter[0];
        return new Filter[] {
            new Filter ("scope", "receipts"),
            new Filter ("owner_identifier", principal.identifier)
        };
    });
    var tasks_policy = shared_policy.for_admin (tasks, true);
    tasks_policy.enable_csv_export ();
    tasks_policy.enable_search (create_tasks_search_index (tasks));
    tasks_policy.add_bulk_action (new AdminBulkAction ("mark_done", "Marquer comme terminées", "update",
        (db, model, id, session) => {
            return db.query ("UPDATE tasks SET done = 1 WHERE id = $1 AND done = 0 RETURNING id",
                { id.to_string () }).length == 1;
        }));
    tasks_policy.add_bulk_action (new AdminBulkAction.delete ());
    // Both task entry points must enforce the same project boundary in the team demo.
    if (Environment.get_variable ("VR_ADMIN_GROUPS") == "1")
        mount_admin_with_relation_and_policy (app, "/admin/", database, task_tags, "Étiquettes", auth, tasks_policy);
    else
        mount_admin_with_relation (app, "/admin/", database, task_tags, "Étiquettes", auth);
    mount_admin_with_policy (app, "/admin/taches-politique/", database, tasks, auth, tasks_policy);
    mount_admin_audit (app, "/admin/audit/", database, auth, "vr_admin_audit.view", true);
    mount_admin_sessions (app, "/admin/sessions/", database, auth, true);

    PrincipalResolver resolve_admin_principal = request => {
        try {
            string? token = AdminAuth.session_token (request.message);
            if (token == null) {
                string? auth_header = request.message.get_request_headers ().get_one ("Authorization");
                if (auth_header != null && auth_header.has_prefix ("Bearer "))
                    token = auth_header.substring ("Bearer ".length);
            }
            var session = store.find_session (token);
            return session == null ? null : new AccessPrincipal.from_admin (session);
        } catch (DatabaseError error) {
            return null;
        }
    };

    string worker_name = Environment.get_variable ("VR_WORKER_ID")
        ?? Environment.get_variable ("VR_INSTANCE_ID") ?? "demo-worker";
    if (worker_name == "")
        worker_name = "demo-worker";
    var job_queue = new JobQueue (worker_name);
    job_queue.logger = app.logger;
    job_queue.register ("confirm_task", (conn, job) => {
        string[] parts = job.payload.split (":", 2);
        int64 task_id = 0;
        if (parts.length != 2 || !int64.try_parse (parts[0], out task_id) || task_id <= 0)
            throw new JobError.INVALID_VALUE ("Charge utile de confirmation invalide");
        string note = "Confirmation envoyée à " + parts[1];
        conn.query ("UPDATE tasks SET notes = $1 WHERE id = $2", { note, task_id.to_string () });
    });
    string? poll_env = Environment.get_variable ("VR_JOB_POLL_MS");
    int poll_ms = 0;
    if (poll_env != null && poll_env != "" && int.try_parse (poll_env, out poll_ms) && poll_ms >= 10)
        job_queue.start (database, executor, (uint) poll_ms);

    string? media_dir = Environment.get_variable ("VR_MEDIA_DIR");
    if (media_dir == null || media_dir == "") {
        string sqlite_path = Environment.get_variable ("VR_SQLITE") ?? "valareborn.db";
        media_dir = Path.build_filename (Path.get_dirname (sqlite_path), "valareborn-media");
    }
    var media_store = new MediaStore (new LocalMediaBackend (media_dir), 2 * 1024 * 1024);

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
    }).use (shared_policy.guard_route (request => resolve_admin_principal (request), "tasks", "view"));
    // Include notes in the scoped read. A second unfiltered lookup could
    // otherwise observe a task reassigned to another project.
    var task_details = new Model.with_fields ("tasks", "Tâches", {
        new TextField ("title", "Titre"), new BooleanField ("done", "Terminée"),
        new ForeignKey ("project_id", "Projet", projects, true), new TextField.optional ("notes", "Notes")
    });
    app.add_route ("/api/politique/taches/{id}/", { "GET" }, request => {
        try {
            int64 task_id;
            if (!int64.try_parse (request.param ("id") ?? "", out task_id) || task_id <= 0) {
                request.respond (400, "application/json", "{\"error\":\"Identifiant invalide\"}");
                return;
            }
            var scope = shared_policy.scope_for (request.principal, "tasks", "view");
            var row = scope == null ? null : task_details.query ().where (scope)
                .filter (new Filter ("id", task_id.to_string ())).first (database);
            if (row == null) {
                request.respond (403, "application/json", "{\"error\":\"Accès refusé\"}");
                return;
            }
            string? note = row.get (4);
            string body = "{\"id\":%" + int64.FORMAT + ",\"done\":%s,\"notes\":%s}";
            request.respond (200, "application/json; charset=utf-8", body.printf (
                task_id, row.get_boolean (2) == true ? "true" : "false",
                note == null ? "null" : json_quote (note)));
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => resolve_admin_principal (request), "tasks", "view", "id"));

    app.add_route ("/api/politique/taches/{id}/confirmer/", { "POST" }, request => {
        try {
            int64 task_id;
            if (!int64.try_parse (request.param ("id") ?? "", out task_id) || task_id <= 0) {
                request.respond (400, "application/json", "{\"error\":\"Identifiant invalide\"}");
                return;
            }
            string key = "confirm-task-" + task_id.to_string ();
            int64? job_id = null;
            bool authorized = false;
            database.transaction (conn => {
                if ((Environment.get_variable ("VR_DATABASE_URL") ?? "") != "")
                    conn.query ("SELECT id FROM tasks WHERE id=$1 FOR UPDATE", { task_id.to_string () });
                authorized = shared_policy.can_access_record (conn, request.principal, tasks, "update", task_id);
                if (!authorized)
                    return;
                conn.query ("UPDATE tasks SET done = 1 WHERE id = $1", { task_id.to_string () });
                try {
                    job_id = JobQueue.enqueue (conn, "confirm_task",
                        "%s:%s".printf (task_id.to_string (), request.principal.identifier),
                        new JobOptions (key, 3));
                } catch (JobError error) {
                    throw new DatabaseError.INVALID_VALUE (error.message);
                }
            });
            if (!authorized) {
                request.respond (403, "application/json", "{\"error\":\"Accès refusé\"}");
                return;
            }
            bool deduplicated = job_id == null;
            int64 resolved_id = job_id ?? (JobQueue.find_by_key (database, "confirm_task", key)?.id ?? 0);
            string job_json = "{\"job_id\":%" + int64.FORMAT + ",\"deduplicated\":%s}";
            request.respond (deduplicated ? 200 : 201, "application/json",
                job_json.printf (resolved_id, deduplicated ? "true" : "false"));
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => resolve_admin_principal (request), "tasks", "update", "id"));

    app.add_route ("/api/politique/jobs/drain/", { "POST" }, request => {
        try {
            int processed = job_queue.drain (database);
            request.respond (200, "application/json", "{\"processed\":%d}".printf (processed));
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => resolve_admin_principal (request), "tasks", "update"));

    app.add_route ("/api/politique/jobs/", { "GET" }, request => {
        try {
            string? cid = request.query_param ("correlation_id");
            var jobs = cid != null && cid != ""
                ? JobQueue.find_by_correlation (database, cid, 100)
                : JobQueue.list (database, null, null, 100, 0);
            var json = new StringBuilder ("[");
            for (uint i = 0; i < jobs.length; i++) {
                if (i != 0)
                    json.append_c (',');
                var item = jobs[i];
                json.append_printf (
                    "{\"id\":%" + int64.FORMAT + ",\"kind\":%s,\"status\":%s,\"correlation_id\":%s}",
                    item.id, json_quote (item.kind), json_quote (item.status.to_sql ()),
                    item.correlation_id == null ? "null" : json_quote (item.correlation_id));
            }
            json.append_c (']');
            request.respond (200, "application/json; charset=utf-8", json.str);
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => resolve_admin_principal (request), "tasks", "view"));

    shared_policy.allow ("vr_admin_audit", "view", (principal, resource, action, id) =>
        principal.kind == PrincipalKind.ADMIN && principal.allows_permission ("vr_admin_audit.view"));
    app.add_route ("/api/politique/audit/", { "GET" }, request => {
        request.message.get_response_headers ().replace ("Cache-Control", "no-store");
        try {
            string? cid = request.query_param ("correlation_id");
            string? model_filter = request.query_param ("model");
            var rows = AdminAudit.list (database, model_filter, null, 100, 0, cid);
            var json = new StringBuilder ("[");
            for (uint i = 0; i < rows.length; i++) {
                if (i != 0)
                    json.append_c (',');
                string? row_cid = rows[i].get (6);
                json.append_printf (
                    "{\"id\":%s,\"actor\":%s,\"model\":%s,\"action\":%s,\"record_id\":%s,\"correlation_id\":%s}",
                    rows[i].get (0), json_quote (rows[i].get (1) ?? ""), json_quote (rows[i].get (2) ?? ""),
                    json_quote (rows[i].get (3) ?? ""), rows[i].get (4) ?? "0",
                    row_cid == null ? "null" : json_quote (row_cid));
            }
            json.append_c (']');
            request.respond (200, "application/json; charset=utf-8", json.str);
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => resolve_admin_principal (request), "vr_admin_audit", "view"));

    app.add_route ("/api/politique/justificatifs/", { "GET", "POST" }, request => {
        try {
            if (request.message.get_method () == "GET") {
                var items = media_store.list_authorized (database, shared_policy, request.principal, "view");
                var json = new StringBuilder ("[");
                for (uint i = 0; i < items.length; i++) {
                    if (i != 0)
                        json.append_c (',');
                    json.append_printf ("{\"id\":%" + int64.FORMAT
                        + ",\"original_name\":%s,\"content_type\":%s,\"size_bytes\":%" + int64.FORMAT + "}",
                        items[i].id, json_quote (items[i].original_name),
                        json_quote (items[i].content_type), items[i].size_bytes);
                }
                json.append_c (']');
                request.respond (200, "application/json; charset=utf-8", json.str);
                return;
            }
            if (!shared_policy.can (request.principal, MediaStore.RESOURCE_NAME, "upload")) {
                request.respond (403, "application/json", "{\"error\":\"Accès refusé\"}");
                return;
            }
            uint form_status;
            var form = FormData.read_with_limit (request.message, FormEncoding.MULTIPART,
                2 * 1024 * 1024 + 4096, out form_status);
            if (form == null) {
                request.respond (form_status, "application/json", "{\"error\":\"Envoi multipart invalide\"}");
                return;
            }
            var file = form.lookup_file ("file");
            if (file == null) {
                request.respond (400, "application/json", "{\"error\":\"Fichier manquant\"}");
                return;
            }
            var record = media_store.save_upload (database, "receipts", request.principal.identifier, file);
            string body = "{\"id\":%" + int64.FORMAT
                + ",\"original_name\":%s,\"content_type\":%s,\"size_bytes\":%" + int64.FORMAT + ",\"sha256\":%s}";
            request.respond (201, "application/json; charset=utf-8", body.printf (
                record.id, json_quote (record.original_name), json_quote (record.content_type),
                record.size_bytes, json_quote (record.sha256)));
        } catch (MediaError error) {
            uint status = 400;
            if (error is MediaError.TOO_LARGE)
                status = 413;
            else if (error is MediaError.UNSUPPORTED_TYPE)
                status = 415;
            else if (error is MediaError.ACCESS_DENIED)
                status = 403;
            request.respond (status, "application/json", "{\"error\":\"Média refusé\"}");
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (shared_policy.guard_route (request => resolve_admin_principal (request),
        MediaStore.RESOURCE_NAME, "view"));

    app.add_route ("/api/politique/justificatifs/{id}/", { "GET", "DELETE" }, request => {
        int64 media_id;
        if (!int64.try_parse (request.param ("id") ?? "", out media_id) || media_id <= 0) {
            request.respond (400, "application/json", "{\"error\":\"Identifiant invalide\"}");
            return;
        }
        if (request.message.get_method () == "GET") {
            media_store.serve_download (request, database, shared_policy, media_id, "download", true);
            return;
        }
        try {
            bool deleted = media_store.remove_authorized (database, shared_policy, request.principal,
                media_id, "delete");
            if (!deleted)
                request.respond (404, "application/json", "{\"error\":\"Introuvable\"}");
            else
                request.message.set_status (204, null);
        } catch (MediaError error) {
            if (error is MediaError.ACCESS_DENIED) {
                if (request.principal == null || request.principal.kind == PrincipalKind.ANONYMOUS)
                    request.respond (401, "application/json", "{\"error\":\"Authentification requise\"}");
                else
                    request.respond (403, "application/json", "{\"error\":\"Accès refusé\"}");
            } else {
                request.respond (500, "application/json", "{\"error\":\"Erreur de suppression\"}");
            }
        } catch (DatabaseError error) {
            request.respond (500, "application/json", "{\"error\":\"Erreur SQL\"}");
        }
    }).use (request => {
        request.principal = resolve_admin_principal (request) ?? new AccessPrincipal.anonymous ();
        return true;
    });

    if (Environment.get_variable ("VR_DB_METRICS") == "1") {
        var metrics_registry = new MetricsRegistry (app);
        metrics_registry.set_executor (executor);
        metrics_registry.set_job_queue (job_queue, database);
        app.add_route ("/_demo/metrics", { "GET" }, request => {
            try {
                request.respond (200, "text/plain; version=0.0.4; charset=utf-8",
                    metrics_registry.format_prometheus ());
            } catch (DatabaseError error) {
                request.respond (500, "text/plain; charset=utf-8", "Erreur SQL");
            }
        });
        app.add_route ("/_demo/db-metrics", { "GET" }, request => {
            request.respond (200, "text/plain; version=0.0.4; charset=utf-8", executor.format_metrics ());
        });
        app.add_route ("/_demo/job-metrics", { "GET" }, request => {
            try {
                request.respond (200, "text/plain; version=0.0.4; charset=utf-8",
                    job_queue.format_metrics (database));
            } catch (DatabaseError error) {
                request.respond (500, "text/plain; charset=utf-8", "Erreur SQL");
            }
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
    var store = demo_auth (database);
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
        var demo_logger = create_demo_logger ();
        if (demo_logger != null)
            app.enable_observability (demo_logger, true);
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
