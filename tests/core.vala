using ValaReborn;

private class TestComponent : Component {
    public override string render () { return "<p>rendu</p>"; }
}

private class SlotLayout : Layout {
    public override string render () {
        return "<header><!--vr-slot:heading--></header><article><!--vr-slot:default--></article>";
    }
}

private void render_modes () {
    var app = new ValaReborn.Application ();
    app.render_mode = RenderMode.INTERACTIVE_SERVER;
    app.add_page ("/", "Test", () => {
        var heading = new ValaReborn.Mount (new TestComponent ());
        heading.slot_name = "heading";
        return new ValaReborn.Mount (new SlotLayout (), null, null,
            { new ValaReborn.Mount (new TestComponent ()), heading });
    }, RenderMode.STATIC, true);
    try {
        string directory = DirUtils.make_tmp ("valareborn-test-XXXXXX");
        app.export_static (directory);
        string path = Path.build_filename (directory, "index.html");
        string html;
        FileUtils.get_contents (path, out html);
        assert ("<p>rendu</p>" in html);
        assert ("<header><div data-vr-component=\"2\"" in html);
        assert ("<article><div data-vr-component=\"3\"" in html);
        assert (!("<!--vr-slot:" in html));
        assert (!("data-vr-mode" in html));
        FileUtils.unlink (path);
        FileUtils.unlink (Path.build_filename (directory, "_vr", "runtime.js"));
        FileUtils.unlink (Path.build_filename (directory, "_vr", "style.css"));
        DirUtils.remove (Path.build_filename (directory, "_vr"));
        DirUtils.remove (directory);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }

    app.add_page ("/", "Test", () => {
        var child = new ValaReborn.Mount (new TestComponent ());
        child.slot_name = "missing";
        return new ValaReborn.Mount (new SlotLayout (), null, null, { child });
    }, RenderMode.STATIC, true);
    try {
        app.export_static (".");
        Test.fail ();
    } catch (RenderError.INVALID_SLOT expected) {
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }

    app.add_page ("/", "Test", () => new ValaReborn.Mount (new TestComponent (), RenderMode.INTERACTIVE_AUTO),
        RenderMode.STATIC, true);
    try {
        app.export_static (".");
        Test.fail ();
    } catch (RenderError.SERVER_REQUIRED expected) {
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }

    app.add_page ("/", "Test", () => new ValaReborn.Mount (new TestComponent (),
        RenderMode.STATIC, null, {
            new ValaReborn.Mount (new TestComponent (), RenderMode.INTERACTIVE_WEBASSEMBLY)
        }),
        RenderMode.STATIC, true);
    try {
        app.export_static (".");
        Test.fail ();
    } catch (RenderError.MISSING_MODULE expected) {
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }

    app.add_asset ("/counter.wasm", "application/wasm", new Bytes ({}));
    app.add_page ("/", "Test", () => new ValaReborn.Mount (new BrowserComponent (),
        RenderMode.INTERACTIVE_WEBASSEMBLY, null, {
            new ValaReborn.Mount (new TestComponent (), RenderMode.INTERACTIVE_SERVER)
        }), RenderMode.STATIC, true);
    try {
        app.export_static (".");
        Test.fail ();
    } catch (RenderError.INCOMPATIBLE_MODE expected) {
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private class BrowserComponent : Component {
    public override string? wasm_module { owned get { return "/counter.wasm"; } }
    public override string render () { return "<p>rendu</p>"; }
}

private async void check_route (Soup.Session client, string origin, string method, string path,
                                uint status, string body = "", string? allow = null,
                                string? steps = null) throws Error {
    var message = new Soup.Message (method, origin + path);
    var data = yield client.send_and_read_async (message, Priority.DEFAULT, null);
    Test.message ("%s %s", method, path);
    assert_cmpuint (message.status_code, CompareOperator.EQ, status);
    assert_cmpstr (message.response_headers.get_one ("Allow"), CompareOperator.EQ, allow);
    assert_cmpstr (message.response_headers.get_one ("X-Steps"), CompareOperator.EQ, steps);
    if (body != "" || method == "HEAD")
        assert (data.compare (new Bytes (body.data)) == 0);
}

private async void http_round_trip () throws Error {
    var app = new ValaReborn.Application ();
    var dynamic_route = app.add_route ("/items/{id}/", { "GET", "HEAD" }, request => {
        assert (request.param ("unknown") == null);
        request.respond (200, "text/plain", request.param ("id"));
    });
    dynamic_route.use (request => {
        request.message.get_response_headers ().replace ("X-Steps", "first");
        if (request.param ("id") != "blocked")
            return true;
        request.respond (403, "text/plain", "blocked by middleware");
        return false;
    });
    dynamic_route.use (request => {
        var headers = request.message.get_response_headers ();
        headers.replace ("X-Steps", headers.get_one ("X-Steps") + ", second");
        return true;
    });
    app.add_route ("/items/fixed/", { "POST" }, request => request.respond (200, "text/plain", "exact"));
    app.add_page ("/items/legacy/", "Legacy", () => new ValaReborn.Mount (new TestComponent ()));
    app.add_handler ("/items/native/", (server, message, path, query) =>
        ValaReborn.Application.respond (message, 200, "text/plain", "native"));
    app.add_asset ("/items/asset", "text/plain", new Bytes ("asset".data));
    app.add_route ("/items/{id}", { "POST" }, request => assert_not_reached ());
    app.add_route ("/pairs/{group}/{id}/", { "GET" }, request =>
        request.respond (200, "text/plain", request.param ("group") + ":" + request.param ("id")));

    try {
        app.add_route ("/items/{other}/", { "POST" }, request => assert_not_reached ());
        assert_not_reached ();
    } catch (RouteError.CONFLICT expected) {
    }
    try {
        app.add_route ("/{section}/valid/", { "GET" }, request => assert_not_reached ());
        assert_not_reached ();
    } catch (RouteError.CONFLICT expected) {
    }
    try {
        app.add_route ("/items/fixed/", { "GET" }, request => assert_not_reached ());
        assert_not_reached ();
    } catch (RouteError.CONFLICT expected) {
    }
    try {
        app.add_route ("/{id}/{id}/", { "GET" }, request => assert_not_reached ());
        assert_not_reached ();
    } catch (RouteError.INVALID_PATTERN expected) {
    }
    try {
        app.add_route ("/other/", { "GET, POST" }, request => assert_not_reached ());
        assert_not_reached ();
    } catch (RouteError.INVALID_METHODS expected) {
    }

    var listener = new SocketListener ();
    var port = listener.add_any_inet_port (null);
    listener.close ();
    app.listen (port);
    string origin = "http://127.0.0.1:%u".printf (port);
    var client = new Soup.Session ();
    client.timeout = 3;
    yield check_route (client, origin, "GET", "/items/valid/?id=ignored", 200, "valid", null, "first, second");
    yield check_route (client, origin, "GET", "/items/%76alid/", 200, "valid", null, "first, second");
    yield check_route (client, origin, "HEAD", "/items/valid/", 200, "", null, "first, second");
    yield check_route (client, origin, "POST", "/items/fixed/", 200, "exact");
    yield check_route (client, origin, "GET", "/items/fixed/", 405, "", "POST");
    yield check_route (client, origin, "GET", "/items/legacy/", 200);
    yield check_route (client, origin, "GET", "/items/native/", 200, "native");
    yield check_route (client, origin, "GET", "/items/asset", 200, "asset");
    yield check_route (client, origin, "GET", "/pairs/a_b/c-2/", 200, "a_b:c-2");
    yield check_route (client, origin, "GET", "/items/blocked/", 403, "blocked by middleware", null, "first");
    yield check_route (client, origin, "POST", "/items/valid/", 405, "", "GET, HEAD");
    yield check_route (client, origin, "POST", "/unknown/", 404);
    foreach (string invalid in new string[] { "/items//", "/items/bad.id/", "/items/%20/",
                                             "/items/%C3%A9/", "/items/valid%2Fextra/", "/items/%252F/" })
        yield check_route (client, origin, "GET", invalid, 404);
}

private void http_router () {
    var loop = new MainLoop ();
    http_round_trip.begin ((source, result) => {
        try { http_round_trip.end (result); }
        catch (Error error) { Test.fail_printf ("%s", error.message); }
        loop.quit ();
    });
    loop.run ();
}

private class PoolObservation : Object {
    public string worker = "%p".printf (Thread.self<void*> ());
    public string value = "";
    public string backend = "";
}

private DatabaseWork pool_work (string path, bool postgres, AsyncQueue<int> gate) {
    return db => {
        var result = new PoolObservation ();
        switch (path) {
            case "/transaction":
                db.query ("BEGIN");
                db.query ("INSERT INTO pool_records VALUES (2)");
                db.query ("INSERT INTO pool_records VALUES (2)");
                assert_not_reached ();
            case "/session":
                if (postgres)
                    db.query ("SET application_name = 'pool_job_test'");
                else {
                    db.query ("CREATE TEMP TABLE pool_records (id INTEGER)");
                    db.query ("INSERT INTO pool_records VALUES (8)");
                }
                break;
            case "/blocked":
                gate.pop ();
                break;
        }
        result.value = db.query ("SELECT id FROM pool_records")[0].get (0);
        if (postgres) {
            assert (db.query ("SHOW application_name")[0].get (0) != "pool_job_test" || path == "/session");
            result.backend = db.query ("SELECT pg_backend_pid ()")[0].get (0);
        }
        return result;
    };
}

private async Soup.Message pool_request (Soup.Session client, string origin, string path, uint status) throws Error {
    var message = new Soup.Message ("GET", origin + path);
    yield client.send_and_read_async (message, Priority.DEFAULT, null);
    assert_cmpuint (message.status_code, CompareOperator.EQ, status);
    return message;
}

private async void pool_tick () {
    Timeout.add (5, pool_tick.callback);
    yield;
}

private async void pool_round_trip (Database primary, Database secondary, bool postgres) throws Error {
    primary.query ("CREATE TABLE pool_records (id INTEGER PRIMARY KEY)");
    primary.query ("INSERT INTO pool_records VALUES (1)");
    secondary.query ("CREATE TABLE pool_records (id INTEGER PRIMARY KEY)");
    secondary.query ("INSERT INTO pool_records VALUES (9)");
    var gate = new AsyncQueue<int> ();
    var memory = new Database.sqlite (":memory:");
    var executor = new DatabaseExecutor (1, 1);
    var app = new ValaReborn.Application ();
    foreach (string route in new string[] { "/read", "/secondary", "/memory", "/transaction",
                                            "/session", "/blocked", "/queued", "/rejected" }) {
        app.add_handler (route, (server, message, path, query) => {
            var source = path == "/secondary" ? secondary : (path == "/memory" ? memory : primary);
            app.run_database (message, executor, source, pool_work (path, postgres && path != "/secondary", gate),
                (response, result, error) => {
                    if (error != null) {
                        response.set_status (error.matches (IOError.quark (), IOError.CLOSED) ? 410 : 500, null);
                        return;
                    }
                    var observation = (PoolObservation) result;
                    response.get_response_headers ().append ("X-Worker", observation.worker);
                    response.get_response_headers ().append ("X-Backend", observation.backend);
                    response.get_response_headers ().append ("X-Value", observation.value);
                    response.set_status (200, null);
                });
        });
    }

    var listener = new SocketListener ();
    uint16 port = listener.add_any_inet_port (null);
    listener.close ();
    app.listen (port);
    string origin = "http://127.0.0.1:%u".printf (port);
    var client = new Soup.Session ();
    client.timeout = 3;
    var first = yield pool_request (client, origin, "/read", 200);
    yield pool_request (client, origin, "/transaction", 500);
    var again = yield pool_request (client, origin, "/read", 200);
    assert_cmpstr (first.response_headers.get_one ("X-Worker"), CompareOperator.EQ,
                   again.response_headers.get_one ("X-Worker"));
    string backend = first.response_headers.get_one ("X-Backend");
    assert_cmpstr (backend, CompareOperator.EQ, again.response_headers.get_one ("X-Backend"));
    assert_cmpstr (primary.query ("SELECT count(*) FROM pool_records")[0].get (0), CompareOperator.EQ, "1");
    yield pool_request (client, origin, "/session", 200);
    again = yield pool_request (client, origin, "/read", 200);
    assert_cmpstr (again.response_headers.get_one ("X-Value"), CompareOperator.EQ, "1");
    if (postgres) {
        assert (primary.query ("SELECT pg_terminate_backend ($1::integer, 2000)", { backend })[0].get (0) == "t");
        // A transport failure can only be discovered by the first job using this idle socket.
        yield pool_request (client, origin, "/read", 500);
        again = yield pool_request (client, origin, "/read", 200);
        assert_cmpstr (backend, CompareOperator.NE, again.response_headers.get_one ("X-Backend"));
    }
    var other = yield pool_request (client, origin, "/secondary", 200);
    assert_cmpstr (other.response_headers.get_one ("X-Value"), CompareOperator.EQ, "9");
    yield pool_request (client, origin, "/memory", 500);
    again = yield pool_request (client, origin, "/read", 200);
    backend = again.response_headers.get_one ("X-Backend");

    var blocked = new Soup.Message ("GET", origin + "/blocked");
    var queued = new Soup.Message ("GET", origin + "/queued");
    client.send_and_read_async.begin (blocked, Priority.DEFAULT, null);
    int64 deadline = get_monotonic_time () + TimeSpan.SECOND;
    while (!("vr_db_workers_active 1\n" in executor.format_metrics ()) && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert ("vr_db_workers_active 1\n" in executor.format_metrics ());
    client.send_and_read_async.begin (queued, Priority.DEFAULT, null);
    deadline = get_monotonic_time () + TimeSpan.SECOND;
    while (!("vr_db_queue_depth 1\n" in executor.format_metrics ()) && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert ("vr_db_queue_depth 1\nvr_db_queue_peak 1\nvr_db_workers_active 1\n" in executor.format_metrics ());
    var control = new Soup.Session ();
    control.timeout = 3;
    var rejected = yield pool_request (control, origin, "/rejected", 503);
    assert_cmpstr (rejected.response_headers.get_one ("Retry-After"), CompareOperator.EQ, "1");
    executor.close ();
    executor.close ();
    gate.push (1);
    deadline = get_monotonic_time () + TimeSpan.SECOND;
    while ((blocked.status_code == 0 || queued.status_code == 0) && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (blocked.status_code, CompareOperator.EQ, 200);
    assert_cmpuint (queued.status_code, CompareOperator.EQ, 410);
    yield pool_request (client, origin, "/rejected", 503);
    assert ("vr_db_workers_active 0\nvr_db_rejected_total 2\n" in executor.format_metrics ());
    if (postgres) {
        deadline = get_monotonic_time () + TimeSpan.SECOND;
        while (primary.query ("SELECT pid FROM pg_stat_activity WHERE pid = $1", { backend }).length != 0) {
            assert (get_monotonic_time () < deadline);
            yield pool_tick ();
        }
    }
}

private void database_pool () {
    string? directory = null;
    try {
        string? uri = Environment.get_variable ("VR_TEST_POSTGRES");
        directory = DirUtils.make_tmp ("valareborn-pool-XXXXXX");
        string path = Path.build_filename (directory, "pool.sqlite");
        string secondary_path = Path.build_filename (directory, "other.sqlite");
        var db = uri == null ? new Database.sqlite (path) : new Database.postgres (uri);
        var secondary = new Database.sqlite (secondary_path);
        var loop = new MainLoop ();
        Idle.add (() => {
            pool_round_trip.begin (db, secondary, uri != null, (source, result) => {
                try { pool_round_trip.end (result); }
                catch (Error error) { Test.fail_printf ("%s", error.message); }
                loop.quit ();
            });
            return Source.REMOVE;
        });
        loop.run ();
        if (uri != null)
            db.query ("DROP TABLE pool_records");
        FileUtils.unlink (path);
        FileUtils.unlink (secondary_path);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    } finally {
        if (directory != null)
            DirUtils.remove (directory);
    }
}

private void local_list () {
    string label = "Été : 東京 🌱 <b>&amp;</b>";
    string? first = vr_text_dispatch ("", 1, label);
    assert (first == "0" + label + "\n" && vr_text_validate (first));
    string view = vr_text_view (first);
    assert (("Été : 東京 🌱 &lt;b&gt;&amp;amp;&lt;/b&gt;" in view) && !("<b>" in view));
    string? second = vr_text_dispatch (first, 1, "autre");
    assert (second == first + "1autre\n");
    assert (vr_text_dispatch (second, 2, "0") == "1autre\n");
    assert (vr_text_dispatch (second, 2, "1") == first);
    assert (vr_text_dispatch (first, 2, "0") == "");
    assert (vr_text_dispatch (first, 2, "1") == null);
    assert (vr_text_dispatch (first, 1, "") == null);
    assert (vr_text_dispatch (first, 1, "une\nligne") == null);
    assert (vr_text_dispatch (first, 1, string.nfill (513, 'x')) == null);
    assert (!vr_text_validate ("0sans fin") && !vr_text_validate ("0\n"));
    assert (!vr_text_validate ("0a\n0b\n") && !vr_text_validate ("ga\n"));
    assert (vr_text_validate (""));

    string full = "";
    for (int i = 0; i < 16; i++) {
        string? added = vr_text_dispatch (full, 1, "élément");
        assert (added != null);
        full = (owned) added;
    }
    assert (vr_text_validate (full) && vr_text_dispatch (full, 1, "en trop") == null);
    assert (!("form" in vr_text_view (full)));
}

private void database () {
    try {
        string? uri = Environment.get_variable ("VR_TEST_POSTGRES");
        var db = uri == null ? new Database.sqlite (":memory:") : new Database.postgres (uri);
        var model = new Model ("records", "Records", { new TextField ("title", "Title") });
        Migration[] changes = { model.create_table (1) };
        db.migrate (changes);
        db.migrate (changes);
        int64 id = model.insert (db, { "L’été <&>" });
        assert (model.list (db)[0].get (1) == "L’été <&>");
        assert (model.update (db, id, { "changé" }));
        assert (model.list (db)[0].get (1) == "changé");
        assert (model.remove (db, id));
        assert (!model.remove (db, id));
        assert (model.list (db).length == 0);
        try {
            db.migrate ({ changes[0], new Migration (2, { "ALTER TABLE records ADD COLUMN added TEXT", "INVALID" }) });
            Test.fail ();
        } catch (DatabaseError.QUERY expected) {
        }
        var add_column = new Migration (2, { "ALTER TABLE records ADD COLUMN added TEXT" });
        db.migrate ({ changes[0], add_column });

        var items = new Model.with_fields ("items", "Items", {
            new ForeignKey ("record_id", "Record", model, true),
            new IntegerField ("priority", "Priority"),
            new BooleanField ("done", "Done")
        });
        Migration[] full = { changes[0], add_column, items.create_table (3) };
        db.migrate (full);
        int64 parent = model.insert (db, { "Parent" });
        int64 first = items.insert (db, { null, "008", "0" });
        int64 second = items.insert (db, { parent.to_string (), int64.MAX.to_string (), "1" });
        var unassigned = items.list (db, 10, 0, { new EqualFilter ("record_id", null) });
        assert (unassigned.length == 1 && unassigned[0].get_integer (0) == first);
        assert (unassigned[0].get_integer (1) == null && unassigned[0].get_integer (2) == 8);
        assert (unassigned[0].get_boolean (3) == false);
        var assigned = items.list (db, 1, 0, {
            new EqualFilter ("record_id", parent.to_string ()), new EqualFilter ("done", "1")
        });
        assert (assigned.length == 1 && assigned[0].get_integer (0) == second);
        assert (assigned[0].get_integer (2) == int64.MAX && assigned[0].get_boolean (3) == true);
        var greater = items.list_where (db, { new Filter.compare ("priority", FilterOperator.GREATER, "8") });
        assert (greater.length == 1 && greater[0].get_integer (0) == second);
        var normalized = items.list_where (db, {
            new Filter.compare ("priority", FilterOperator.EQUAL, "008")
        });
        assert (normalized.length == 1 && normalized[0].get_integer (0) == first);
        var at_most = items.list_where (db, {
            new Filter.compare ("priority", FilterOperator.LESS_OR_EQUAL, "8")
        });
        assert (at_most.length == 1 && at_most[0].get_integer (0) == first);
        var not_done = items.list_where (db, { new Filter.compare ("done", FilterOperator.NOT_EQUAL, "1") });
        assert (not_done.length == 1 && not_done[0].get_integer (0) == first);
        var linked = items.list_where (db, { new Filter.compare ("record_id", FilterOperator.NOT_EQUAL, null) });
        assert (linked.length == 1 && linked[0].get_integer (0) == second);
        var by_title = model.list_where (db, { new Filter.like ("title", "Par%") });
        assert (by_title.length == 1 && by_title[0].get (1) == "Parent");
        var equality = model.list_where (db, { new Filter ("title", "Parent") });
        assert (equality.length == 1 && equality[0].get (1) == "Parent");
        var not_matching = model.list_where (db, { new Filter.not_like ("title", "Par%") });
        assert (not_matching.length == 0);
        var nested = items.list_related_where (db, { "record_id.title" }, 10, 0,
            { new Filter.like ("record_id.title", "Par%") });
        assert (nested.length == 1 && nested[0].get (4) == "Parent");
        try {
            items.list_where (db, { new Filter.compare ("priority", FilterOperator.LESS, null) });
            Test.fail ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            items.list_where (db, { new Filter.like ("priority", "8%") });
            Test.fail ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            items.list_where (db, { new Filter ("missing", "1") });
            Test.fail ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            items.update (db, second, { "-1", "8", "0" });
            Test.fail ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            model.remove (db, parent);
            Test.fail ();
        } catch (DatabaseError.CONSTRAINT expected) {
        }
        try {
            items.update (db, second, { (parent + 1).to_string (), "8", "0" });
            Test.fail ();
        } catch (DatabaseError.CONSTRAINT expected) {
        }
        assert (items.update (db, second, { null, "8", "1" }));
        assert (model.remove (db, parent));

        full += AuthStore.migration (4);
        db.migrate (full);
        assert (items.list (db).length == 2);
        relational_queries (db, model, items, first, second);
        account_sessions (db);
        many_to_many (db, items, full, first, second);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void check_schema_migrations (Database db, bool postgres, bool upgrade) throws DatabaseError {
    Migration[] previous = {
        new Migration (1, { "CREATE TABLE projects (id INTEGER PRIMARY KEY, name TEXT NOT NULL)" }),
        new Migration (2, { "CREATE TABLE tasks (id INTEGER PRIMARY KEY, title TEXT NOT NULL,"
            + " project_id INTEGER NOT NULL REFERENCES projects (id) ON DELETE RESTRICT)" })
    };
    var add_notes = new SchemaOperation.add_nullable_column ("tasks", "notes", SchemaColumnType.TEXT);
    var add_budget = new SchemaOperation.add_nullable_column ("projects", "budget", SchemaColumnType.BIGINT);
    var rename_title = new SchemaOperation.rename_column ("projects", "name", "title");
    var title_index = new SchemaOperation.create_index ("projects", "projects_title_idx", { "title", "id" });
    if (upgrade) {
        db.migrate (previous);
        db.query ("INSERT INTO projects VALUES (17, 'Refonte')");
        db.query ("INSERT INTO tasks VALUES (42, 'Maquette', 17)");

        var invalid_index = new SchemaOperation.create_index ("projects", "projects_title_idx", { "missing" });
        try {
            db.migrate ({ previous[0], previous[1], new Migration.schema (3, { add_notes, rename_title, invalid_index }) });
            assert_not_reached ();
        } catch (DatabaseError.QUERY expected) {
        }
        var applied = db.query ("SELECT version FROM vr_migrations ORDER BY version");
        assert (applied.length == 2 && applied[0].get_integer (0) == 1 && applied[1].get_integer (0) == 2);
        assert (db.query ("SELECT name FROM projects WHERE id = 17")[0].get (0) == "Refonte");
        try {
            db.query ("SELECT notes FROM tasks");
            assert_not_reached ();
        } catch (DatabaseError.QUERY expected) {
        }
    }

    Migration[] changes = {
        previous[0], previous[1], new Migration.schema (3, { add_notes, add_budget, rename_title, title_index })
    };
    db.migrate (changes);
    db.migrate (changes);
    var versions = db.query ("SELECT version FROM vr_migrations ORDER BY version");
    assert (versions.length == 3 && versions[0].get_integer (0) == 1
        && versions[1].get_integer (0) == 2 && versions[2].get_integer (0) == 3);

    if (postgres) {
        var indexes = db.query ("SELECT indexdef FROM pg_indexes WHERE schemaname = current_schema()"
            + " AND tablename = 'projects' AND indexname = 'projects_title_idx'");
        assert (indexes.length == 1 && indexes[0].get (0).has_suffix (" USING btree (title, id)"));
    } else {
        var indexes = db.query ("PRAGMA index_list(projects)");
        assert (indexes.length == 1 && indexes[0].get (1) == "projects_title_idx");
        var columns = db.query ("PRAGMA index_info(projects_title_idx)");
        assert (columns.length == 2 && columns[0].get (2) == "title" && columns[1].get (2) == "id");
    }

    if (!upgrade) {
        db.query ("INSERT INTO projects (id, title) VALUES (17, 'Refonte')");
        db.query ("INSERT INTO tasks (id, title, project_id) VALUES (42, 'Maquette', 17)");
    }
    var tasks = db.query ("SELECT tasks.id, tasks.title, projects.id, projects.title, tasks.notes, projects.budget"
        + " FROM tasks JOIN projects ON projects.id = tasks.project_id");
    assert (tasks.length == 1 && tasks[0].get_integer (0) == 42 && tasks[0].get (1) == "Maquette"
        && tasks[0].get_integer (2) == 17 && tasks[0].get (3) == "Refonte"
        && tasks[0].get (4) == null && tasks[0].get (5) == null);
    db.query ("UPDATE projects SET budget = $1 WHERE id = 17", { int64.MAX.to_string () });
    assert (db.query ("SELECT budget FROM projects WHERE id = 17")[0].get_integer (0) == int64.MAX);
    try {
        db.query ("DELETE FROM projects WHERE id = 17");
        assert_not_reached ();
    } catch (DatabaseError.CONSTRAINT expected) {
    }
    var failed = new Migration.data (4, connection => {
        connection.query ("UPDATE tasks SET notes = $1 WHERE id = 42", { "Annulé" });
        throw new DatabaseError.INVALID_VALUE ("Annuler la reprise de données");
    });
    try {
        db.migrate ({ changes[0], changes[1], changes[2], failed });
        Test.fail ();
    } catch (DatabaseError.INVALID_VALUE expected) {}
    assert (db.query ("SELECT notes FROM tasks WHERE id = 42")[0].get (0) == null);
    uint runs = 0;
    changes += new Migration.data (4, connection => {
        runs++;
        connection.transaction (nested => {
            nested.query ("UPDATE tasks SET notes = $1 WHERE id = 42", { "Repris" });
        });
    });
    db.migrate (changes);
    db.migrate (changes);
    assert (runs == 1 && db.query ("SELECT notes FROM tasks WHERE id = 42")[0].get (0) == "Repris");
}

private void check_column_changes (Database db, bool postgres) throws DatabaseError {
    var before = new SchemaColumn[] { new SchemaColumn.text ("value", 32, true),
        new SchemaColumn.text ("name", 80) };
    var integer = new SchemaColumn[] { new SchemaColumn.integer ("value"), before[1] };
    var setup = new Migration.schema (1, {
        new SchemaOperation.create_table ("numbers", before),
        new SchemaOperation.create_index ("numbers", "numbers_value_idx", { "value" })
    });
    // Keep an incoming cascading reference: a table rebuild must not delete its child.
    var dependents = new Migration (2, {
        "CREATE TABLE history (id INTEGER PRIMARY KEY, number_id BIGINT REFERENCES numbers (id) ON DELETE CASCADE)",
        "CREATE VIEW number_names AS SELECT id, name FROM numbers"
    });
    db.migrate ({ setup, dependents });
    if (!postgres) {
        db.query ("CREATE TABLE notes (id INTEGER PRIMARY KEY)");
        db.query ("CREATE TRIGGER record_name AFTER UPDATE OF name ON numbers "
            + "BEGIN INSERT INTO notes VALUES (new.id); END");
    }
    db.query ("INSERT INTO numbers VALUES (1, '-9223372036854775808', 'Valide')");
    db.query ("INSERT INTO numbers VALUES (2, '01', 'À corriger')");
    db.query ("INSERT INTO history VALUES (1, 1)");
    var to_integer = new Migration.change_column (3, "numbers", { before[1], before[0] }, integer[0]);
    var optional = new SchemaColumn[] { new SchemaColumn.integer ("value", true), before[1] };
    var to_optional = new Migration.change_column (4, "numbers", integer, optional[0]);
    var to_text = new Migration.change_column (5, "numbers", optional, new SchemaColumn.text ("value", 24, true));

    try {
        db.migrate ({ setup, dependents, to_integer });
        assert_not_reached ();
    } catch (DatabaseError.INVALID_VALUE expected) {}
    assert (db.query ("SELECT value FROM numbers WHERE id = 2")[0].get (0) == "01");
    assert (db.query ("SELECT version FROM vr_migrations").length == 2);
    if (!postgres)
        assert (db.query ("PRAGMA foreign_keys")[0].get_integer (0) == 1);
    db.query ("UPDATE numbers SET value = NULL WHERE id = 2");
    try {
        db.migrate ({ setup, dependents, to_integer });
        assert_not_reached ();
    } catch (DatabaseError.CONSTRAINT expected) {}
    db.query ("UPDATE numbers SET value = '7' WHERE id = 2");
    db.migrate ({ setup, dependents, to_integer });
    assert (db.query ("SELECT value FROM numbers WHERE id = 1")[0].get_integer (0) == int64.MIN);
    assert (db.query ("SELECT number_id FROM history")[0].get_integer (0) == 1);
    assert (db.query ("SELECT name FROM number_names WHERE id = 1")[0].get (0) == "Valide");
    db.migrate ({ setup, dependents, to_integer, to_optional });
    db.query ("UPDATE numbers SET value = NULL WHERE id = 2");
    db.migrate ({ setup, dependents, to_integer, to_optional, to_text });
    db.query ("UPDATE numbers SET value = NULL, name = 'Modifié' WHERE id = 1");
    assert (db.query ("SELECT value FROM numbers WHERE id = 1")[0].get (0) == null);
    if (!postgres) {
        assert (db.query ("SELECT id FROM notes")[0].get_integer (0) == 1);
        assert (db.query ("SELECT 1 FROM sqlite_schema WHERE name = 'numbers_value_idx'").length == 1);
        assert (db.query ("PRAGMA foreign_keys")[0].get_integer (0) == 1);
    }
    db.query ("DELETE FROM numbers WHERE id = 1");
    assert (db.query ("SELECT id FROM history").length == 0);
}

private void check_schema_drops (Database db, bool postgres) throws DatabaseError {
    var projects = new Model ("drop_projects", "Projets", { new TextField ("name", "Nom") });
    var tasks = new Model.with_fields ("drop_tasks", "Tâches", {
        new TextField ("title", "Titre"),
        new ForeignKey ("project_id", "Projet", projects)
    });
    var tags = new Model ("drop_tags", "Étiquettes", { new TextField ("name", "Nom") });
    var links = new ManyToMany ("drop_task_tags", tasks, tags);
    Migration[] history = {
        projects.create_table (1),
        tasks.create_table (2),
        tags.create_table (3),
        links.create_table (4),
        new Migration.schema (5, {
            new SchemaOperation.create_index ("drop_tasks", "drop_tasks_title_idx", { "title" })
        })
    };
    db.migrate (history);
    int64 project = projects.insert (db, { "Refonte" });
    int64 task = tasks.insert (db, { "Maquette", project.to_string () });
    int64 tag = tags.insert (db, { "Urgent" });
    links.add (db, task, tag);

    history += new Migration.schema (6, {
        new SchemaOperation.drop_index ("drop_tasks_title_idx"),
        new SchemaOperation.drop_column ("drop_tasks", "title"),
        new SchemaOperation.drop_table ("drop_task_tags"),
        new SchemaOperation.drop_table ("drop_tags")
    });
    db.migrate (history);
    db.migrate (history);
    try {
        db.query ("SELECT title FROM drop_tasks");
        Test.fail ();
    } catch (DatabaseError.QUERY expected) {
    }
    foreach (string table in new string[] { "drop_task_tags", "drop_tags" }) {
        try {
            db.query ("SELECT id FROM " + table);
            Test.fail ();
        } catch (DatabaseError.QUERY expected) {
        }
    }
    var remaining = db.query ("SELECT id, project_id FROM drop_tasks");
    assert (remaining.length == 1 && remaining[0].get_integer (0) == task
        && remaining[0].get_integer (1) == project);
    assert (db.query ("SELECT id FROM drop_projects").length == 1 && project > 0 && tag > 0);
    var versions = db.query ("SELECT version FROM vr_migrations ORDER BY version");
    assert (versions.length == 6 && versions[5].get_integer (0) == 6);

    history += new Migration.schema (7, {
        new SchemaOperation.drop_table ("drop_tasks"),
        new SchemaOperation.drop_table ("drop_projects")
    });
    db.migrate (history);
    foreach (string table in new string[] { "drop_tasks", "drop_projects" }) {
        try {
            db.query ("SELECT id FROM " + table);
            Test.fail ();
        } catch (DatabaseError.QUERY expected) {
        }
    }

    try {
        new SchemaOperation.drop_column ("drop_projects", "id");
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {
    }
    try {
        new SchemaOperation.drop_table ("vr_migrations");
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {
    }
    try {
        new SchemaOperation.drop_index ("vr_migrations");
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {
    }
    try {
        new SchemaOperation.drop_column ("Bad;", "name");
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {
    }
}

private void schema_drops () {
    check_database_in_isolation ((db, postgres) => check_schema_drops (db, postgres));
}

private delegate void DatabaseCheck (Database db, bool postgres) throws Error;

private void check_database_in_isolation (DatabaseCheck check) {
    try {
        string? uri = Environment.get_variable ("VR_TEST_POSTGRES");
        if (uri == null) {
            check (new Database.sqlite (":memory:"), false);
            return;
        }
        var db = new Database.postgres (uri);
        string schema = "core_test_" + Uuid.string_random ().replace ("-", "");
        db.query ("CREATE SCHEMA " + schema);
        try {
            db.query ("SET search_path TO " + schema);
            check (db, true);
        } finally {
            try { db.query ("DROP SCHEMA " + schema + " CASCADE"); }
            catch (DatabaseError error) { Test.fail_printf ("%s", error.message); }
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void schema_migrations (bool upgrade) {
    check_database_in_isolation ((db, postgres) => check_schema_migrations (db, postgres, upgrade));
}

private void schema_migration_identifiers () {
    try {
        try {
            new SchemaOperation.add_nullable_column ("main.tasks", "notes", SchemaColumnType.TEXT);
            assert_not_reached ();
        } catch (DatabaseError.MIGRATION expected) {
        }
        try {
            new SchemaOperation.rename_column ("projects", "name", "title\n");
            assert_not_reached ();
        } catch (DatabaseError.MIGRATION expected) {
        }
        try {
            new SchemaOperation.create_index ("projects", string.nfill (64, 'x'), { "title" });
            assert_not_reached ();
        } catch (DatabaseError.MIGRATION expected) {
        }
        try {
            new SchemaOperation.create_index ("projects", "projects_title_idx", { "lower(title)" });
            assert_not_reached ();
        } catch (DatabaseError.MIGRATION expected) {
        }
        try {
            new SchemaOperation.create_index ("projects", "projects_title_idx", {});
            assert_not_reached ();
        } catch (DatabaseError.MIGRATION expected) {
        }
        try {
            new SchemaOperation.rename_column ("vr_migrations", "version", "title");
            assert_not_reached ();
        } catch (DatabaseError.MIGRATION expected) {
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void relational_queries (Database db, Model records, Model items, int64 first_unassigned,
                                 int64 second_unassigned) throws DatabaseError {
    const string title_path = "record_id.title";
    const string title = "L’été & l’automne";
    int64 parent = records.insert (db, { title });
    int64 same_title = records.insert (db, { title });
    int64 other_parent = records.insert (db, { "Autre" });
    int64 first = items.insert (db, { parent.to_string (), "1", "0" });
    int64 second = items.insert (db, { same_title.to_string (), "2", "0" });
    int64 third = items.insert (db, { other_parent.to_string (), "3", "1" });

    var all = items.list_related (db, { title_path, "record_id.id" }, 5, 0, {}, title_path, false);
    assert (all.length == 5 && all[0].get_integer (0) == third);
    assert (all[1].get_integer (0) == second && all[2].get_integer (0) == first);
    assert (all[1].get_integer (1) == same_title && all[1].get_integer (2) == 2);
    assert (all[1].get_boolean (3) == false && all[1].get (4) == title);
    assert (all[1].get_integer (5) == same_title && all[2].get_integer (5) == parent);
    assert (all[3].get_integer (0) == second_unassigned && all[4].get_integer (0) == first_unassigned);
    assert (all[3].get (4) == null && all[3].get_integer (5) == null);

    EqualFilter[] matches = { new EqualFilter (title_path, title), new EqualFilter ("done", "0") };
    var page_one = items.list_related (db, { title_path }, 1, 0, matches, title_path);
    var page_two = items.list_related (db, { title_path }, 1, 1, matches, title_path);
    assert (page_one.length == 1 && page_one[0].get_integer (0) == second);
    assert (page_two.length == 1 && page_two[0].get_integer (0) == first);
    assert (items.list_related (db, {}, 1, 2, matches, title_path).length == 0);
    var missing = items.list_related (db, {}, 5, 0, { new EqualFilter ("record_id.id", null) });
    assert (missing.length == 2 && missing[0].get_integer (0) == second_unassigned);
    var sorted = items.list_related (db, {}, 1, 0, {}, title_path, false);
    assert (sorted.length == 1 && sorted[0].get_integer (0) == third);
    assert (items.list_related (db, {}, 5, 0, { new EqualFilter ("record_id.id", parent.to_string ()) })
        .length == 1);
    Filter[] combined = {
        new Filter.any ({ new Filter.in_values ("record_id.id", { parent.to_string (), null }),
                          new Filter (title_path, "Autre") }),
        new Filter.in_values ("id", { first.to_string (), third.to_string (), first_unassigned.to_string () })
    };
    var matched = items.list_related_where (db, {}, 5, 0, combined);
    assert (matched.length == 3 && matched[0].get_integer (0) == third && matched[1].get_integer (0) == first);
    assert (items.list_where (db, { new Filter.any ({}) }).length == 0);
    assert (items.list_where (db, { new Filter.in_values ("id", {}) }).length == 0);
    var summary = items.aggregate_where (db, { new Aggregate (AggregateFunction.COUNT),
        new Aggregate (AggregateFunction.SUM, "priority"), new Aggregate (AggregateFunction.MAX, "priority") },
        { new Filter (title_path, title) }, { title_path });
    assert (summary.length == 1 && summary[0].get (0) == title && summary[0].get_integer (1) == 2);
    assert (summary[0].get_integer (2) == 3 && summary[0].get_integer (3) == 2);
    int64 kept = 0;
    db.transaction (connection => {
        kept = records.insert (connection, { "Conservé" });
        try {
            connection.transaction (nested => {
                records.insert (nested, { "Annulé, intérieur" });
                throw new DatabaseError.INVALID_VALUE ("Annuler le point de sauvegarde");
            });
        } catch (DatabaseError.INVALID_VALUE expected) {}
    });
    try {
        db.transaction (connection => {
            records.insert (connection, { "Annulé, extérieur" });
            throw new DatabaseError.INVALID_VALUE ("Annuler l’ensemble");
        });
    } catch (DatabaseError.INVALID_VALUE expected) {}
    assert (records.list_where (db, { new Filter.like ("title", "Annulé%") }).length == 0);
    assert (records.remove (db, kept));

    foreach (string invalid in new string[] { "", "unknown", "unknown.title", "priority.title",
                                             "record_id.unknown", "record_id.", "record_id.title.id" }) {
        try {
            items.list_related (db, { invalid });
            Test.fail ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            items.list_related (db, {}, 5, 0, { new EqualFilter (invalid, title) });
            Test.fail ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            items.list_related (db, {}, 5, 0, {}, invalid);
            Test.fail ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
    }
    try {
        items.list (db, 5, 0, matches);
        Test.fail ();
    } catch (DatabaseError.INVALID_VALUE expected) {
    }
}

private void check_nested_relations (Database db) throws DatabaseError {
    var organizations = new Model ("organizations", "Organisations", { new TextField ("name", "Nom") });
    var projects = new Model.with_fields ("projects", "Projets", {
        new TextField ("name", "Nom"),
        new ForeignKey ("organization_id", "Organisation", organizations, true)
    });
    var tasks = new Model.with_fields ("tasks", "Tâches", {
        new TextField ("title", "Titre"),
        new ForeignKey ("project_id", "Projet", projects, true),
        new ForeignKey ("backup_project_id", "Projet de secours", projects, true)
    });
    const string name_path = "project_id.organization_id.name";
    const string project_path = "project_id.name";
    const string organization_id_path = "project_id.organization_id.id";
    const string organization_name = "O'Reilly & fils";

    // With no tables yet, even a query that returned no rows would fail in SQL.
    foreach (string invalid in new string[] { ".organization_id.name", "project_id..name",
                                             "project_id.organization_id.", "project_id.missing.name",
                                             "project_id.organization_id.missing", "project_id.name.id",
                                             "project_id.organization_id.id.name" }) {
        try {
            tasks.list_related (db, { name_path, invalid });
            assert_not_reached ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            tasks.list_related (db, { name_path }, 5, 0, { new EqualFilter (invalid, organization_name) });
            assert_not_reached ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
        try {
            tasks.list_related (db, { project_path }, 5, 0, {}, invalid);
            assert_not_reached ();
        } catch (DatabaseError.INVALID_VALUE expected) {
        }
    }

    db.migrate ({ organizations.create_table (1), projects.create_table (2), tasks.create_table (3) });
    string first_org = organizations.insert (db, { organization_name }).to_string ();
    string second_org = organizations.insert (db, { organization_name }).to_string ();
    string other_org = organizations.insert (db, { "Atelier" }).to_string ();
    string first_project = projects.insert (db, { "Refonte", first_org }).to_string ();
    string second_project = projects.insert (db, { "Catalogue", second_org }).to_string ();
    string other_project = projects.insert (db, { "Prototype", other_org }).to_string ();
    string independent = projects.insert (db, { "Projet indépendant", null }).to_string ();
    int64 first = tasks.insert (db, { "Maquette", first_project, other_project });
    int64 second = tasks.insert (db, { "Plan", second_project, null });
    int64 other = tasks.insert (db, { "Essai", other_project, first_project });
    int64 no_project = tasks.insert (db, { "À planifier", null, first_project });
    int64 no_org = tasks.insert (db, { "À rattacher", independent, null });

    var all = tasks.list_related (db, { name_path, project_path, organization_id_path,
                                      "backup_project_id.organization_id.name" }, 5, 0, {}, name_path, false);
    assert (all.length == 5 && all[0].get_integer (0) == other && all[0].get (4) == "Atelier");
    assert (all[1].get_integer (0) == second && all[1].get (4) == organization_name);
    assert (all[1].get (5) == "Catalogue" && all[1].get (6) == second_org && all[1].get (7) == null);
    assert (all[2].get_integer (0) == first && all[2].get (6) == first_org && all[2].get (7) == "Atelier");
    assert (all[3].get_integer (0) == no_org && all[3].get (4) == null);
    assert (all[3].get (5) == "Projet indépendant" && all[3].get (6) == null);
    assert (all[4].get_integer (0) == no_project && all[4].get (4) == null);
    assert (all[4].get (5) == null && all[4].get (6) == null && all[4].get (7) == organization_name);

    EqualFilter[] matches = { new EqualFilter (name_path, organization_name) };
    var page_one = tasks.list_related (db, { name_path }, 1, 0, matches, name_path, false);
    var page_two = tasks.list_related (db, { name_path }, 1, 1, matches, name_path, false);
    assert (page_one.length == 1 && page_one[0].get_integer (0) == second);
    assert (page_two.length == 1 && page_two[0].get_integer (0) == first);
    assert (tasks.list_related (db, { name_path }, 1, 2, matches, name_path, false).length == 0);

    var missing = tasks.list_related (db, {}, 5, 0, { new EqualFilter (name_path, null) });
    assert (missing.length == 2 && missing[0].get_integer (0) == no_org && missing[1].get_integer (0) == no_project);
    var by_id = tasks.list_related (db, {}, 5, 0, { new EqualFilter (organization_id_path, first_org) });
    assert (by_id.length == 1 && by_id[0].get_integer (0) == first);
    var sorted = tasks.list_related (db, {}, 5, 0, {}, name_path);
    assert (sorted.length == 5 && sorted[0].get_integer (0) == second && sorted[1].get_integer (0) == first);
    assert (sorted[2].get_integer (0) == other && sorted[3].get_integer (0) == no_org
        && sorted[4].get_integer (0) == no_project);
}

private void many_to_many (Database db, Model items, Migration[] previous, int64 first, int64 second)
                          throws DatabaseError {
    var tags = new Model ("tags", "Tags", { new TextField ("name", "Name") });
    var relation = new ManyToMany ("item_tags", items, tags);
    Migration[] changes = { previous[0], previous[1], previous[2], previous[3],
        tags.create_table (5), relation.create_table (6) };
    db.migrate (changes);
    db.migrate (changes);
    assert (items.list (db).length == 5 && relation.list (db, first).length == 0);

    int64 red = tags.insert (db, { "Rouge" });
    int64 blue = tags.insert (db, { "Bleu" });
    assert (relation.add (db, first, red));
    assert (!relation.add (db, first, red));
    try {
        db.query ("INSERT INTO item_tags (source_id, target_id) VALUES ($1, $2)",
            { first.to_string (), red.to_string () });
        Test.fail ();
    } catch (DatabaseError.CONSTRAINT expected) {
    }
    try {
        db.query ("INSERT INTO item_tags (source_id, target_id) VALUES ($1, $2)",
            { int64.MAX.to_string (), red.to_string () });
        Test.fail ();
    } catch (DatabaseError.CONSTRAINT expected) {
    }
    try {
        relation.add (db, first, int64.MAX);
        Test.fail ();
    } catch (DatabaseError.CONSTRAINT expected) {
    }
    try {
        relation.replace (db, int64.MAX, {});
        Test.fail ();
    } catch (DatabaseError.CONSTRAINT expected) {
    }
    try {
        relation.replace (db, first, { blue, int64.MAX });
        Test.fail ();
    } catch (DatabaseError.CONSTRAINT expected) {
    }
    var kept = relation.list (db, first);
    assert (kept.length == 1 && kept[0].get_integer (0) == red);
    db.query ("BEGIN");
    try {
        relation.replace (db, first, {});
        Test.fail ();
    } catch (DatabaseError.QUERY expected) {
    }
    db.query ("ROLLBACK");
    assert (relation.list (db, first).length == 1);
    relation.replace (db, first, { blue, red, red });
    assert (relation.add (db, second, red));
    var batch = relation.list_batch (db, { second, first, first, int64.MAX });
    assert (batch.length == 3 && batch[0].get_integer (0) == first && batch[0].get (2) == "Rouge");
    assert (batch[1].get_integer (1) == blue && batch[2].get_integer (0) == second);
    assert (relation.list_batch (db, {}).length == 0);
    assert (relation.list (db, int64.MAX).length == 0);

    MembershipFilter[] membership = { new MembershipFilter (relation, red) };
    var first_page = items.list_with_memberships (db, membership, { "record_id.title" }, 1, 0,
        { new EqualFilter ("record_id.id", null) }, "record_id.title");
    var next_page = items.list_with_memberships (db, membership, {}, 1, 1, {}, "record_id.title");
    assert (first_page.length == 1 && first_page[0].get_integer (0) == second);
    assert (next_page.length == 1 && next_page[0].get_integer (0) == first);
    assert (items.list_with_memberships (db, membership, {}, 1, 2).length == 0);
    var filtered = items.list_with_memberships_where (db, membership, {}, 5, 0,
        { new Filter.compare ("done", FilterOperator.NOT_EQUAL, "1") });
    assert (filtered.length == 1 && filtered[0].get_integer (0) == first);
    assert (items.list_with_memberships (db, { new MembershipFilter (relation, red),
                                             new MembershipFilter (relation, blue) }).length == 1);
    assert (items.list_with_memberships (db, {}).length == 5);

    assert (relation.remove (db, second, red));
    assert (!relation.remove (db, second, red));
    assert (!relation.remove (db, second, int64.MAX));
    assert (relation.add (db, second, blue));
    assert (items.remove (db, second));
    assert (relation.list (db, second).length == 0 && tags.list (db).length == 2);
    assert (tags.remove (db, red));
    assert (items.list (db).length == 4 && relation.list (db, first).length == 1);
    assert (db.query ("SELECT target_id FROM item_tags")[0].get_integer (0) == blue);
    relation.replace (db, first, {});
    assert (db.query ("SELECT source_id FROM item_tags").length == 0);
}

private void account_sessions (Database db) throws Error {
    var auth = new AuthStore (db);
    const string password = "Un été pour Vala !";
    auth.bootstrap_admin ("admin", password);
    try {
        auth.bootstrap_admin ("autre-admin", password);
        Test.fail ();
    } catch (AuthError.CONFLICT expected) {
    }
    auth.create_account ("lecteur", password);
    var hashes = db.query ("SELECT password_hash FROM vr_accounts ORDER BY username");
    assert (hashes.length == 2);
    assert (hashes[0].get (0) != password && hashes[0].get (0) != hashes[1].get (0));
    assert (auth.sign_in ("lecteur", "mauvais mot de passe") == null);
    assert (auth.sign_in ("inconnu", password) == null);

    var admin_token = auth.sign_in ("admin", password);
    assert (admin_token != null && auth.find_session (admin_token).allows ("items.delete"));
    var token = auth.sign_in ("lecteur", password);
    assert (token != null && !auth.find_session (token).allows ("items.view"));
    var stored = db.query ("SELECT token_hash FROM vr_sessions WHERE username = 'lecteur'");
    assert (stored[0].get (0) == Checksum.compute_for_string (ChecksumType.SHA256, token));
    auth.set_permission ("lecteur", "items.view", true);
    assert (auth.find_session (token).allows ("items.view"));
    assert (!auth.find_session (token).allows ("items.delete"));
    auth.set_permission ("lecteur", "items.view", false);
    assert (!auth.find_session (token).allows ("items.view"));
    auth.sign_out (token);
    assert (auth.find_session (token) == null);
    assert (auth.find_session (admin_token) != null);
    db.query ("UPDATE vr_sessions SET expires_at = 0");
    assert (auth.find_session (admin_token) == null);
}

private void public_account_migration (Database db) throws Error {
    const string email = "camille@example.test";
    const string password = "Un été pour Vala !";
    db.migrate ({ AuthStore.migration (1) });
    var admin = new AuthStore (db);
    admin.bootstrap_admin ("camille", password);
    string? admin_token = admin.sign_in ("camille", password);
    assert (admin_token != null);

    db.migrate ({ AuthStore.migration (1), PublicAccountStore.migration (2) });
    var accounts = new PublicAccountStore (db);
    assert (accounts.register (email, password));
    string? session = accounts.sign_in (email, password);
    assert (session != null);
    assert (admin.find_session (session) == null && accounts.find_session (admin_token) == null);
    var stored = db.query ("SELECT token_hash FROM vr_public_sessions");
    assert (stored[0].get (0) == Checksum.compute_for_string (ChecksumType.SHA256, session));

    string? verification = accounts.issue_verification (session);
    assert (verification != null);
    stored = db.query ("SELECT verification_hash FROM vr_public_accounts");
    assert (stored[0].get (0) == Checksum.compute_for_string (ChecksumType.SHA256, verification));
    db.query ("UPDATE vr_public_accounts SET verification_expires = 0");
    assert (!accounts.verify_email (session, verification));
    verification = accounts.issue_verification (session);
    assert (verification != null && accounts.verify_email (session, verification));
    assert (!accounts.verify_email (session, verification));

    string? reset = accounts.issue_reset (email);
    assert (reset != null);
    stored = db.query ("SELECT reset_hash FROM vr_public_accounts");
    assert (stored[0].get (0) == Checksum.compute_for_string (ChecksumType.SHA256, reset));
    db.query ("UPDATE vr_public_accounts SET reset_expires = 0");
    assert (!accounts.reset_password (reset, "autre mot de passe"));
    assert (accounts.find_session (session).email_verified);
    db.query ("UPDATE vr_public_sessions SET expires_at = 0");
    assert (accounts.find_session (session) == null);
    assert (admin.find_session (admin_token).allows ("items.delete"));
}

private async void cache_round_trip (uint16 port) throws Error {
    var redis = new RedisClient ("127.0.0.1", port);
    string key = Uuid.string_random ();
    string value = "été\r\nVala";
    assert ((yield redis.cache_get (key)) == null);
    yield redis.cache_set (key, value, 2);
    assert ((yield redis.cache_get (key)) == value);
}

private void redis_cache () {
    string? configured_port = Environment.get_variable ("VR_TEST_REDIS_PORT");
    int port;
    if (configured_port == null) {
        Test.skip ("VR_TEST_REDIS_PORT absent");
        return;
    }
    if (!int.try_parse (configured_port, out port) || port < 1 || port > 65535) {
        Test.fail_printf ("VR_TEST_REDIS_PORT invalide");
        return;
    }
    var loop = new MainLoop ();
    cache_round_trip.begin ((uint16) port, (source, result) => {
        try { cache_round_trip.end (result); }
        catch (Error error) { Test.fail_printf ("%s", error.message); }
        loop.quit ();
    });
    loop.run ();
}

private class LifecycleTracker : Object {
    public int mounts;
    public int unmounts;
    public string log = "";
}

private class KeyedItem : Component {
    public string label;
    public int target;
    public int count;
    private LifecycleTracker tracker;
    public signal void changed ();

    public KeyedItem (string label, int target, LifecycleTracker tracker) {
        this.label = label;
        this.target = target;
        this.tracker = tracker;
    }

    public override void on_mount () {
        tracker.mounts++;
        tracker.log += "+%s;".printf (label);
    }

    public override void on_unmount () {
        tracker.unmounts++;
        tracker.log += "-%s;".printf (label);
    }

    public void update_target (int next_target) {
        if (target == next_target)
            return;
        target = next_target;
        request_render ();
    }

    public override string render () {
        return "<p>%s:%d/%d</p>".printf (label, count, target);
    }

    public override bool dispatch (int event_id) {
        if (event_id == 1) {
            count++;
            changed ();
            return true;
        }
        return false;
    }
}

private class KeyedSpec : Object {
    public string key;
    public string label;
    public int target;
    public weak KeyedItem? mounted;

    public KeyedSpec (string key, string label, int target) {
        this.key = key;
        this.label = label;
        this.target = target;
    }
}

private class KeyedContainer : Component {
    public GenericArray<KeyedSpec> specs = new GenericArray<KeyedSpec> ();
    private LifecycleTracker tracker;

    public KeyedContainer (LifecycleTracker tracker) {
        this.tracker = tracker;
        specs.add (new KeyedSpec ("carnets", "Carnets", 3));
        specs.add (new KeyedSpec ("stylos", "Stylos", 2));
    }

    public override void on_mount () {
        tracker.mounts++;
        tracker.log += "+parent;";
    }

    public override void on_unmount () {
        tracker.unmounts++;
        tracker.log += "-parent;";
    }

    public override string render () {
        int sum = 0;
        for (uint i = 0; i < specs.length; i++)
            if (specs[i].mounted != null)
                sum += specs[i].mounted.count;
        return "<div>total:%d</div>".printf (sum);
    }

    public override ValaReborn.Mount[]? get_children () {
        var result = new ValaReborn.Mount[specs.length];
        for (uint i = 0; i < specs.length; i++) {
            var spec = specs[i];
            result[i] = new ValaReborn.Mount.keyed (spec.key, () => {
                var item = new KeyedItem (spec.label, spec.target, tracker);
                item.changed.connect (() => request_render ());
                spec.mounted = item;
                return item;
            }, existing => {
                var item = (KeyedItem) existing;
                spec.mounted = item;
                item.update_target (spec.target);
            });
        }
        return result;
    }

    public override bool dispatch (int event_id) {
        switch (event_id) {
            case 1: // Insert at head
                specs.insert (0, new KeyedSpec ("classeurs", "Classeurs", 4));
                return true;
            case 2: // Reverse order
                for (uint i = 0; i < specs.length / 2; i++) {
                    uint j = specs.length - 1 - i;
                    var tmp = specs[i];
                    specs[i] = specs[j];
                    specs[j] = tmp;
                }
                return true;
            case 3: // Remove first item
                if (specs.length > 0)
                    specs.remove_index (0);
                return true;
            case 4: // Update parameter of "stylos" without remounting
                for (uint i = 0; i < specs.length; i++)
                    if (specs[i].key == "stylos")
                        specs[i].target += 2;
                return true;
            default:
                return false;
        }
    }
}

private class InvalidDynamicContainer : Component {
    private bool duplicate;

    public InvalidDynamicContainer (bool duplicate) {
        this.duplicate = duplicate;
    }

    public override string render () { return "<div/>"; }

    public override ValaReborn.Mount[]? get_children () {
        if (!duplicate)
            return { new ValaReborn.Mount (new TestComponent ()) };
        var a = new ValaReborn.Mount (new TestComponent ());
        a.key = "same";
        var b = new ValaReborn.Mount (new TestComponent ());
        b.key = "same";
        return { a, b };
    }
}

private async void keyed_round_trip () throws Error {
    var tracker = new LifecycleTracker ();
    var app = new ValaReborn.Application ();
    app.add_page ("/bad-key/", "Bad", () => {
        var m = new ValaReborn.Mount (new TestComponent ());
        m.key = "bad key!";
        return m;
    }, RenderMode.STATIC, true);
    try {
        app.export_static (".");
        assert_not_reached ();
    } catch (RenderError.INVALID_KEY expected) {}

    app.add_page ("/bad-key/", "Missing", () => new ValaReborn.Mount (new InvalidDynamicContainer (false)),
        RenderMode.STATIC, true);
    try {
        app.export_static (".");
        assert_not_reached ();
    } catch (RenderError.INVALID_KEY expected) {}

    app.add_page ("/bad-key/", "Duplicate", () => new ValaReborn.Mount (new InvalidDynamicContainer (true)),
        RenderMode.STATIC, true);
    try {
        app.export_static (".");
        assert_not_reached ();
    } catch (RenderError.INVALID_KEY expected) {}

    var live = new ValaReborn.Application ();
    live.add_page ("/keyed/", "Keyed", () =>
        new ValaReborn.Mount (new KeyedContainer (tracker), RenderMode.INTERACTIVE_SERVER));
    var listener = new SocketListener ();
    uint16 port = listener.add_any_inet_port (null);
    listener.close ();
    live.listen (port);
    string origin = "http://127.0.0.1:%u".printf (port);
    var client = new Soup.Session ();
    client.timeout = 3;

    var get_msg = new Soup.Message ("GET", origin + "/keyed/");
    var bytes = yield client.send_and_read_async (get_msg, Priority.DEFAULT, null);
    assert_cmpuint (get_msg.status_code, CompareOperator.EQ, 200);
    string html = (string) bytes.get_data ();
    assert ("data-vr-key=\"carnets\"" in html && "data-vr-key=\"stylos\"" in html);
    assert_cmpint (tracker.mounts, CompareOperator.EQ, 3);
    assert_cmpint (tracker.unmounts, CompareOperator.EQ, 0);

    MatchInfo match;
    assert (new Regex ("data-vr-ticket=\"([^\"]+)\"").match (html, 0, out match));
    string ticket = match.fetch (1);

    var ws_msg = new Soup.Message ("GET", "ws://127.0.0.1:%u/_vr/socket?%s".printf (port, ticket));
    ws_msg.request_headers.append ("Origin", origin);
    var ws = yield client.websocket_connect_async (ws_msg, null, null, Priority.DEFAULT, null);
    var frames = new Queue<string> ();
    ws.message.connect ((type, data) => {
        frames.push_tail (((string) data.get_data ()).substring (0, (long) data.get_size ()));
    });

    // Helper: wait until at least N frames arrive.
    // Pack Carnets (id=2) twice and Stylos (id=3) once.
    ws.send_text ("2:1");
    ws.send_text ("2:1");
    ws.send_text ("3:1");
    int64 deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (frames.length < 6 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (frames.length, CompareOperator.EQ, 6);
    frames.clear ();

    // 1. Insert "classeurs" at index 0 (parent id=1, event=1).
    ws.send_text ("1:1");
    deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (frames.length < 2 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (frames.length, CompareOperator.EQ, 2);
    string parent_view = frames.pop_head ();
    string insert_patch = frames.pop_head ();
    assert (parent_view == "1\n<div>total:3</div>");
    assert (insert_patch.has_prefix ("children\n"));
    assert ("\"order\":[4,2,3]" in insert_patch);
    assert ("\"removed\":[]" in insert_patch);
    assert ("data-vr-key=\\\"classeurs\\\"" in insert_patch);
    assert_cmpint (tracker.mounts, CompareOperator.EQ, 4);
    assert_cmpint (tracker.unmounts, CompareOperator.EQ, 0);

    // 2. Permute / reverse order (parent id=1, event=2): zero mounts/unmounts!
    ws.send_text ("1:2");
    deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (frames.length < 2 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (frames.length, CompareOperator.EQ, 2);
    frames.pop_head ();
    string reverse_patch = frames.pop_head ();
    assert ("\"order\":[3,2,4]" in reverse_patch);
    assert ("\"added\":[]" in reverse_patch && "\"removed\":[]" in reverse_patch);
    assert_cmpint (tracker.mounts, CompareOperator.EQ, 4);
    assert_cmpint (tracker.unmounts, CompareOperator.EQ, 0);

    // 3. Update "stylos" target via Mount.keyed updater (parent id=1, event=4): no remount, state preserved!
    ws.send_text ("1:4");
    deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (frames.length < 2 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (frames.length, CompareOperator.EQ, 2);
    frames.pop_head ();
    string updated_stylos = frames.pop_head ();
    assert (updated_stylos == "3\n<p>Stylos:1/4</p>");
    assert_cmpint (tracker.mounts, CompareOperator.EQ, 4);
    assert_cmpint (tracker.unmounts, CompareOperator.EQ, 0);

    // 4. Remove first item ("stylos", id=3) (parent id=1, event=3): only Stylos unmounted, Carnets keeps 2!
    ws.send_text ("1:3");
    deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (frames.length < 2 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (frames.length, CompareOperator.EQ, 2);
    assert (frames.pop_head () == "1\n<div>total:2</div>");
    string remove_patch = frames.pop_head ();
    assert ("\"order\":[2,4]" in remove_patch && "\"removed\":[3]" in remove_patch);
    assert_cmpint (tracker.unmounts, CompareOperator.EQ, 1);
    assert ("-Stylos;" in tracker.log);

    // Clicking removed id=3 must be ignored; clicking Carnets (id=2) increments 2 -> 3.
    ws.send_text ("3:1");
    ws.send_text ("2:1");
    deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (frames.length < 2 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (frames.length, CompareOperator.EQ, 2);
    assert (frames.pop_head () == "2\n<p>Carnets:3/3</p>");
    assert (frames.pop_head () == "1\n<div>total:3</div>");

    // 5. Close circuit: all remaining mounted components (parent, Carnets, Classeurs) unmount cleanly.
    ws.close (Soup.WebsocketCloseCode.NORMAL, null);
    deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (tracker.unmounts < 4 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpint (tracker.mounts, CompareOperator.EQ, 4);
    assert_cmpint (tracker.unmounts, CompareOperator.EQ, 4);
}

private void keyed_reconciliation () {
    var loop = new MainLoop ();
    keyed_round_trip.begin ((source, result) => {
        try { keyed_round_trip.end (result); }
        catch (Error error) { Test.fail_printf ("%s", error.message); }
        loop.quit ();
    });
    loop.run ();
}

private class AsyncChild : Component {
    public string label;
    public bool loaded;
    public bool cancelled;

    public AsyncChild (string label) {
        this.label = label;
    }

    public override async void on_mount_async (Cancellable cancellable) {
        Timeout.add (40, () => {
            on_mount_async.callback ();
            return Source.REMOVE;
        });
        yield;
        if (cancellable.is_cancelled ()) {
            cancelled = true;
            return;
        }
        loaded = true;
        request_render ();
    }

    public override string render () {
        return "<p>%s:%s</p>".printf (label, loaded ? "ready" : "loading");
    }
}

private class AsyncParent : Component {
    public bool loaded;
    public bool include_child;
    public AsyncChild? child;
    public bool cancelled;
    private uint delay_ms;

    public AsyncParent (uint delay_ms = 20) {
        this.delay_ms = delay_ms;
    }

    public override async void on_mount_async (Cancellable cancellable) {
        Timeout.add (delay_ms, () => {
            on_mount_async.callback ();
            return Source.REMOVE;
        });
        yield;
        if (cancellable.is_cancelled ()) {
            cancelled = true;
            return;
        }
        loaded = true;
        include_child = true;
        request_render ();
    }

    public override ValaReborn.Mount[]? get_children () {
        if (!include_child)
            return new ValaReborn.Mount[0];
        return {
            new ValaReborn.Mount.keyed ("c1", () => {
                child = new AsyncChild ("Enfant");
                return child;
            })
        };
    }

    public override string render () {
        return "<h1>%s</h1>".printf (loaded ? "Chargé" : "Attente");
    }
}

private async void async_mount_round_trip () throws Error {
    AsyncParent? live = null;
    AsyncParent? aborted = null;
    var app = new ValaReborn.Application ();
    app.add_page ("/async/", "Async", () => {
        live = new AsyncParent (15);
        return new ValaReborn.Mount (live, RenderMode.INTERACTIVE_SERVER);
    });
    app.add_page ("/async-cancel/", "Cancel", () => {
        aborted = new AsyncParent (60);
        return new ValaReborn.Mount (aborted, RenderMode.INTERACTIVE_SERVER);
    });
    var listener = new SocketListener ();
    uint16 port = listener.add_any_inet_port (null);
    listener.close ();
    app.listen (port);

    var session = new Soup.Session ();
    var get_msg = new Soup.Message ("GET", "http://127.0.0.1:%u/async/".printf (port));
    var body = yield session.send_and_read_async (get_msg, Priority.DEFAULT, null);
    string html = (string) body.get_data ();
    assert ("<h1>Attente</h1>" in html);
    MatchInfo match;
    assert (new Regex ("data-vr-ticket=\"([^\"]+)\"").match (html, 0, out match));
    string ticket = match.fetch (1);

    var ws_msg = new Soup.Message ("GET", "http://127.0.0.1:%u/_vr/socket?%s".printf (port, ticket));
    var ws = yield session.websocket_connect_async (ws_msg, "http://127.0.0.1:%u".printf (port), null, Priority.DEFAULT, null);
    var frames = new Queue<string> ();
    ws.message.connect ((type, data) => {
        frames.push_tail (((string) data.get_data ()).substring (0, (long) data.get_size ()));
    });

    // Expect: parent updated view, dynamic child patch, then child's own async loaded view!
    int64 deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (frames.length < 3 && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert_cmpuint (frames.length, CompareOperator.EQ, 3);
    assert (frames.pop_head () == "1\n<h1>Chargé</h1>");
    string patch = frames.pop_head ();
    assert (patch.has_prefix ("children\n") && "Enfant:loading" in patch);
    assert (frames.pop_head () == "2\n<p>Enfant:ready</p>");
    assert (live.loaded && live.child != null && live.child.loaded && !live.cancelled);
    ws.close (Soup.WebsocketCloseCode.NORMAL, null);

    // Verify cancellation on early circuit close before on_mount_async completes.
    var cancel_get = new Soup.Message ("GET", "http://127.0.0.1:%u/async-cancel/".printf (port));
    var cancel_body = yield session.send_and_read_async (cancel_get, Priority.DEFAULT, null);
    assert (new Regex ("data-vr-ticket=\"([^\"]+)\"").match ((string) cancel_body.get_data (), 0, out match));
    var cancel_ws_msg = new Soup.Message ("GET", "http://127.0.0.1:%u/_vr/socket?%s".printf (port, match.fetch (1)));
    var cancel_ws = yield session.websocket_connect_async (cancel_ws_msg, "http://127.0.0.1:%u".printf (port), null,
        Priority.DEFAULT, null);
    cancel_ws.close (Soup.WebsocketCloseCode.NORMAL, null);
    deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
    while (!aborted.cancelled && get_monotonic_time () < deadline)
        yield pool_tick ();
    assert (aborted.cancelled && !aborted.loaded);
}

private void async_mount () {
    var loop = new MainLoop ();
    async_mount_round_trip.begin ((source, result) => {
        try { async_mount_round_trip.end (result); }
        catch (Error error) { Test.fail_printf ("%s", error.message); }
        loop.quit ();
    });
    loop.run ();
}

private void forms_memory_and_field_validation () {
    var schema = new FormSchema ();
    schema.add_text ("title", "Titre", 10);
    schema.add_integer ("qty", "Quantité");
    schema.add_boolean ("urgent", "Suivi");
    schema.add_text ("note", "Note", 20, true);

    string? normalized;
    assert (schema.validate_field ("title", "   ", out normalized) != null);
    assert (normalized == null);
    assert (schema.validate_field ("title", "  Carnet  ", out normalized) == null);
    assert (normalized == "Carnet");
    assert (schema.validate_field ("qty", "abc", out normalized) != null);
    assert (schema.validate_field ("qty", " 42 ", out normalized) == null && normalized == "42");
    assert (schema.validate_field ("note", "", out normalized) == null && normalized == null);

    var data = new FormData.memory ();
    data.set_value ("title", "Carnet");
    data.set_value ("qty", "3");
    data.set_value ("urgent", "1");
    data.set_value ("note", "");
    var result = schema.bind (data);
    assert (result.valid);
    assert (result.value ("title") == "Carnet");
    assert (result.integer ("qty") == 3);
    assert (result.boolean ("urgent") == true);
    assert (result.value ("note") == null);
    assert_cmpint (result.get_form_errors ().length, CompareOperator.EQ, 0);
}

private void forms_cross_field_rules () {
    var schema = new FormSchema ();
    schema.add_text ("secret", "Mot de passe", 80);
    schema.add_text ("secret_confirm", "Confirmation", 80);
    schema.add_integer ("min_price", "Prix minimum");
    schema.add_integer ("max_price", "Prix maximum");
    schema.add_boolean ("notify", "Notification");
    schema.add_text ("email", "Adresse", 120, true);

    // 1. Confirmation rule targeting a specific field.
    schema.add_rule (res => {
        string? s = res.value ("secret");
        string? c = res.value ("secret_confirm");
        if (s != null && c != null && s != c)
            res.set_field_error ("secret_confirm", "Les deux valeurs ne correspondent pas.");
    });
    // 2. Bounds comparison rule adding a global form error.
    schema.add_rule (res => {
        int64? lo = res.integer ("min_price");
        int64? hi = res.integer ("max_price");
        if (lo != null && hi != null && lo > hi)
            res.add_form_error ("Le prix minimum dépasse le prix maximum.");
    });
    // 3. Mutually dependent fields rule adding a second global form error.
    schema.add_rule (res => {
        if (res.boolean ("notify") == true && res.value ("email") == null && res.field_error ("email") == null)
            res.add_form_error ("Renseignez une adresse lorsque la notification est activée.");
    });

    // In-memory FormData: multiple rules trigger together (targeted + 2 global errors).
    var mem_bad = new FormData.memory ();
    mem_bad.set_value ("secret", "alpha123");
    mem_bad.set_value ("secret_confirm", "beta123");
    mem_bad.set_value ("min_price", "50");
    mem_bad.set_value ("max_price", "20");
    mem_bad.set_value ("notify", "1");
    mem_bad.set_value ("email", "");
    var r_bad = schema.bind (mem_bad);
    assert_false (r_bad.valid);
    assert_cmpstr (r_bad.field_error ("secret_confirm"), CompareOperator.EQ,
        "Les deux valeurs ne correspondent pas.");
    assert_null (r_bad.value ("secret_confirm"));
    assert_cmpstr (r_bad.form_error, CompareOperator.EQ, "Le prix minimum dépasse le prix maximum.");
    string[] globals = r_bad.get_form_errors ();
    assert_cmpint (globals.length, CompareOperator.EQ, 2);
    assert_cmpstr (globals[0], CompareOperator.EQ, "Le prix minimum dépasse le prix maximum.");
    assert_cmpstr (globals[1], CompareOperator.EQ,
        "Renseignez une adresse lorsque la notification est activée.");

    // Backwards-compatible form_error setter replaces global errors; null clears them.
    r_bad.form_error = "Remplacement";
    assert_cmpint (r_bad.get_form_errors ().length, CompareOperator.EQ, 1);
    assert_cmpstr (r_bad.form_error, CompareOperator.EQ, "Remplacement");
    r_bad.form_error = null;
    assert_cmpint (r_bad.get_form_errors ().length, CompareOperator.EQ, 0);
    assert_null (r_bad.form_error);
    assert_false (r_bad.valid); // secret_confirm field error still present.

    // Valid in-memory submission passes all cross-field rules.
    var mem_ok = new FormData.memory ();
    mem_ok.set_value ("secret", "alpha123");
    mem_ok.set_value ("secret_confirm", "alpha123");
    mem_ok.set_value ("min_price", "20");
    mem_ok.set_value ("max_price", "50");
    mem_ok.set_value ("notify", "1");
    mem_ok.set_value ("email", "alice@example.test");
    var r_ok = schema.bind (mem_ok);
    assert_true (r_ok.valid);
    assert_cmpint (r_ok.get_form_errors ().length, CompareOperator.EQ, 0);

    // Identical behavior across URL_ENCODED, JSON and MULTIPART over HTTP.
    var app = new ValaReborn.Application ();
    try {
        app.add_route ("/check-form/", { "POST" }, request => {
            uint status;
            var data = FormData.read_with_encodings (request.message,
                FormEncoding.URL_ENCODED | FormEncoding.JSON | FormEncoding.MULTIPART, out status);
            if (data == null) {
                request.message.set_status (status, null);
                return;
            }
            var res = schema.bind (data);
            if (res.valid) {
                request.respond (200, "text/plain; charset=utf-8", "OK");
                return;
            }
            var summary = new StringBuilder ();
            if (res.field_error ("secret_confirm") != null)
                summary.append ("field:" + res.field_error ("secret_confirm") + "\n");
            foreach (string err in res.get_form_errors ())
                summary.append ("global:" + err + "\n");
            request.respond (422, "text/plain; charset=utf-8", summary.str);
        });
        var server = new ValaReborn.Testing.TestServer (app);
        try {
            var client = server.client ();
            var url_bad = client.post_form ("/check-form/", {
                "secret", "abc", "secret_confirm", "xyz",
                "min_price", "90", "max_price", "10",
                "notify", "1", "email", ""
            });
            assert_cmpuint (url_bad.status, CompareOperator.EQ, 422);
            assert_true ("field:Les deux valeurs ne correspondent pas." in url_bad.body);
            assert_true ("global:Le prix minimum dépasse le prix maximum." in url_bad.body);
            assert_true ("global:Renseignez une adresse lorsque la notification est activée." in url_bad.body);

            var json_bad = client.post_text ("/check-form/",
                "{\"secret\":\"abc\",\"secret_confirm\":\"xyz\",\"min_price\":90,\"max_price\":10,\"notify\":true}",
                "application/json");
            assert_cmpuint (json_bad.status, CompareOperator.EQ, 422);
            assert_cmpstr (json_bad.body, CompareOperator.EQ, url_bad.body);

            var mp_bad = client.post_multipart ("/check-form/", {
                "secret", "abc", "secret_confirm", "xyz",
                "min_price", "90", "max_price", "10",
                "notify", "1"
            }, {});
            assert_cmpuint (mp_bad.status, CompareOperator.EQ, 422);
            assert_cmpstr (mp_bad.body, CompareOperator.EQ, url_bad.body);

            var json_ok = client.post_text ("/check-form/",
                "{\"secret\":\"abc\",\"secret_confirm\":\"abc\",\"min_price\":10,\"max_price\":90,\"notify\":false}",
                "application/json");
            assert_cmpuint (json_ok.status, CompareOperator.EQ, 200);
            assert_cmpstr (json_ok.body, CompareOperator.EQ, "OK");
        } finally {
            server.stop ();
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void check_composable_orm (Database db, bool postgres) throws DatabaseError {
    var projects = new Model.with_fields ("orm_projects", "Projets", {
        new TextField ("name", "Nom"),
        new IntegerField ("budget", "Budget"),
        new IntegerField ("spent", "Dépensé"),
        new IntegerField.optional ("tier", "Rang")
    });
    var tasks = new Model.with_fields ("orm_tasks", "Tâches", {
        new TextField ("title", "Titre"),
        new ForeignKey ("project_id", "Projet", projects, true),
        new IntegerField ("priority", "Priorité"),
        new BooleanField ("done", "Terminée")
    });
    var tags = new Model ("orm_tags", "Étiquettes", { new TextField ("name", "Nom") });
    var links = new ManyToMany ("orm_task_tags", tasks, tags);
    db.migrate ({
        projects.create_table (1),
        tasks.create_table (2),
        tags.create_table (3),
        links.create_table (4)
    });

    int64 alpha = projects.insert (db, { "Alpha", "100", "120", "2" });   // over budget
    int64 beta = projects.insert (db, { "Beta", "200", "150", "1" });     // under budget
    int64 gamma = projects.insert (db, { "Gamma", "50", "50", null });    // exact budget, null tier

    int64 t1 = tasks.insert (db, { "Audit Sécurité", alpha.to_string (), "10", "0" });
    int64 t2 = tasks.insert (db, { "Maquette UX", alpha.to_string (), "4", "1" });
    int64 t3 = tasks.insert (db, { "API Paiement", beta.to_string (), "8", "0" });
    int64 t4 = tasks.insert (db, { "Documentation", beta.to_string (), "2", "1" });
    int64 t5 = tasks.insert (db, { "Veille libre", null, "6", "0" });
    int64 urgent = tags.insert (db, { "Urgent" });
    links.add (db, t1, urgent);
    links.add (db, t3, urgent);

    // 1. Immutable Query branching + count / exists / first / page.
    var base_open = tasks.query ().filter (new Filter ("done", "0"));
    var high_open = base_open.filter (new Filter.compare ("priority", FilterOperator.GREATER_OR_EQUAL, "8"));
    assert (base_open.count (db) == 3);
    assert (high_open.count (db) == 2);
    assert (high_open.exists (db));
    assert (!base_open.filter (new Filter.compare ("priority", FilterOperator.GREATER, "99")).exists (db));
    var first_high = high_open.order ("priority", true).first (db);
    assert (first_high != null && first_high.get_integer (0) == t1);

    // 2. Column-to-column comparison (same table & cross-FK) + BETWEEN + ILIKE + NOT.
    var over_budget = projects.query ()
        .filter (new Filter.compare_columns ("spent", FilterOperator.GREATER, "budget"))
        .list (db);
    assert (over_budget.length == 1 && over_budget[0].get_integer (0) == alpha);

    var under_or_equal = projects.query ()
        .filter (new Filter.not (new Filter.compare_columns ("spent", FilterOperator.GREATER, "budget")))
        .order ("id", false)
        .list (db);
    assert (under_or_equal.length == 2 && under_or_equal[0].get_integer (0) == beta
        && under_or_equal[1].get_integer (0) == gamma);

    var mid_priority = tasks.query ()
        .filter (new Filter.between ("priority", "4", "8"))
        .order ("priority", false)
        .list (db);
    assert (mid_priority.length == 3 && mid_priority[0].get_integer (0) == t2
        && mid_priority[1].get_integer (0) == t5 && mid_priority[2].get_integer (0) == t3);

    var ci_match = tasks.query ()
        .filter (new Filter.ilike ("title", "%paiement%"))
        .list (db);
    assert (ci_match.length == 1 && ci_match[0].get_integer (0) == t3);

    // Cross-FK column comparison: tasks whose priority > project_id.tier (10>2, 4>2, 8>1, 2>1).
    var above_tier = tasks.query ()
        .filter (new Filter.compare_columns ("priority", FilterOperator.GREATER, "project_id.tier"))
        .order ("id", false)
        .list (db);
    assert (above_tier.length == 4);

    // 3. Controlled subqueries: IN subquery & correlated EXISTS (plus NOT EXISTS).
    var over_budget_query = projects.query ()
        .filter (new Filter.compare_columns ("spent", FilterOperator.GREATER, "budget"));
    var tasks_in_over_budget = tasks.query ()
        .filter (new Filter.in_subquery ("project_id", over_budget_query, "id"))
        .order ("id", false)
        .list (db);
    assert (tasks_in_over_budget.length == 2
        && tasks_in_over_budget[0].get_integer (0) == t1
        && tasks_in_over_budget[1].get_integer (0) == t2);

    var urgent_open_tasks = tasks.query ()
        .filter (new Filter ("done", "0"))
        .with_membership (links, urgent);
    var projects_with_urgent_open = projects.query ()
        .filter (new Filter.exists_subquery (urgent_open_tasks, "id", "project_id"))
        .order ("id", false)
        .list (db);
    assert (projects_with_urgent_open.length == 2
        && projects_with_urgent_open[0].get_integer (0) == alpha
        && projects_with_urgent_open[1].get_integer (0) == beta);

    var projects_without_urgent_open = projects.query ()
        .filter (new Filter.not (new Filter.exists_subquery (urgent_open_tasks, "id", "project_id")))
        .list (db);
    assert (projects_without_urgent_open.length == 1
        && projects_without_urgent_open[0].get_integer (0) == gamma);

    // 4. Compound multi-column sorting (with explicit NULLS FIRST vs NULLS LAST) & pagination.
    var sorted_nulls_first = projects.query ()
        .order_by ({ new SortOrder.asc ("tier", true), new SortOrder.asc ("name") })
        .list (db);
    assert (sorted_nulls_first.length == 3
        && sorted_nulls_first[0].get_integer (0) == gamma
        && sorted_nulls_first[1].get_integer (0) == beta
        && sorted_nulls_first[2].get_integer (0) == alpha);

    var page1 = tasks.query ().order_by ({ new SortOrder.asc ("done"), new SortOrder.desc ("priority") })
        .page (1, 2).list (db);
    var page2 = tasks.query ().order_by ({ new SortOrder.asc ("done"), new SortOrder.desc ("priority") })
        .page (2, 2).list (db);
    var page3 = tasks.query ().order_by ({ new SortOrder.asc ("done"), new SortOrder.desc ("priority") })
        .page (3, 2).list (db);
    assert (page1.length == 2 && page1[0].get_integer (0) == t1 && page1[1].get_integer (0) == t3);
    assert (page2.length == 2 && page2[0].get_integer (0) == t5 && page2[1].get_integer (0) == t2);
    assert (page3.length == 1 && page3[0].get_integer (0) == t4);

    // 5. Aggregates with HAVING, ORDER BY, LIMIT.
    var sum_priority = new Aggregate (AggregateFunction.SUM, "priority");
    var count_all = new Aggregate (AggregateFunction.COUNT);
    var agg = tasks.query ()
        .filter (new Filter.compare ("project_id", FilterOperator.NOT_EQUAL, null))
        .order ("project_id.name", false)
        .aggregate (db, { count_all, sum_priority }, { "project_id.name" }, {
            new HavingFilter (sum_priority, FilterOperator.GREATER, "12")
        });
    assert (agg.length == 1 && agg[0].get (0) == "Alpha"
        && agg[0].get_integer (1) == 2 && agg[0].get_integer (2) == 14);

    var avg_priority = new Aggregate (AggregateFunction.AVG, "priority");
    var agg_avg = tasks.query ()
        .filter (new Filter.compare ("project_id", FilterOperator.NOT_EQUAL, null))
        .order ("project_id.name", false)
        .aggregate (db, { count_all, avg_priority }, { "project_id.name" }, {
            new HavingFilter (avg_priority, FilterOperator.GREATER_OR_EQUAL, "6.5")
        });
    assert (agg_avg.length == 1 && agg_avg[0].get (0) == "Alpha");

    // 6. Negative validation tests.
    try {
        tasks.query ().filter (new Filter.compare_columns ("title", FilterOperator.EQUAL, "priority")).list (db);
        Test.fail ();
    } catch (DatabaseError.INVALID_VALUE expected) {}
    try {
        tasks.query ().filter (new Filter.in_subquery ("title", projects.query (), "id")).list (db);
        Test.fail ();
    } catch (DatabaseError.INVALID_VALUE expected) {}
    try {
        tasks.query ().page (0, 10);
        Test.fail ();
    } catch (DatabaseError.INVALID_VALUE expected) {}
    try {
        tasks.query ().aggregate (db, { count_all }, { "done" }, {
            new HavingFilter (count_all, FilterOperator.LIKE, "1%")
        });
        Test.fail ();
    } catch (DatabaseError.INVALID_VALUE expected) {}
}

private void check_migration_plans_and_backup (Database db, bool postgres) throws Error {
    var projects = new Model ("mp_projects", "Projets", { new TextField ("name", "Nom") });
    var tasks = new Model.with_fields ("mp_tasks", "Tâches", {
        new TextField ("title", "Titre"),
        new ForeignKey ("project_id", "Projet", projects)
    });
    var tags = new Model ("mp_tags", "Étiquettes", { new TextField ("name", "Nom") });
    var links = new ManyToMany ("mp_task_tags", tasks, tags);

    var m1 = projects.create_table (1).with_name ("create_projects")
        .with_rollback_schema ({ new SchemaOperation.drop_table ("mp_projects") });
    var m2 = tasks.create_table (2).with_name ("create_tasks").depends_on ({ 1 })
        .with_rollback_schema ({ new SchemaOperation.drop_table ("mp_tasks") });
    var m3 = new Migration.schema (3, {
        new SchemaOperation.create_table ("mp_tags", { new SchemaColumn.text ("name", 200) }),
        new SchemaOperation.create_many_to_many_table ("mp_task_tags", "mp_tasks", "mp_tags"),
        new SchemaOperation.add_nullable_text_column ("mp_tasks", "notes", 120)
    }).with_name ("add_tags_and_notes").depends_on ({ 2 }).with_rollback_schema ({
        new SchemaOperation.drop_column ("mp_tasks", "notes"),
        new SchemaOperation.drop_table ("mp_task_tags"),
        new SchemaOperation.drop_table ("mp_tags")
    });
    var m4 = new Migration.data (4, conn => {
        conn.query ("UPDATE mp_tasks SET notes = 'migré' WHERE notes IS NULL");
    }).with_name ("backfill_notes").depends_on ({ 3 }).with_rollback_data (conn => {
        conn.query ("UPDATE mp_tasks SET notes = NULL WHERE notes = 'migré'");
    });

    // Dependency topological sorting & cycle/missing rejection.
    Migration[] ordered = Migration.order_by_dependencies ({ m4, m2, m1, m3 });
    assert (ordered.length == 4 && ordered[0].version == 1 && ordered[1].version == 2
        && ordered[2].version == 3 && ordered[3].version == 4);
    try {
        var cyc_a = new Migration (1, {}).depends_on ({ 2 });
        var cyc_b = new Migration (2, {}).depends_on ({ 1 });
        Migration.order_by_dependencies ({ cyc_a, cyc_b });
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {}
    try {
        Migration.order_by_dependencies ({ m2 });
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {}

    Migration[] history = { m1, m2, m3, m4 };

    // Read-only plan on fresh DB: does not create vr_migrations!
    var fresh_plan = db.plan_migrations (history);
    assert (fresh_plan.current_version == 0 && fresh_plan.target_version == 4);
    assert (fresh_plan.pending_steps ().length == 4);
    string sql_preview = fresh_plan.format_sql ();
    assert ("-- Migration v1 (create_projects) [pending, réversible]" in sql_preview);
    assert ("-- Dépendances : v2" in sql_preview);
    assert ("-- [callback de reprise de données]" in sql_preview);
    assert (fresh_plan.is_postgres == postgres);
    assert (postgres ? ("GENERATED BY DEFAULT AS IDENTITY" in sql_preview)
                     : ("INTEGER PRIMARY KEY" in sql_preview));
    assert ("EN ATTENTE" in fresh_plan.format_summary ());

    // Apply v1..v3 and populate data.
    db.migrate ({ m1, m2, m3 });
    int64 p1 = projects.insert (db, { "Refonte" });
    int64 p2 = projects.insert (db, { "Mobile" });
    int64 k1 = tasks.insert (db, { "Plan", p1.to_string () });
    tasks.insert (db, { "Tests", p2.to_string () });
    int64 tag1 = tags.insert (db, { "Critique" });
    links.add (db, k1, tag1);

    // Capture logical backup (and SQLite binary backup via VACUUM INTO when on SQLite).
    var tasks_v3 = new Model.with_fields ("mp_tasks", "Tâches", {
        new TextField ("title", "Titre"),
        new ForeignKey ("project_id", "Projet", projects),
        new TextField.optional ("notes", "Notes", 120)
    });
    var links_v3 = new ManyToMany ("mp_task_tags", tasks_v3, tags);
    string backup_json = DatabaseBackup.capture (db, { tasks_v3, projects, tags }, { links_v3 });
    assert ("\"format\" : 1" in backup_json || "\"format\":1" in backup_json);

    if (!postgres) {
        string tmp_dir = DirUtils.make_tmp ("vr-backup-XXXXXX");
        string backup_path = Path.build_filename (tmp_dir, "snapshot.sqlite");
        try {
            db.backup_sqlite (backup_path);
            var copy_db = new Database.sqlite (backup_path);
            assert (copy_db.query ("SELECT name FROM mp_projects ORDER BY id").length == 2);
            try {
                db.backup_sqlite (backup_path);
                Test.fail ();
            } catch (DatabaseError.MIGRATION expected) {}
        } finally {
            FileUtils.unlink (backup_path);
            DirUtils.remove (tmp_dir);
        }
    }

    // Upgrade populated DB to v4.
    var partial_plan = db.plan_migrations (history);
    assert (partial_plan.current_version == 3 && partial_plan.pending_steps ().length == 1);
    db.migrate (history);
    assert (db.query ("SELECT notes FROM mp_tasks WHERE id = $1", { k1.to_string () })[0].get (0) == "migré");

    // Plan and execute rollback from v4 -> v2 (data rollback + schema drops).
    var rb_plan = db.plan_rollback (history, 2);
    assert (rb_plan.current_version == 4 && rb_plan.target_version == 2);
    assert (rb_plan.steps.length == 2 && rb_plan.steps[0].version == 4 && rb_plan.steps[1].version == 3);
    assert ("-- [callback de retour arrière de données]" in rb_plan.format_sql ());
    assert ("DROP TABLE" in rb_plan.format_sql ());

    // Verify failing rollback leaves database untouched atomically.
    var bad_m4 = new Migration.data (4, conn => {}).with_rollback_data (conn => {
        conn.query ("UPDATE mp_tasks SET notes = 'temp'");
        throw new DatabaseError.MIGRATION ("Échec simulé du retour arrière");
    });
    try {
        db.rollback_to ({ m1, m2, m3, bad_m4 }, 2);
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {}
    assert (db.query ("SELECT notes FROM mp_tasks WHERE id = $1", { k1.to_string () })[0].get (0) == "migré");
    assert (db.query ("SELECT version FROM vr_migrations ORDER BY version").length == 4);

    // Execute clean rollback v4 -> v2.
    db.rollback_to (history, 2);
    assert (db.query ("SELECT version FROM vr_migrations ORDER BY version").length == 2);
    assert (db.query ("SELECT title FROM mp_tasks ORDER BY id").length == 2);
    try {
        db.query ("SELECT notes FROM mp_tasks");
        Test.fail ();
    } catch (DatabaseError.QUERY expected) {}

    // Re-apply v3 and verify irreversible migration blocks rollback.
    var m4_irrev = new Migration.schema (4, {
        new SchemaOperation.drop_column ("mp_tasks", "notes")
    }).with_name ("drop_notes");
    db.migrate ({ m1, m2, m3, m4_irrev });
    try {
        db.plan_rollback ({ m1, m2, m3, m4_irrev }, 3);
        Test.fail ();
    } catch (DatabaseError.MIGRATION expected) {}

    // Re-create clean v3 schema (drop/recreate in this isolated schema/db) and restore from JSON backup!
    var m5_restore_col = new Migration.schema (5, {
        new SchemaOperation.add_nullable_text_column ("mp_tasks", "notes", 120)
    });
    db.migrate ({ m1, m2, m3, m4_irrev, m5_restore_col });
    // Corrupt/wipe live data, then restore from captured backup!
    db.query ("DELETE FROM mp_task_tags");
    db.query ("DELETE FROM mp_tasks");
    db.query ("DELETE FROM mp_projects");
    db.query ("DELETE FROM mp_tags");
    DatabaseBackup.restore (db, { tasks_v3, projects, tags }, { links_v3 }, backup_json);
    assert (projects.query ().count (db) == 2);
    assert (tasks_v3.query ().count (db) == 2);
    assert (tags.query ().count (db) == 1);
    assert (links.list (db, k1).length == 1 && links.list (db, k1)[0].get_integer (0) == tag1);
    // Verify sequence sync on PostgreSQL & SQLite: new insert gets ID > max restored ID.
    int64 p3 = projects.insert (db, { "Post-restauration" });
    assert (p3 > p2);
}

private class AuthzOrderComponent : Component {
    public int count;
    public signal void bumped ();

    public AuthzOrderComponent (int initial) {
        count = initial;
    }

    public override string render () {
        return "<output>%d</output>".printf (count);
    }

    public override bool dispatch (int event_id) {
        if (event_id != 1)
            return false;
        count++;
        bumped ();
        return true;
    }
}

private async void check_transversal_authz_async (Database db, bool postgres) throws Error {
    db.migrate ({
        AuthStore.migration (1),
        PublicAccountStore.migration (2),
        AdminAudit.migration (3),
        new Migration (4,
            { "CREATE TABLE az_docs (id INTEGER PRIMARY KEY, owner TEXT NOT NULL, title TEXT NOT NULL, revision BIGINT NOT NULL DEFAULT 1)" },
            { "CREATE TABLE az_docs (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, owner TEXT NOT NULL, title TEXT NOT NULL, revision BIGINT NOT NULL DEFAULT 1)" })
    });
    var docs = new Model.with_fields ("az_docs", "Documents", {
        new TextField ("owner", "Propriétaire"),
        new TextField ("title", "Titre"),
        new IntegerField ("revision", "Révision")
    });
    int64 doc_alice = docs.insert (db, { "alice@example.test", "Dossier Alice", "1" });
    int64 doc_bob = docs.insert (db, { "bob@example.test", "Dossier Bob", "1" });

    // Shared AccessPolicy governing HTTP routes, authorized private circuits, and Admin!
    var policy = new AccessPolicy ();
    policy.allow ("az_docs", "view", (principal, res, act, id) => {
        if (principal.kind == PrincipalKind.ADMIN)
            return principal.allows_permission ("az_docs.view");
        if (principal.kind == PrincipalKind.PUBLIC)
            return principal.verified && principal.identifier != "blocked@example.test";
        return false;
    });
    policy.allow ("az_docs", "edit", (principal, res, act, id) => {
        if (principal.kind == PrincipalKind.ADMIN)
            return principal.allows_permission ("az_docs.update");
        if (principal.kind == PrincipalKind.PUBLIC)
            return principal.verified && principal.identifier == "alice@example.test";
        return false;
    });
    policy.allow_scope ("az_docs", (principal, res, act) => {
        if (principal.kind == PrincipalKind.ANONYMOUS)
            return null;
        if (principal.kind == PrincipalKind.ADMIN && principal.allows_permission ("az_docs.all"))
            return new Filter[0];
        if (principal.kind == PrincipalKind.PUBLIC && !principal.verified)
            return null;
        return new Filter[] { new Filter ("owner", principal.identifier) };
    });

    // 1. Direct AccessPolicy checks & default-deny.
    var anon = new AccessPrincipal.anonymous ();
    assert (!policy.can (anon, "az_docs", "view"));
    assert (!policy.can (anon, "unknown_resource", "view"));

    var pub = new PublicAccountStore (db);
    assert (pub.register ("alice@example.test", "MotDePasseValide123!"));
    assert (pub.register ("bob@example.test", "MotDePasseValide123!"));
    assert (pub.register ("blocked@example.test", "MotDePasseValide123!"));
    string tok_alice = pub.sign_in ("alice@example.test", "MotDePasseValide123!");
    string tok_bob = pub.sign_in ("bob@example.test", "MotDePasseValide123!");
    string tok_blocked = pub.sign_in ("blocked@example.test", "MotDePasseValide123!");
    foreach (string tok in new string[] { tok_alice, tok_bob, tok_blocked }) {
        string code = pub.issue_verification (tok);
        assert (pub.verify_email (tok, code));
    }
    var p_alice = new AccessPrincipal.from_public (pub.find_session (tok_alice));
    var p_bob = new AccessPrincipal.from_public (pub.find_session (tok_bob));
    var p_blocked = new AccessPrincipal.from_public (pub.find_session (tok_blocked));
    assert (policy.can_access_record (db, p_alice, docs, "view", doc_alice));
    assert (!policy.can_access_record (db, p_alice, docs, "view", doc_bob));
    assert (policy.can (p_alice, "az_docs", "edit"));
    assert (!policy.can (p_bob, "az_docs", "edit"));
    assert (!policy.can (p_blocked, "az_docs", "view"));

    // 2. AdminModelPolicy bridge + AdminBulkAction validation.
    var admin_policy = policy.for_admin (docs, true);
    admin_policy.add_bulk_action (new AdminBulkAction.delete ());
    try {
        admin_policy.add_bulk_action (new AdminBulkAction.delete ());
        Test.fail ();
    } catch (DatabaseError.INVALID_VALUE expected) {}

    // 3. HTTP route middleware + Authorized Private Circuit over live HTTP/WS!
    // Use a file-backed SQLite DB for DatabaseExecutor when not on PostgreSQL.
    string? tmp_dir = null;
    Database exec_db = db;
    if (!postgres) {
        tmp_dir = DirUtils.make_tmp ("vr-authz-XXXXXX");
        string sqlite_path = Path.build_filename (tmp_dir, "authz.sqlite");
        db.backup_sqlite (sqlite_path);
        exec_db = new Database.sqlite (sqlite_path);
    }
    try {
        var executor = new DatabaseExecutor (1, 4);
        var app = new ValaReborn.Application ();
        app.add_route ("/docs/{id}/", { "GET" }, req => {
            try {
                int64 id;
                if (!int64.try_parse (req.param ("id") ?? "", out id)
                    || !policy.can_access_record (exec_db, req.principal, docs, "view", id)) {
                    req.respond (403, "text/plain", "Refusé");
                    return;
                }
                req.respond (200, "text/plain", "OK:" + req.principal.identifier);
            } catch (DatabaseError e) {
                req.respond (500, "text/plain", e.message);
            }
        }).use (policy.guard_route (req => {
            try {
                var token = PublicAccountHttp.session_token (req.message);
                var sess = new PublicAccountStore (exec_db).find_session (token);
                return sess == null ? null : new AccessPrincipal.from_public (sess);
            } catch (DatabaseError e) {
                return null;
            }
        }, "az_docs", "view", "id"));

        app.add_authorized_private_circuit ("docs-v1", exec_db, executor, policy, "az_docs", "view", "edit",
            (conn, account) => {
                var rows = conn.query ("SELECT id, revision FROM az_docs WHERE owner = $1", { account.email });
                int rev = rows.length == 0 ? 1 : (int) (rows[0].get_integer (1) ?? 1);
                var comp = new AuthzOrderComponent (rev);
                return new PrivateView (new ValaReborn.Mount (comp, RenderMode.INTERACTIVE_SERVER),
                    rev.to_string (), () => {
                        conn.query ("UPDATE az_docs SET revision = $1 WHERE owner = $2",
                            { comp.count.to_string (), account.email });
                    });
            });
        app.add_route ("/private-page/", { "GET" }, req => {
            try {
                app.respond_private_page (req.message, "Docs",
                    new ValaReborn.Mount (new AuthzOrderComponent (1), RenderMode.INTERACTIVE_SERVER), "docs-v1");
            } catch (Error e) {
                req.respond (500, "text/plain", e.message);
            }
        });

        var listener = new SocketListener ();
        uint16 port = listener.add_any_inet_port (null);
        listener.close ();
        app.listen (port);
        string origin = "http://127.0.0.1:%u".printf (port);
        var client = new Soup.Session ();
        client.timeout = 3;

        // HTTP: anonymous -> 401, blocked -> 403, alice on bob's doc -> 403, alice on own doc -> 200.
        var m_anon = new Soup.Message ("GET", "%s/docs/%s/".printf (origin, doc_alice.to_string ()));
        yield client.send_and_read_async (m_anon, Priority.DEFAULT, null);
        assert_cmpuint (m_anon.status_code, CompareOperator.EQ, 401);

        var m_blocked = new Soup.Message ("GET", "%s/docs/%s/".printf (origin, doc_alice.to_string ()));
        m_blocked.request_headers.append ("Cookie", "vr_public_session=" + tok_blocked);
        yield client.send_and_read_async (m_blocked, Priority.DEFAULT, null);
        assert_cmpuint (m_blocked.status_code, CompareOperator.EQ, 403);

        var m_cross = new Soup.Message ("GET", "%s/docs/%s/".printf (origin, doc_bob.to_string ()));
        m_cross.request_headers.append ("Cookie", "vr_public_session=" + tok_alice);
        yield client.send_and_read_async (m_cross, Priority.DEFAULT, null);
        assert_cmpuint (m_cross.status_code, CompareOperator.EQ, 403);

        var m_ok = new Soup.Message ("GET", "%s/docs/%s/".printf (origin, doc_alice.to_string ()));
        m_ok.request_headers.append ("Cookie", "vr_public_session=" + tok_alice);
        var ok_body = yield client.send_and_read_async (m_ok, Priority.DEFAULT, null);
        assert_cmpuint (m_ok.status_code, CompareOperator.EQ, 200);
        assert (((string) ok_body.get_data ()).has_prefix ("OK:alice@example.test"));

        // Private circuit: Alice (view + edit) succeeds and bumps revision 1 -> 2.
        var page_alice = new Soup.Message ("GET", origin + "/private-page/");
        page_alice.request_headers.append ("Cookie", "vr_public_session=" + tok_alice);
        var pa_body = yield client.send_and_read_async (page_alice, Priority.DEFAULT, null);
        MatchInfo match;
        assert (new Regex ("data-vr-ticket=\"([^\"]+)\"").match ((string) pa_body.get_data (), 0, out match));
        var ws_alice_msg = new Soup.Message ("GET", "ws://127.0.0.1:%u/_vr/socket?%s".printf (port, match.fetch (1)));
        ws_alice_msg.request_headers.append ("Origin", origin);
        ws_alice_msg.request_headers.append ("Cookie", "vr_public_session=" + tok_alice);
        var ws_alice = yield client.websocket_connect_async (ws_alice_msg, null, null, Priority.DEFAULT, null);
        var frames_a = new Queue<string> ();
        ws_alice.message.connect ((t, d) => {
            frames_a.push_tail (((string) d.get_data ()).substring (0, (long) d.get_size ()));
        });
        int64 deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
        while (frames_a.length < 2 && get_monotonic_time () < deadline)
            yield pool_tick ();
        assert_cmpuint (frames_a.length, CompareOperator.EQ, 2);
        assert (frames_a.pop_head () == "1\n<output>1</output>");
        string ready_a = frames_a.pop_head ();
        assert (ready_a.has_prefix ("ready\n"));
        string challenge_a = ready_a.split ("\n")[1];
        ws_alice.send_text (challenge_a + ":1:1");
        deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
        while (frames_a.length < 2 && get_monotonic_time () < deadline)
            yield pool_tick ();
        assert (frames_a.pop_head () == "1\n<output>2</output>");
        ws_alice.close (Soup.WebsocketCloseCode.NORMAL, null);
        assert (exec_db.query ("SELECT revision FROM az_docs WHERE owner = 'alice@example.test'")[0].get_integer (0) == 2);

        // Private circuit: Bob (view allowed, edit denied) connects, then event closes with 1008 & zero DB mutation!
        var page_bob = new Soup.Message ("GET", origin + "/private-page/");
        page_bob.request_headers.append ("Cookie", "vr_public_session=" + tok_bob);
        var pb_body = yield client.send_and_read_async (page_bob, Priority.DEFAULT, null);
        assert (new Regex ("data-vr-ticket=\"([^\"]+)\"").match ((string) pb_body.get_data (), 0, out match));
        var ws_bob_msg = new Soup.Message ("GET", "ws://127.0.0.1:%u/_vr/socket?%s".printf (port, match.fetch (1)));
        ws_bob_msg.request_headers.append ("Origin", origin);
        ws_bob_msg.request_headers.append ("Cookie", "vr_public_session=" + tok_bob);
        var ws_bob = yield client.websocket_connect_async (ws_bob_msg, null, null, Priority.DEFAULT, null);
        var frames_b = new Queue<string> ();
        bool bob_closed = false;
        ws_bob.message.connect ((t, d) => {
            frames_b.push_tail (((string) d.get_data ()).substring (0, (long) d.get_size ()));
        });
        ws_bob.closed.connect (() => { bob_closed = true; });
        deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
        while (frames_b.length < 2 && get_monotonic_time () < deadline)
            yield pool_tick ();
        frames_b.pop_head ();
        string challenge_b = frames_b.pop_head ().split ("\n")[1];
        ws_bob.send_text (challenge_b + ":1:1");
        deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
        while (!bob_closed && get_monotonic_time () < deadline)
            yield pool_tick ();
        assert (bob_closed);
        assert_cmpuint (ws_bob.get_close_code (), CompareOperator.EQ, 1008);
        assert (exec_db.query ("SELECT revision FROM az_docs WHERE owner = 'bob@example.test'")[0].get_integer (0) == 1);

        // Private circuit: Blocked (view denied) closes immediately with 1008!
        var page_blk = new Soup.Message ("GET", origin + "/private-page/");
        page_blk.request_headers.append ("Cookie", "vr_public_session=" + tok_blocked);
        var pblk_body = yield client.send_and_read_async (page_blk, Priority.DEFAULT, null);
        assert (new Regex ("data-vr-ticket=\"([^\"]+)\"").match ((string) pblk_body.get_data (), 0, out match));
        var ws_blk_msg = new Soup.Message ("GET", "ws://127.0.0.1:%u/_vr/socket?%s".printf (port, match.fetch (1)));
        ws_blk_msg.request_headers.append ("Origin", origin);
        ws_blk_msg.request_headers.append ("Cookie", "vr_public_session=" + tok_blocked);
        var ws_blk = yield client.websocket_connect_async (ws_blk_msg, null, null, Priority.DEFAULT, null);
        bool blk_closed = false;
        ws_blk.closed.connect (() => { blk_closed = true; });
        deadline = get_monotonic_time () + 2 * TimeSpan.SECOND;
        while (!blk_closed && get_monotonic_time () < deadline)
            yield pool_tick ();
        assert (blk_closed);
        assert_cmpuint (ws_blk.get_close_code (), CompareOperator.EQ, 1008);
    } finally {
        if (tmp_dir != null) {
            FileUtils.unlink (Path.build_filename (tmp_dir, "authz.sqlite"));
            DirUtils.remove (tmp_dir);
        }
    }
}

private void transversal_authz () {
    try {
        string? uri = Environment.get_variable ("VR_TEST_POSTGRES");
        if (uri == null) {
            var loop = new MainLoop ();
            Error? failure = null;
            check_transversal_authz_async.begin (new Database.sqlite (":memory:"), false, (source, res) => {
                try { check_transversal_authz_async.end (res); }
                catch (Error error) { failure = error; }
                loop.quit ();
            });
            loop.run ();
            if (failure != null)
                throw failure;
            return;
        }
        var admin_db = new Database.postgres (uri);
        string schema = "core_authz_" + Uuid.string_random ().replace ("-", "");
        admin_db.query ("CREATE SCHEMA " + schema);
        try {
            string sep = uri.contains ("?") ? "&" : "?";
            var scoped_db = new Database.postgres (uri + sep + "options=-c%20search_path%3D" + schema);
            var loop = new MainLoop ();
            Error? failure = null;
            check_transversal_authz_async.begin (scoped_db, true, (source, res) => {
                try { check_transversal_authz_async.end (res); }
                catch (Error error) { failure = error; }
                loop.quit ();
            });
            loop.run ();
            if (failure != null)
                throw failure;
        } finally {
            try { admin_db.query ("DROP SCHEMA " + schema + " CASCADE"); }
            catch (DatabaseError error) { Test.fail_printf ("%s", error.message); }
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void check_jobs_queue (Database db) throws Error {
    var orders = new Model.with_fields ("job_orders", "Commandes", {
        new TextField ("reference", "Référence"),
        new BooleanField ("confirmed", "Confirmée")
    });
    db.migrate ({
        orders.create_table (1),
        JobQueue.migration (2)
    });

    // 1. After-commit durability: rollback discards both business row and enqueued job.
    bool rolled_back = false;
    try {
        db.transaction (conn => {
            orders.insert (conn, { "CMD-ROLLBACK", "0" });
            try {
                JobQueue.enqueue (conn, "confirm_order", "CMD-ROLLBACK",
                    new JobOptions ("confirm:CMD-ROLLBACK", 3), 1000);
            } catch (JobError error) {
                throw new DatabaseError.INVALID_VALUE (error.message);
            }
            throw new DatabaseError.CONSTRAINT ("Annulation simulée");
        });
    } catch (DatabaseError error) {
        rolled_back = true;
    }
    assert (rolled_back);
    assert (orders.query ().count (db) == 0);
    assert (JobQueue.find_by_key (db, "confirm_order", "confirm:CMD-ROLLBACK") == null);

    // 2. Successful transaction persists both business row and job, with idempotency deduplication.
    int64? job1_id = null;
    int64 order_id = 0;
    db.transaction (conn => {
        order_id = orders.insert (conn, { "CMD-1", "0" });
        try {
            job1_id = JobQueue.enqueue (conn, "confirm_order", order_id.to_string (),
                new JobOptions ("confirm:CMD-1", 3), 1000);
        } catch (JobError error) {
            throw new DatabaseError.INVALID_VALUE (error.message);
        }
    });
    assert (job1_id != null && job1_id > 0);
    // Duplicate (kind, idempotency_key) is silently deduplicated.
    assert (JobQueue.enqueue (db, "confirm_order", order_id.to_string (),
        new JobOptions ("confirm:CMD-1", 3), 1000) == null);
    // Same idempotency key under a different kind is allowed.
    int64? job2_id = JobQueue.enqueue (db, "audit_order", order_id.to_string (),
        new JobOptions ("confirm:CMD-1", 2), 1000);
    assert (job2_id != null && job2_id != job1_id);
    assert (JobQueue.find_by_key (db, "confirm_order", "confirm:CMD-1").id == job1_id);

    // 3. Multi-worker claiming: Worker A and Worker B claim distinct jobs without overlap.
    var worker_a = new JobQueue ("worker-a", 5, 20, 60);
    var worker_b = new JobQueue ("worker-b", 5, 20, 60);
    var claimed_a = worker_a.claim_next (db, 1000);
    var claimed_b = worker_b.claim_next (db, 1000);
    assert (claimed_a != null && claimed_b != null);
    assert (claimed_a.id != claimed_b.id);
    assert (claimed_a.status == JobStatus.RUNNING && claimed_a.locked_by == "worker-a" && claimed_a.attempts == 1);
    assert (claimed_b.status == JobStatus.RUNNING && claimed_b.locked_by == "worker-b" && claimed_b.attempts == 1);
    assert (worker_b.claim_next (db, 1000) == null);

    // 4. Stale lease reclamation after lease_until expires.
    var reclaimed = worker_b.claim_next (db, 1060);
    assert (reclaimed != null && reclaimed.id == claimed_a.id);
    assert (reclaimed.locked_by == "worker-b" && reclaimed.attempts == 2);

    // Put both back cleanly by letting worker_b finish via another expired lease or fresh jobs.
    // Reap expired job when attempts == max_attempts:
    int64? max_one = JobQueue.enqueue (db, "one_shot", "x", new JobOptions ("one-shot-1", 1), 2000);
    assert (max_one != null);
    var locked_one = worker_a.claim_next (db, 2000);
    // Claimed_a (attempts=2 < 3) and claimed_b (attempts=1 < 2) are also expired at 2000;
    // drain them cleanly by setting up handlers on worker_c.
    assert (locked_one != null);
    var one_shot_check = JobQueue.find (db, max_one);
    if (one_shot_check.status == JobStatus.PENDING) {
        // Force claim max_one directly via SQL running state at max_attempts to test reap_expired.
        db.query ("UPDATE vr_jobs SET status = 'running', attempts = 1, locked_by = 'crashed', locked_until = 2050 WHERE id = $1",
            { max_one.to_string () });
    }
    assert (worker_a.reap_expired (db, 2100) >= 1);
    var reaped_row = JobQueue.find (db, max_one);
    assert (reaped_row.status == JobStatus.DEAD);
    assert (reaped_row.completed_at != null);

    // 5. Backoff bounds (no overflow) and retry -> dead-letter -> manual retry_dead -> succeeded.
    assert (JobQueue.compute_backoff (1, 5, 20) == 5);
    assert (JobQueue.compute_backoff (2, 5, 20) == 10);
    assert (JobQueue.compute_backoff (3, 5, 20) == 20);
    assert (JobQueue.compute_backoff (4, 5, 20) == 20);
    assert (JobQueue.compute_backoff (100, 5, 20) == 20);

    // Clear earlier jobs so retry test has clean queue.
    db.query ("DELETE FROM vr_jobs");
    int64? flaky_id = JobQueue.enqueue (db, "flaky_confirm", order_id.to_string (),
        new JobOptions ("flaky-1", 3), 3000);
    assert (flaky_id != null);
    int call_count = 0;
    bool should_fail = true;
    var runner = new JobQueue ("runner-1", 5, 12, 60);
    runner.register ("flaky_confirm", (conn, job) => {
        call_count++;
        if (should_fail)
            throw new JobError.EXECUTION ("Relais temporairement indisponible #%d", call_count);
        conn.query ("UPDATE job_orders SET confirmed = 1 WHERE id = $1", { job.payload });
    });

    // Attempt 1 fails -> backoff = 5s (run_after = 3005).
    assert (runner.process_next (db, 3000));
    var after1 = JobQueue.find (db, flaky_id);
    assert (after1.status == JobStatus.PENDING && after1.attempts == 1 && after1.run_after == 3005);
    assert (after1.last_error != null && after1.last_error.contains ("#1"));
    assert (!runner.process_next (db, 3004));

    // Attempt 2 fails -> backoff = 10s (run_after = 3015).
    assert (runner.process_next (db, 3005));
    var after2 = JobQueue.find (db, flaky_id);
    assert (after2.status == JobStatus.PENDING && after2.attempts == 2 && after2.run_after == 3015);

    // Attempt 3 fails -> max_attempts reached -> DEAD.
    assert (runner.process_next (db, 3015));
    var after3 = JobQueue.find (db, flaky_id);
    assert (after3.status == JobStatus.DEAD && after3.attempts == 3 && after3.completed_at == 3015);
    assert (JobQueue.list (db, JobStatus.DEAD, "flaky_confirm").length == 1);

    // Replay dead-letter job -> succeeds!
    should_fail = false;
    assert (JobQueue.retry_dead (db, flaky_id, 4000));
    assert (!JobQueue.retry_dead (db, flaky_id, 4000));
    assert (runner.process_next (db, 4000));
    var done = JobQueue.find (db, flaky_id);
    assert (done.status == JobStatus.SUCCEEDED && done.completed_at == 4000 && done.last_error == null);
    assert (orders.query ().filter (new Filter ("id", order_id.to_string ())).first (db).get_boolean (2) == true);

    // Unknown kind fails gracefully to dead-letter.
    int64? unknown_id = JobQueue.enqueue (db, "missing_handler", "{}", new JobOptions (null, 1), 4000);
    assert (runner.process_next (db, 4000));
    assert (JobQueue.find (db, unknown_id).status == JobStatus.DEAD);

    // Prometheus metrics & purge_completed.
    string metrics = runner.format_metrics (db);
    assert (metrics.contains ("vr_jobs_claimed_total{worker=\"runner-1\"} 5"));
    assert (metrics.contains ("vr_jobs_succeeded_total{worker=\"runner-1\"} 1"));
    assert (metrics.contains ("vr_jobs_retried_total{worker=\"runner-1\"} 2"));
    assert (metrics.contains ("vr_jobs_dead_total{worker=\"runner-1\"} 2"));
    assert (metrics.contains ("vr_jobs_duration_microseconds_count{worker=\"runner-1\"} 5"));
    assert (metrics.contains ("vr_jobs_queue_size{status=\"succeeded\"} 1"));
    assert (metrics.contains ("vr_jobs_queue_size{status=\"dead\"} 1"));

    assert (JobQueue.purge_completed (db, 3600, 5000) == 0);
    assert (JobQueue.purge_completed (db, 600, 5000) == 1);
    assert (JobQueue.find (db, flaky_id) == null);
    assert (JobQueue.find (db, unknown_id) != null);
}

private void delete_tree (string path) {
    try {
        var dir = Dir.open (path);
        string? name;
        while ((name = dir.read_name ()) != null) {
            string child = Path.build_filename (path, name);
            if (FileUtils.test (child, FileTest.IS_DIR) && !FileUtils.test (child, FileTest.IS_SYMLINK))
                delete_tree (child);
            else
                FileUtils.unlink (child);
        }
    } catch (FileError error) {
        return;
    }
    DirUtils.remove (path);
}

private void check_jobs_background_polling () {
    string dir = "";
    try {
        dir = DirUtils.make_tmp ("vr-jobs-bg-XXXXXX");
        var db = new Database.sqlite (Path.build_filename (dir, "jobs.sqlite"));
        db.migrate ({ JobQueue.migration (1) });
        int64? job_id = JobQueue.enqueue (db, "bg_ping", "ok", new JobOptions ("bg-1", 2));
        assert (job_id != null);

        var executor = new DatabaseExecutor (2, 8);
        var queue = new JobQueue ("bg-worker");
        var loop = new MainLoop ();
        bool handled = false;
        queue.register ("bg_ping", (conn, job) => {
            handled = (job.payload == "ok");
        });
        queue.start (db, executor, 20);
        uint checks = 0;
        Timeout.add (25, () => {
            checks++;
            try {
                var rec = JobQueue.find (db, job_id);
                if (rec != null && rec.status == JobStatus.SUCCEEDED) {
                    queue.stop ();
                    executor.close ();
                    loop.quit ();
                    return Source.REMOVE;
                }
            } catch (DatabaseError error) {
                Test.fail_printf ("%s", error.message);
                queue.stop ();
                executor.close ();
                loop.quit ();
                return Source.REMOVE;
            }
            if (checks > 80) {
                queue.stop ();
                executor.close ();
                loop.quit ();
                return Source.REMOVE;
            }
            return Source.CONTINUE;
        });
        loop.run ();
        assert (handled);
        assert (JobQueue.find (db, job_id).status == JobStatus.SUCCEEDED);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    } finally {
        if (dir != "")
            delete_tree (dir);
    }
}

private void check_media_storage (Database db) throws Error {
    db.migrate ({ AuthStore.migration (1), MediaStore.migration (2) });
    string dir = DirUtils.make_tmp ("vr-media-test-XXXXXX");
    try {
        var auth = new AuthStore (db);
        auth.create_account ("alice", "ValaReborn media test 1");
        auth.create_account ("bob", "ValaReborn media test 2");
        var alice_session = auth.find_session (auth.sign_in ("alice", "ValaReborn media test 1"));
        var bob_session = auth.find_session (auth.sign_in ("bob", "ValaReborn media test 2"));
        var backend = new LocalMediaBackend (dir);
        var store = new MediaStore (backend, 4096);

        // 1. Safe opaque storage & filename sanitization.
        Bytes pdf_bytes = new Bytes ("%PDF-1.4\n1 0 obj <<>> endobj\n".data);
        var alice_pdf = store.save (db, "receipts", "alice",
            "../../../etc/justificatif \"2026\".pdf", "application/pdf", pdf_bytes);
        assert (alice_pdf.id > 0);
        assert (MediaStore.is_valid_storage_key (alice_pdf.storage_key));
        assert (!alice_pdf.original_name.contains ("/") && !alice_pdf.original_name.contains (".."));
        assert (alice_pdf.original_name == "justificatif 2026.pdf");
        assert (alice_pdf.content_type == "application/pdf");
        assert (alice_pdf.size_bytes == (int64) pdf_bytes.get_size ());
        assert (store.read_data (alice_pdf).compare (pdf_bytes) == 0);

        // PNG signature detection even without declared MIME.
        uint8[] png_raw = { 0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d };
        var bob_png = store.save_upload (db, "receipts", "bob",
            new FormFile ("recu.png", null, new Bytes (png_raw)));
        assert (bob_png.content_type == "image/png");

        // 2. Reject spoofed MIME, disallowed HTML, empty and oversized uploads.
        bool rejected = false;
        try {
            store.save (db, "receipts", "alice", "xss.pdf", "application/pdf",
                new Bytes ("<script>alert(1)</script>".data));
        } catch (MediaError.UNSUPPORTED_TYPE error) {
            rejected = true;
        }
        assert (rejected);

        rejected = false;
        try {
            store.save (db, "receipts", "alice", "page.html", "text/html",
                new Bytes ("<html>ok</html>".data));
        } catch (MediaError.UNSUPPORTED_TYPE error) {
            rejected = true;
        }
        assert (rejected);

        rejected = false;
        try {
            var big = new uint8[5000];
            for (int i = 0; i < big.length; i++)
                big[i] = 'a';
            store.save (db, "receipts", "alice", "big.txt", "text/plain", new Bytes (big));
        } catch (MediaError.TOO_LARGE error) {
            rejected = true;
        }
        assert (rejected);

        // Reject path traversal directly on LocalMediaBackend.
        rejected = false;
        try {
            backend.read_bytes ("../etc/passwd");
        } catch (MediaError.INVALID_VALUE error) {
            rejected = true;
        }
        assert (rejected);

        // 3. Shared AccessPolicy row-level enforcement.
        var policy = new AccessPolicy ();
        policy.allow_scope (MediaStore.RESOURCE_NAME, (principal, resource, action) => {
            if (principal.kind != PrincipalKind.ADMIN || principal.admin_session == null)
                return null;
            return new Filter[] {
                new Filter ("scope", "receipts"),
                new Filter ("owner_identifier", principal.identifier)
            };
        });
        var alice_principal = new AccessPrincipal.from_admin (alice_session);
        var bob_principal = new AccessPrincipal.from_admin (bob_session);

        var alice_list = store.list_authorized (db, policy, alice_principal);
        assert (alice_list.length == 1 && alice_list[0].id == alice_pdf.id);
        var bob_list = store.list_authorized (db, policy, bob_principal);
        assert (bob_list.length == 1 && bob_list[0].id == bob_png.id);
        assert (policy.can_access_record (db, alice_principal, MediaStore.model (), "download", alice_pdf.id));
        assert (!policy.can_access_record (db, alice_principal, MediaStore.model (), "download", bob_png.id));
        assert (!policy.can_access_record (db, bob_principal, MediaStore.model (), "download", alice_pdf.id));

        // Cross-owner delete denied.
        bool denied = false;
        try {
            store.remove_authorized (db, policy, alice_principal, bob_png.id);
        } catch (MediaError.ACCESS_DENIED error) {
            denied = true;
        }
        assert (denied);
        assert (store.find (db, bob_png.id) != null);

        // 4. Atomic deletion removes SQL row and disk file.
        assert (store.remove_authorized (db, policy, alice_principal, alice_pdf.id));
        assert (store.find (db, alice_pdf.id) == null);
        bool missing_file = false;
        try {
            backend.read_bytes (alice_pdf.storage_key);
        } catch (MediaError.NOT_FOUND error) {
            missing_file = true;
        }
        assert (missing_file);

        // 5. Orphan cleanup removes unreferenced files and stale .tmp files while preserving Bob's PNG.
        string orphan_key = "ab/" + string.nfill (64, 'a');
        backend.write_bytes (orphan_key, new Bytes ("orphelin".data));
        FileUtils.set_contents (Path.build_filename (dir, "ab", ".tmp-stale"), "tmp");
        assert (store.cleanup_orphans (db) == 2);
        assert (backend.list_keys ().length == 1);
        assert (store.read_data (bob_png).compare (new Bytes (png_raw)) == 0);
    } finally {
        delete_tree (dir);
    }
}

private void check_i18n () {
    try {
        assert (I18n.normalize_locale ("fr_FR") == "fr-fr");
        assert (I18n.normalize_locale ("EN-us") == "en-us");
        assert (I18n.normalize_locale ("../fr") == null);
        assert (I18n.normalize_locale ("") == null);

        string[] supported = { "fr", "en" };
        assert (I18n.negotiate ("en-US;q=0.8, fr-CA;q=0.9", supported, "fr") == "fr");
        assert (I18n.negotiate ("de-DE, en-GB;q=0.7", supported, "fr") == "en");
        assert (I18n.negotiate ("fr;q=0, en;q=0.4", supported, "fr") == "en");
        assert (I18n.negotiate ("fr-FR", supported, "fr", "en-US") == "en");
        assert (I18n.negotiate ("ja-JP", supported, "fr") == "fr");

        var catalog = new MessageCatalog ("fr");
        catalog.load_json ("fr", """{
            "hello": "Bonjour {name}",
            "only_fr": "Texte français",
            "items": { "one": "{count} article", "other": "{count} articles" },
            "messages": { "zero": "Aucun message", "one": "1 message", "other": "{count_formatted} messages" }
        }""");
        catalog.load_json ("en", """{
            "hello": "Hello {name}",
            "items": { "one": "{count} item", "other": "{count} items" },
            "messages": { "zero": "No messages", "one": "1 message", "other": "{count_formatted} messages" }
        }""");

        var fr = catalog.translator ("fr-CA");
        var en = catalog.translator ("en-US");
        assert (fr.locale == "fr");
        assert (en.locale == "en");

        // French cardinal plural: 0 and 1 are ONE ("0 article", "1 article"), 2 is OTHER ("2 articles").
        assert (fr.n ("items", 0) == "0 article");
        assert (fr.n ("items", 1) == "1 article");
        assert (fr.n ("items", 2) == "2 articles");
        // English cardinal plural: 0 is OTHER ("0 items"), 1 is ONE ("1 item"), 2 is OTHER ("2 items").
        assert (en.n ("items", 0) == "0 items");
        assert (en.n ("items", 1) == "1 item");
        assert (en.n ("items", 2) == "2 items");

        // Explicit zero form + count_formatted interpolation.
        assert (fr.n ("messages", 0) == "Aucun message");
        assert (fr.n ("messages", 1234) == "1\u202f234 messages");
        assert (en.n ("messages", 0) == "No messages");
        assert (en.n ("messages", 1234) == "1,234 messages");

        // Placeholder formatting & fallback to default locale / raw key.
        assert (fr.format ("hello", { "name", "Camille" }) == "Bonjour Camille");
        assert (en.format ("hello", { "name", "Camille" }) == "Hello Camille");
        assert (en.t ("only_fr") == "Texte français");
        assert (en.t ("missing.key") == "missing.key");

        // Basic locale-aware number & date formatting.
        assert (fr.format_integer (1234567) == "1\u202f234\u202f567");
        assert (en.format_integer (1234567) == "1,234,567");
        assert (fr.format_decimal (1250.5, 2) == "1\u202f250,50");
        assert (en.format_decimal (1250.5, 2) == "1,250.50");
        var dt = new DateTime.utc (2026, 12, 26, 9, 5, 0);
        assert (fr.format_date (dt) == "26/12/2026");
        assert (en.format_date (dt) == "2026-12-26");
        assert (I18n.format_date ("en-US", dt) == "12/26/2026");
        assert (I18n.format_date ("en-GB", dt) == "26/12/2026");
        assert (fr.format_datetime (dt) == "26/12/2026 09:05");

        // Custom plural rule (e.g. Polish-like few form).
        catalog.add_plural_form ("pl", "files", PluralForm.ONE, "{count} plik");
        catalog.add_plural_form ("pl", "files", PluralForm.FEW, "{count} pliki");
        catalog.add_plural_form ("pl", "files", PluralForm.OTHER, "{count} plików");
        catalog.set_plural_rule ("pl", n => {
            if (n == 1)
                return PluralForm.ONE;
            int64 mod10 = n % 10;
            int64 mod100 = n % 100;
            if (mod10 >= 2 && mod10 <= 4 && !(mod100 >= 12 && mod100 <= 14))
                return PluralForm.FEW;
            return PluralForm.OTHER;
        });
        var pl = catalog.translator ("pl");
        assert (pl.n ("files", 1) == "1 plik");
        assert (pl.n ("files", 3) == "3 pliki");
        assert (pl.n ("files", 5) == "5 plików");
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void check_observability (Database db) throws Error {
    // 1. Correlation ID validation & thread-local scoping.
    assert (Observability.is_valid_correlation_id ("req-2026_01.a:b"));
    assert (!Observability.is_valid_correlation_id (""));
    assert (!Observability.is_valid_correlation_id ("bad\nid"));
    assert (!Observability.is_valid_correlation_id ("bad space"));
    assert (!Observability.is_valid_correlation_id ("bad\"quote"));
    assert (!Observability.is_valid_correlation_id (string.nfill (129, 'a')));
    string generated = Observability.generate_correlation_id ();
    assert (Observability.is_valid_correlation_id (generated));

    assert (Observability.current_correlation_id () == null);
    Observability.set_current_correlation_id ("trace-core-1");
    assert (Observability.current_correlation_id () == "trace-core-1");

    // 2. StructuredLogger JSON formatting, level filtering, escaping & correlation attachment.
    var logged = new GenericArray<string> ();
    var logger = new StructuredLogger (LogLevel.INFO, line => {
        logged.add (line);
    });
    logger.debug ("core", "ignored_debug", { "k", "v" });
    assert (logged.length == 0);
    logger.info ("http", "request_completed", { "path", "/test", "msg", "a\"b\nc" });
    assert (logged.length == 1);
    assert ("\"level\":\"info\"" in logged[0]);
    assert ("\"component\":\"http\"" in logged[0]);
    assert ("\"event\":\"request_completed\"" in logged[0]);
    assert ("\"correlation_id\":\"trace-core-1\"" in logged[0]);
    assert ("\"msg\":\"a\\\"b\\nc\"" in logged[0]);
    assert (logged[0].has_prefix ("{\"ts\":\"") && logged[0].has_suffix ("}"));

    // 3. JobQueue correlation propagation + find_by_correlation + worker structured logging.
    var items = new Model ("obs_items", "Articles", { new TextField ("title", "Titre") });
    db.migrate ({
        items.create_table (1),
        AuthStore.migration (2),
        AdminAudit.migration (3),
        JobQueue.migration (4)
    });
    assert (items.table_name == "obs_items");

    // Reject invalid explicit correlation_id.
    bool invalid_cid = false;
    try {
        JobQueue.enqueue (db, "notify", "payload", new JobOptions (null, 3, 0, null, "bad\nid"));
    } catch (JobError.INVALID_VALUE error) {
        invalid_cid = true;
    }
    assert (invalid_cid);

    // Enqueue inherits thread-local correlation_id ("trace-core-1").
    int64? job_id = JobQueue.enqueue (db, "notify", "hello", new JobOptions ("obs-key-1", 3));
    assert (job_id != null);
    var found_job = JobQueue.find (db, job_id);
    assert (found_job != null && found_job.correlation_id == "trace-core-1");
    var by_cid = JobQueue.find_by_correlation (db, "trace-core-1");
    assert (by_cid.length == 1 && by_cid[0].id == job_id);

    Observability.set_current_correlation_id (null);
    assert (Observability.current_correlation_id () == null);

    // Processing a job restores job.correlation_id inside handler & emits correlated logs.
    var queue = new JobQueue ("obs-worker");
    queue.logger = logger;
    string? seen_inside_handler = null;
    queue.register ("notify", (conn, job) => {
        seen_inside_handler = Observability.current_correlation_id ();
        // Nested job enqueued inside handler automatically inherits the same correlation_id.
        JobQueue.enqueue (conn, "followup", "nested");
    });
    queue.register ("followup", (conn, job) => {
        assert (Observability.current_correlation_id () == "trace-core-1");
    });
    assert (queue.drain (db) == 2);
    assert (seen_inside_handler == "trace-core-1");
    assert (Observability.current_correlation_id () == null);
    assert (JobQueue.find_by_correlation (db, "trace-core-1").length == 2);
    assert (logged.length >= 3);
    bool saw_job_log = false;
    for (uint i = 0; i < logged.length; i++) {
        if ("\"component\":\"job_queue\"" in logged[i]
            && "\"event\":\"succeeded\"" in logged[i]
            && "\"correlation_id\":\"trace-core-1\"" in logged[i])
            saw_job_log = true;
    }
    assert (saw_job_log);

    // 4. AdminAudit correlation storage + filtering.
    var auth = new AuthStore (db);
    auth.bootstrap_admin ("admin", "MotDePasseValide123");
    string? token = auth.sign_in ("admin", "MotDePasseValide123");
    var session = auth.find_session (token);
    assert (session != null);
    Observability.set_current_correlation_id ("trace-audit-42");
    AdminAudit.record (db, session.username, items.table_name, "create", 99);
    Observability.set_current_correlation_id (null);
    var audit_rows = AdminAudit.list (db, items.table_name, "admin", 10, 0, "trace-audit-42");
    assert (audit_rows.length == 1);
    assert (audit_rows[0].get (1) == "admin");
    assert (audit_rows[0].get (2) == "obs_items");
    assert (audit_rows[0].get (3) == "create");
    assert (audit_rows[0].get_integer (4) == 99);
    assert (audit_rows[0].get (6) == "trace-audit-42");
    assert (AdminAudit.list (db, items.table_name, null, 10, 0, "other-trace").length == 0);

    // 5. Upgrade migration helpers for legacy 0.19 vr_admin_audit and vr_jobs tables.
    var legacy_sql_audit = "CREATE TABLE vr_admin_audit (id INTEGER PRIMARY KEY, actor TEXT NOT NULL, "
        + "model TEXT NOT NULL, action TEXT NOT NULL, record_id BIGINT NOT NULL, occurred_at BIGINT NOT NULL)";
    var legacy_pg_audit = "CREATE TABLE vr_admin_audit (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, "
        + "actor TEXT NOT NULL, model TEXT NOT NULL, action TEXT NOT NULL, record_id BIGINT NOT NULL, occurred_at BIGINT NOT NULL)";
    var legacy_dir = DirUtils.make_tmp ("vr-obs-upgrade-XXXXXX");
    try {
        var upgrade_db = new Database.sqlite (Path.build_filename (legacy_dir, "legacy.sqlite"));
        upgrade_db.migrate ({
            new Migration (1, { legacy_sql_audit }, { legacy_pg_audit }),
            AdminAudit.correlation_migration (2)
        });
        AdminAudit.record (upgrade_db, session.username, items.table_name, "update", 7, "trace-upgraded");
        var upgraded = AdminAudit.list (upgrade_db, null, null, 10, 0, "trace-upgraded");
        assert (upgraded.length == 1 && upgraded[0].get (6) == "trace-upgraded");
    } finally {
        delete_tree (legacy_dir);
    }

    // 6. Unified MetricsRegistry Prometheus export.
    var ctx = MainContext.default ();
    assert (ctx.acquire ());
    try {
        var app = new ValaReborn.Application ();
        var executor = new DatabaseExecutor (1, 4);
        var registry = new MetricsRegistry (app);
        registry.set_executor (executor);
        registry.set_job_queue (queue, db);
        string prom = registry.format_prometheus ();
        assert ("# TYPE vr_http_requests_total counter\n" in prom);
        assert (!("vr_http_requests_total{" in prom));
        assert ("vr_circuits_active 0" in prom);
        assert ("vr_db_queue_depth 0" in prom);
        assert ("vr_jobs_succeeded_total{worker=\"obs-worker\"} 2" in prom);
        assert ("vr_jobs_queue_size{status=\"succeeded\"} 2" in prom);
        executor.close ();
    } finally {
        ctx.release ();
    }
}

private void check_rate_limiter () {
    // 1. Local quota, remaining count, reset, eviction cap and fail-closed/fail-open on dead Redis.
    var limiter = new RateLimiter (2, 60);
    limiter.max_entries = 2;

    var d1 = limiter.check ("alice");
    assert (d1.allowed && d1.limit == 2 && d1.remaining == 1 && d1.retry_after_seconds == 0);
    var d2 = limiter.check ("alice");
    assert (d2.allowed && d2.remaining == 0);
    var d3 = limiter.check ("alice");
    assert (!d3.allowed && d3.remaining == 0 && d3.retry_after_seconds >= 1);

    // Independent keys do not interfere; reset restores quota.
    assert (limiter.check ("bob").allowed);
    limiter.reset ("alice");
    assert (limiter.check ("alice").allowed);

    // Bounded max_entries evicts oldest entry without growing unbounded.
    assert (limiter.check ("charlie").allowed);
    limiter.clear ();
    assert (limiter.check ("alice").remaining == 1);

    // Unreachable Redis respects fail_open=false (default) vs fail_open=true.
    var dead_redis = new RedisClient ("127.0.0.1", 1);
    var closed_rl = new RateLimiter (5, 30, dead_redis);
    assert (!closed_rl.check ("k").allowed);
    closed_rl.fail_open = true;
    assert (closed_rl.check ("k").allowed);

    // 2. End-to-end HTTP middleware via ValaReborn.Testing (429 + Retry-After + X-RateLimit-* + JSON + logger).
    try {
        var logs = new GenericArray<string> ();
        var logger = new StructuredLogger (LogLevel.DEBUG, line => logs.add (line));
        var app = new ValaReborn.Application ();
        app.enable_observability (logger, true);

        var http_rl = new RateLimiter (2, 60);
        http_rl.logger = logger;
        http_rl.trust_forwarded_for = true;

        var route = app.add_route ("/api/login/", { "POST" }, request => {
            request.respond (200, "application/json; charset=utf-8", "{\"ok\":true}");
        });
        route.use (http_rl.middleware ("login"));

        var server = new ValaReborn.Testing.TestServer (app);
        try {
            var client = server.client ();
            var r1 = client.post_json ("/api/login/", "{}", { "X-Forwarded-For", "198.51.100.10", "Accept", "application/json" });
            assert_cmpuint (r1.status, CompareOperator.EQ, 200);
            assert_cmpstr (r1.header ("X-RateLimit-Limit"), CompareOperator.EQ, "2");
            assert_cmpstr (r1.header ("X-RateLimit-Remaining"), CompareOperator.EQ, "1");

            var r2 = client.post_json ("/api/login/", "{}", { "X-Forwarded-For", "198.51.100.10", "Accept", "application/json" });
            assert_cmpuint (r2.status, CompareOperator.EQ, 200);
            assert_cmpstr (r2.header ("X-RateLimit-Remaining"), CompareOperator.EQ, "0");

            var r3 = client.post_json ("/api/login/", "{}", { "X-Forwarded-For", "198.51.100.10", "Accept", "application/json" });
            assert_cmpuint (r3.status, CompareOperator.EQ, 429);
            assert (http_rl.allowed_total == 2 && http_rl.rejected_total == 1);
            assert_nonnull (r3.header ("Retry-After"));
            assert_true ("application/json" in (r3.content_type () ?? ""));
            assert_cmpstr (r3.json_string ("error"), CompareOperator.EQ, "Trop de requêtes");

            // Different client IP still gets 200; plain text Accept gets text/plain 429 on excess.
            var other1 = client.post_json ("/api/login/", "{}", { "X-Forwarded-For", "198.51.100.11" });
            assert_cmpuint (other1.status, CompareOperator.EQ, 200);
            var other2 = client.post_json ("/api/login/", "{}", { "X-Forwarded-For", "198.51.100.11" });
            assert_cmpuint (other2.status, CompareOperator.EQ, 200);
            var other3 = client.post_json ("/api/login/", "{}", { "X-Forwarded-For", "198.51.100.11" });
            assert_cmpuint (other3.status, CompareOperator.EQ, 429);
            assert_true ("text/plain" in (other3.content_type () ?? ""));

            bool logged_reject = false;
            for (uint i = 0; i < logs.length; i++) {
                if ("\"component\":\"rate_limit\"" in logs[i] && "\"event\":\"rejected\"" in logs[i])
                    logged_reject = true;
            }
            assert_true (logged_reject);
        } finally {
            server.stop ();
        }
    } catch (Error error) {
        Test.fail_printf ("Échec middleware RateLimiter : %s", error.message);
    }
}

private void redis_rate_limit () {
    string? configured_port = Environment.get_variable ("VR_TEST_REDIS_PORT");
    int port;
    if (configured_port == null) {
        Test.skip ("VR_TEST_REDIS_PORT absent");
        return;
    }
    if (!int.try_parse (configured_port, out port) || port < 1 || port > 65535) {
        Test.fail_printf ("VR_TEST_REDIS_PORT invalide");
        return;
    }
    var redis = new RedisClient ("127.0.0.1", (uint16) port);
    var rl_a = new RateLimiter (2, 30, redis, "vr:test-rl:");
    var rl_b = new RateLimiter (2, 30, redis, "vr:test-rl:");
    string key = "shared-" + Uuid.string_random ();
    rl_a.reset (key);

    var d1 = rl_a.check (key);
    assert (d1.allowed && d1.remaining == 1);
    // Second instance shares the exact same atomic Redis counter.
    var d2 = rl_b.check (key);
    assert (d2.allowed && d2.remaining == 0);
    var d3 = rl_a.check (key);
    assert (!d3.allowed && d3.remaining == 0 && d3.retry_after_seconds >= 1);

    rl_b.reset (key);
    assert (rl_a.check (key).allowed);
    rl_a.reset (key);
}

private void check_security_headers_cors_and_admin_limiter () {
    try {
        // 1. SecurityHeaders preset + HSTS conditional on HTTPS + CorsPolicy
        var app = new ValaReborn.Application ();
        var sec = new SecurityHeaders.strict (true, 31536000, true);
        sec.hsts_include_subdomains = true;
        app.security_headers = sec;

        var cors = new CorsPolicy ({ "https://app.example.com" }, { "GET", "POST", "OPTIONS" }, { "Content-Type", "X-Request-ID" });
        cors.allow_credentials = true;
        cors.set_exposed_headers ({ "X-Request-ID" });

        // Wildcard + credentials must never allow origins.
        var unsafe_cors = new CorsPolicy ({ "*" });
        assert_true (unsafe_cors.is_origin_allowed ("https://any.example"));
        unsafe_cors.allow_credentials = true;
        assert_false (unsafe_cors.is_origin_allowed ("https://any.example"));

        var api = app.add_route ("/api/ping/", { "GET", "POST", "OPTIONS" }, request => {
            request.respond (200, "application/json; charset=utf-8", "{\"pong\":true}");
        });
        api.use (cors.middleware ());

        // AdminAuth with login_limiter
        var tmp_db = new ValaReborn.Testing.TempSqliteDatabase ("vr-sec-admin");
        try {
            tmp_db.migrate ({ AuthStore.migration (1) });
            var auth_store = new AuthStore (tmp_db.database);
            auth_store.bootstrap_admin ("admin", "MotDePasseValide123!");
            var admin_auth = new AdminAuth (app, auth_store, "/admin/");
            admin_auth.login_limiter = new RateLimiter (2, 60);

            var server = new ValaReborn.Testing.TestServer (app);
            try {
                var client = server.client ();
                // Plain HTTP: security headers present, HSTS absent.
                var r_plain = client.get ("/api/ping/", { "Origin", "https://app.example.com" });
                assert_cmpuint (r_plain.status, CompareOperator.EQ, 200);
                assert_cmpstr (r_plain.header ("X-Content-Type-Options"), CompareOperator.EQ, "nosniff");
                assert_cmpstr (r_plain.header ("X-Frame-Options"), CompareOperator.EQ, "DENY");
                assert_true ("'wasm-unsafe-eval'" in (r_plain.header ("Content-Security-Policy") ?? ""));
                assert_null (r_plain.header ("Strict-Transport-Security"));
                assert_cmpstr (r_plain.header ("Access-Control-Allow-Origin"), CompareOperator.EQ, "https://app.example.com");
                assert_cmpstr (r_plain.header ("Access-Control-Allow-Credentials"), CompareOperator.EQ, "true");
                assert_cmpstr (r_plain.header ("Access-Control-Expose-Headers"), CompareOperator.EQ, "X-Request-ID");
                assert_true ("Origin" in (r_plain.header ("Vary") ?? ""));

                // Forwarded HTTPS: HSTS emitted.
                var r_https = client.get ("/api/ping/", { "X-Forwarded-Proto", "https" });
                assert_cmpuint (r_https.status, CompareOperator.EQ, 200);
                assert_cmpstr (r_https.header ("Strict-Transport-Security"), CompareOperator.EQ,
                    "max-age=31536000; includeSubDomains");

                // CORS preflight allowed -> 204
                var pre_ok = client.request ("OPTIONS", "/api/ping/", null, null, {
                    "Origin", "https://app.example.com",
                    "Access-Control-Request-Method", "POST",
                    "Access-Control-Request-Headers", "Content-Type"
                });
                assert_cmpuint (pre_ok.status, CompareOperator.EQ, 204);
                assert_cmpstr (pre_ok.header ("Access-Control-Allow-Origin"), CompareOperator.EQ, "https://app.example.com");
                assert_true ("POST" in (pre_ok.header ("Access-Control-Allow-Methods") ?? ""));

                // CORS preflight forbidden origin -> 403
                var pre_bad_origin = client.request ("OPTIONS", "/api/ping/", null, null, {
                    "Origin", "https://evil.example",
                    "Access-Control-Request-Method", "POST"
                });
                assert_cmpuint (pre_bad_origin.status, CompareOperator.EQ, 403);

                // CORS preflight forbidden method -> 403
                var pre_bad_method = client.request ("OPTIONS", "/api/ping/", null, null, {
                    "Origin", "https://app.example.com",
                    "Access-Control-Request-Method", "DELETE"
                });
                assert_cmpuint (pre_bad_method.status, CompareOperator.EQ, 403);

                // AdminAuth login_limiter: 2 failed attempts (401), then 429 with Retry-After
                var login_get = client.get ("/admin/login/");
                assert_cmpuint (login_get.status, CompareOperator.EQ, 200);
                string csrf = client.get_cookie ("vr_login_csrf") ?? "";
                assert_true (csrf != "");

                var a1 = client.post_form ("/admin/login/", { "csrf", csrf, "username", "admin", "password", "mauvais1" });
                assert_cmpuint (a1.status, CompareOperator.EQ, 401);
                assert_cmpstr (a1.header ("X-RateLimit-Limit"), CompareOperator.EQ, "2");
                assert_cmpstr (a1.header ("X-RateLimit-Remaining"), CompareOperator.EQ, "1");

                var a2 = client.post_form ("/admin/login/", { "csrf", csrf, "username", "admin", "password", "mauvais2" });
                assert_cmpuint (a2.status, CompareOperator.EQ, 401);
                assert_cmpstr (a2.header ("X-RateLimit-Remaining"), CompareOperator.EQ, "0");

                var a3 = client.post_form ("/admin/login/", { "csrf", csrf, "username", "admin", "password", "MotDePasseValide123!" });
                assert_cmpuint (a3.status, CompareOperator.EQ, 429);
                assert_nonnull (a3.header ("Retry-After"));
                assert_true (a3.contains ("Trop de tentatives"));
            } finally {
                server.stop ();
            }
        } finally {
            tmp_db.cleanup ();
        }
    } catch (Error error) {
        Test.fail_printf ("Échec SecurityHeaders/CORS/AdminLimiter : %s", error.message);
    }
}

private void check_full_text_search (Database db, bool postgres) throws DatabaseError {
    var authors = new Model ("fts_authors", "Auteurs", { new TextField ("name", "Nom") });
    var articles = new Model.with_fields ("fts_articles", "Articles", {
        new TextField ("title", "Titre"),
        new TextField.optional ("body", "Contenu", 2000),
        new TextField ("owner", "Propriétaire"),
        new BooleanField ("published", "Publié"),
        new ForeignKey ("author_id", "Auteur", authors, true)
    });

    // Validation of index definition.
    try {
        new FullTextIndex (articles, "bad-name", { "title" });
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}
    try {
        new FullTextIndex (articles, "fts_articles", { "title" });
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}
    try {
        new FullTextIndex (articles, "fts_articles_idx", {});
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}
    try {
        new FullTextIndex (articles, "fts_articles_idx", { "published" });
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}
    try {
        new FullTextIndex (articles, "fts_articles_idx", { "title", "title" });
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}

    var fts = new FullTextIndex (articles, "fts_articles_idx", { "title", "body" });
    assert_cmpint (fts.get_columns ().length, CompareOperator.EQ, 2);
    assert_cmpstr (fts.get_columns ()[0], CompareOperator.EQ, "title");
    assert_cmpstr (fts.get_columns ()[1], CompareOperator.EQ, "body");

    // Pre-populate before applying FTS migration to verify automatic backfill/rebuild.
    Migration[] base_migrations = {
        authors.create_table (1),
        articles.create_table (2)
    };
    db.migrate (base_migrations);

    int64 alice_author = authors.insert (db, { "Alice" });
    int64 bob_author = authors.insert (db, { "Bob" });

    int64 id_low = articles.insert (db, {
        "Guide web", "Introduction à vala et au serveur HTTP.", "alice", "1", alice_author.to_string ()
    });
    int64 id_high = articles.insert (db, {
        "Vala rapide avec vala", "Vala compile vers C avec vala et GTK.", "alice", "1", alice_author.to_string ()
    });
    int64 id_null_body = articles.insert (db, {
        "Notes vala minimalistes", null, "alice", "0", alice_author.to_string ()
    });
    int64 id_bob = articles.insert (db, {
        "Atelier café OR vala", "Recette café et serveur vala pour Bob.", "bob", "1", bob_author.to_string ()
    });

    Migration[] all_migrations = {
        base_migrations[0],
        base_migrations[1],
        fts.migration (3).with_name ("add_articles_fts")
    };
    var plan = db.plan_migrations (all_migrations);
    assert_cmpint (plan.pending_steps ().length, CompareOperator.EQ, 1);
    string plan_sql = plan.format_sql ();
    if (postgres)
        assert_true ("USING GIN" in plan_sql && "to_tsvector('simple'" in plan_sql);
    else
        assert_true ("USING fts5" in plan_sql && "CREATE TRIGGER" in plan_sql);
    db.migrate (all_migrations);

    // 1. Relevance ordering: id_high mentions "vala" 4 times vs once for others.
    var by_rel = articles.query ().search (fts, "vala").list (db);
    assert_cmpuint (by_rel.length, CompareOperator.EQ, 4);
    assert_cmpint ((int) (by_rel[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_high);
    assert_cmpint ((int) articles.query ().search (fts, "vala").count (db), CompareOperator.EQ, 4);
    assert_true (articles.query ().search (fts, "vala").exists (db));
    assert_false (articles.query ().search (fts, "inexistant").exists (db));

    // 2. Pagination and explicit ordering override.
    var p1 = articles.query ().search (fts, "vala").order ("id", false).page (1, 2).list (db);
    var p2 = articles.query ().search (fts, "vala").order ("id", false).page (2, 2).list (db);
    assert_cmpuint (p1.length, CompareOperator.EQ, 2);
    assert_cmpuint (p2.length, CompareOperator.EQ, 2);
    assert_cmpint ((int) (p1[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_low);
    assert_cmpint ((int) (p1[1].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_high);
    assert_cmpint ((int) (p2[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_null_body);
    assert_cmpint ((int) (p2[1].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_bob);

    // 3. Special characters, FTS5 operators, accents, empty/punctuation queries, SQL injection attempts.
    assert_cmpstr (FullTextIndex.sanitize_query ("\"vala\"* -http:foo (OR)"),
        CompareOperator.EQ, "\"vala\" \"http\" \"foo\" \"OR\"");
    assert_cmpstr (FullTextIndex.sanitize_query ("   *** --- \"\" () :  "), CompareOperator.EQ, "");

    assert_cmpuint (fts.search (db, "").length, CompareOperator.EQ, 0);
    assert_cmpuint (fts.search (db, "\"\" * - : ( )").length, CompareOperator.EQ, 0);
    assert_cmpuint (fts.search (db, "'; DROP TABLE fts_articles; --").length, CompareOperator.EQ, 0);
    assert_cmpint ((int) articles.query ().count (db), CompareOperator.EQ, 4);

    // Literal "OR" is treated as a normal word (ANDed with other tokens), NOT a boolean OR.
    var literal_or = fts.search (db, "café OR (vala)* -\"\"");
    assert_cmpuint (literal_or.length, CompareOperator.EQ, 1);
    assert_cmpint ((int) (literal_or[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_bob);

    // Multi-word AND across title + body columns.
    var cross_col = fts.search (db, "guide serveur");
    assert_cmpuint (cross_col.length, CompareOperator.EQ, 1);
    assert_cmpint ((int) (cross_col[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_low);

    // 4. Combination with Filter (including dotted FK path) and AccessPolicy.
    var published_alice = articles.query ()
        .search (fts, "vala")
        .filter (new Filter ("published", "1"))
        .filter (new Filter ("author_id.name", "Alice"))
        .list (db);
    assert_cmpuint (published_alice.length, CompareOperator.EQ, 2);
    assert_cmpint ((int) (published_alice[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_high);
    assert_cmpint ((int) (published_alice[1].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_low);

    var policy = new AccessPolicy ();
    policy.allow_scope ("fts_articles", (principal, resource, action) => {
        if (principal.identifier == "alice")
            return new Filter[] { new Filter ("owner", "alice"), new Filter ("published", "1") };
        if (principal.identifier == "bob")
            return new Filter[] { new Filter ("owner", "bob") };
        return null;
    });
    var auth_store = new AuthStore (db);
    db.migrate ({
        all_migrations[0], all_migrations[1], all_migrations[2],
        AuthStore.migration (4)
    });
    try {
        auth_store.bootstrap_admin ("alice", "MotDePasseAlice123!");
        auth_store.create_account ("bob", "MotDePasseBob123!");
        var alice_session = auth_store.find_session (auth_store.sign_in ("alice", "MotDePasseAlice123!"));
        var bob_session = auth_store.find_session (auth_store.sign_in ("bob", "MotDePasseBob123!"));
        assert_nonnull (alice_session);
        assert_nonnull (bob_session);

        Filter[]? alice_scope = policy.scope_for (new AccessPrincipal.from_admin (alice_session), "fts_articles", "view");
        Filter[]? bob_scope = policy.scope_for (new AccessPrincipal.from_admin (bob_session), "fts_articles", "view");
        assert_nonnull (alice_scope);
        assert_nonnull (bob_scope);

        var alice_hits = fts.search (db, "vala", 20, 0, alice_scope);
        assert_cmpuint (alice_hits.length, CompareOperator.EQ, 2);
        var bob_hits = fts.search (db, "vala", 20, 0, bob_scope);
        assert_cmpuint (bob_hits.length, CompareOperator.EQ, 1);
        assert_cmpint ((int) (bob_hits[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_bob);
    } catch (AuthError error) {
        Test.fail_printf ("%s", error.message);
    }

    // 5. Synchronized UPDATE and DELETE (including NULL -> text and text -> NULL).
    assert_true (articles.update (db, id_null_body, {
        "Notes rust minimalistes", "Contenu mis à jour sans le mot précédent.", "alice", "1", alice_author.to_string ()
    }));
    assert_cmpint ((int) articles.query ().search (fts, "vala").count (db), CompareOperator.EQ, 3);
    var rust_hits = fts.search (db, "rust");
    assert_cmpuint (rust_hits.length, CompareOperator.EQ, 1);
    assert_cmpint ((int) (rust_hits[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_null_body);

    assert_true (articles.update (db, id_high, {
        "Sans mention", null, "alice", "1", alice_author.to_string ()
    }));
    assert_cmpint ((int) articles.query ().search (fts, "vala").count (db), CompareOperator.EQ, 2);

    assert_true (articles.remove (db, id_low));
    assert_cmpint ((int) articles.query ().search (fts, "vala").count (db), CompareOperator.EQ, 1);
    assert_cmpint ((int) (fts.search (db, "vala")[0].get_integer (0) ?? 0), CompareOperator.EQ, (int) id_bob);

    // Rebuild and integrity check.
    fts.rebuild (db);
    if (!postgres)
        db.query ("INSERT INTO \"fts_articles_idx\"(\"fts_articles_idx\") VALUES ('integrity-check')");

    // Model mismatch rejected.
    try {
        authors.query ().search (fts, "alice").list (db);
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}

    // Reversible rollback cleanly removes FTS5 virtual table + triggers / PG GIN index.
    db.rollback_to ({
        all_migrations[0], all_migrations[1], all_migrations[2],
        AuthStore.migration (4).with_rollback ({
            "DROP TABLE IF EXISTS vr_sessions",
            "DROP TABLE IF EXISTS vr_permissions",
            "DROP TABLE IF EXISTS vr_accounts"
        })
    }, 2);
    assert_cmpint ((int) articles.query ().count (db), CompareOperator.EQ, 3);
    try {
        fts.rebuild (db);
        assert_not_reached ();
    } catch (DatabaseError.QUERY expected) {}
}

private void check_admin_csv_export () {
    // Direct unit checks for RFC 4180 + formula neutralization on all dangerous leading chars.
    assert_cmpstr (AdminModelPolicy.escape_csv_cell (null), CompareOperator.EQ, "");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("hello"), CompareOperator.EQ, "hello");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("a,b"), CompareOperator.EQ, "\"a,b\"");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("say \"hi\""), CompareOperator.EQ, "\"say \"\"hi\"\"\"");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("line1\nline2"), CompareOperator.EQ, "\"line1\nline2\"");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("=1+1"), CompareOperator.EQ, "'=1+1");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("+SUM(A1)"), CompareOperator.EQ, "'+SUM(A1)");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("-2+3"), CompareOperator.EQ, "'-2+3");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("@HYPERLINK(\"x\")"), CompareOperator.EQ, "\"'@HYPERLINK(\"\"x\"\")\"");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("\t=1+1"), CompareOperator.EQ, "'\t=1+1");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("\r=1+1"), CompareOperator.EQ, "\"'\r=1+1\"");
    assert_cmpstr (AdminModelPolicy.escape_csv_cell ("café €"), CompareOperator.EQ, "café €");

    try {
        var policy = new AdminModelPolicy (null, false);
        assert_false (policy.csv_export);
        try {
            policy.enable_csv_export (0);
            assert_not_reached ();
        } catch (DatabaseError.INVALID_VALUE expected) {}
        try {
            policy.enable_csv_export (100001);
            assert_not_reached ();
        } catch (DatabaseError.INVALID_VALUE expected) {}
        policy.enable_csv_export (500);
        assert_true (policy.csv_export);
        assert_cmpint (policy.csv_max_rows, CompareOperator.EQ, 500);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void check_admin_full_text_search (Database db, bool postgres) throws DatabaseError {
    var docs = new Model.with_fields ("adm_fts_docs", "Documents", {
        new TextField ("title", "Titre"),
        new TextField ("owner", "Propriétaire"),
        new BooleanField ("published", "Publié")
    });
    var tags = new Model ("adm_fts_tags", "Étiquettes", { new TextField ("name", "Nom") });
    var doc_tags = new ManyToMany ("adm_fts_doc_tags", docs, tags);
    var docs_fts = new FullTextIndex (docs, "adm_fts_docs_idx", { "title" });
    var tags_fts = new FullTextIndex (tags, "adm_fts_tags_idx", { "name" });

    db.migrate ({
        AuthStore.migration (1),
        AdminAudit.migration (2),
        new Migration (3,
            { "CREATE TABLE adm_fts_docs (id INTEGER PRIMARY KEY, title TEXT NOT NULL, owner TEXT NOT NULL, published SMALLINT NOT NULL DEFAULT 0)" },
            { "CREATE TABLE adm_fts_docs (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, title TEXT NOT NULL, owner TEXT NOT NULL, published SMALLINT NOT NULL DEFAULT 0)" }),
        new Migration (4,
            { "CREATE TABLE adm_fts_tags (id INTEGER PRIMARY KEY, name TEXT NOT NULL)" },
            { "CREATE TABLE adm_fts_tags (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, name TEXT NOT NULL)" }),
        new Migration (5, {
            "CREATE TABLE adm_fts_doc_tags (source_id BIGINT NOT NULL REFERENCES adm_fts_docs (id) ON DELETE CASCADE, target_id BIGINT NOT NULL REFERENCES adm_fts_tags (id) ON DELETE CASCADE, PRIMARY KEY (source_id, target_id))"
        }),
        docs_fts.migration (6)
    });

    int64 tag_core = tags.insert (db, { "core" });
    int64 tag_other = tags.insert (db, { "other" });

    int64 d_low = docs.insert (db, { "Introduction vala", "alice", "1" });
    int64 d_high = docs.insert (db, { "Vala vala vala guide complet", "alice", "1" });
    int64 d_draft = docs.insert (db, { "Brouillon vala", "alice", "0" });
    int64 d_bob = docs.insert (db, { "Vala vala bob prive", "bob", "1" });
    doc_tags.replace (db, d_low, { tag_core });
    doc_tags.replace (db, d_high, { tag_core });
    doc_tags.replace (db, d_draft, { tag_other });
    doc_tags.replace (db, d_bob, { tag_core });

    // Add 20 extra matching docs for pagination check (offset=0 vs offset=20).
    for (int i = 0; i < 20; i++) {
        int64 extra_id = docs.insert (db, { "Note pagination alpha %d".printf (i), "alice", "1" });
        doc_tags.replace (db, extra_id, { tag_other });
    }

    var access = new AccessPolicy ();
    access.allow_scope ("adm_fts_docs", (principal, resource, action) => {
        if (principal.kind != PrincipalKind.ADMIN || principal.admin_session == null)
            return null;
        if (!principal.allows_permission ("adm_fts_docs." + action))
            return null;
        if (principal.allows_permission ("adm_fts_docs.all"))
            return new Filter[0];
        return new Filter[] { new Filter ("owner", principal.identifier) };
    });

    var policy = access.for_admin (docs, true);
    // Reject index belonging to a different model.
    try {
        policy.enable_search (tags_fts);
        assert_not_reached ();
    } catch (DatabaseError.INVALID_MODEL expected) {}
    assert_null (policy.search_index);

    policy.enable_search (docs_fts);
    policy.enable_csv_export ();
    assert_true (policy.search_index == docs_fts);

    var auth_store = new AuthStore (db);
    try {
        auth_store.bootstrap_admin ("admin", "MotDePasseAdmin123!");
        auth_store.create_account ("alice", "MotDePasseAlice123!");
        auth_store.create_account ("charlie", "MotDePasseCharlie123!");
        auth_store.set_permission ("alice", "adm_fts_docs.view", true);
        auth_store.set_permission ("alice", "adm_fts_tags.view", true);
    } catch (AuthError error) {
        Test.fail_printf ("%s", error.message);
    }

    var app = new ValaReborn.Application ();
    try {
        var auth = new AdminAuth (app, auth_store, "/admin/");
        mount_admin_with_relation_and_policy (app, "/admin/docs/", db, doc_tags, "Étiquettes", auth, policy);
        var server = new ValaReborn.Testing.TestServer (app);
        try {
            var alice = server.client ();
            var login_get = alice.get ("/admin/login/");
            assert_cmpuint (login_get.status, CompareOperator.EQ, 200);
            string csrf = alice.get_cookie ("vr_login_csrf") ?? "";
            assert_cmpuint (alice.post_form ("/admin/login/", {
                "csrf", csrf, "username", "alice", "password", "MotDePasseAlice123!"
            }).status, CompareOperator.EQ, 303);

            // Relevance ranking + scope isolation (Bob excluded).
            var rel = alice.get ("/admin/docs/?q=vala");
            assert_cmpuint (rel.status, CompareOperator.EQ, 200);
            assert_true (rel.body.contains ("name=\"q\""));
            assert_true (rel.body.contains ("Vala vala vala guide complet"));
            assert_true (rel.body.contains ("Introduction vala"));
            assert_true (rel.body.contains ("Brouillon vala"));
            assert_false (rel.body.contains ("bob prive"));
            assert_true (rel.body.index_of ("Vala vala vala guide complet")
                < rel.body.index_of ("Introduction vala"));

            // Combine q + column/value + related_id.
            var combo = alice.get ("/admin/docs/?q=vala&column=published&value=1&related_id=" + tag_core.to_string ());
            assert_cmpuint (combo.status, CompareOperator.EQ, 200);
            assert_true (combo.body.contains ("Vala vala vala guide complet"));
            assert_true (combo.body.contains ("Introduction vala"));
            assert_false (combo.body.contains ("Brouillon vala"));
            assert_false (combo.body.contains ("bob prive"));

            // Explicit sort order overrides relevance.
            var asc = alice.get ("/admin/docs/?q=vala&column=published&value=1&order=id&direction=asc");
            assert_cmpuint (asc.status, CompareOperator.EQ, 200);
            assert_true (asc.body.index_of ("Introduction vala")
                < asc.body.index_of ("Vala vala vala guide complet"));

            // Pagination with q (20 rows -> wait: 20 rows fit on 1 page; add 1 more for 21 total).
            docs.insert (db, { "Note pagination alpha 20", "alice", "1" });
            var page1 = alice.get ("/admin/docs/?q=alpha");
            assert_cmpuint (page1.status, CompareOperator.EQ, 200);
            assert_true (page1.body.contains ("?offset=20&amp;q=alpha\""));
            var page2 = alice.get ("/admin/docs/?offset=20&q=alpha");
            assert_cmpuint (page2.status, CompareOperator.EQ, 200);
            assert_true (page2.body.contains ("?offset=0&amp;q=alpha\""));

            // CSV export with q + related_id + column/value.
            var csv = alice.get ("/admin/docs/export.csv?q=vala&column=published&value=1&related_id=" + tag_core.to_string ());
            assert_cmpuint (csv.status, CompareOperator.EQ, 200);
            assert_true (csv.body.index_of ("Vala vala vala guide complet")
                < csv.body.index_of ("Introduction vala"));
            assert_false ("Brouillon vala" in csv.body);
            assert_false ("bob prive" in csv.body);

            // Special FTS5 punctuation & SQL injection safety on both SQLite and PostgreSQL.
            var special = alice.get ("/admin/docs/?q="
                + Uri.escape_string ("\"vala\"* -guide: (OR) '; DROP TABLE adm_fts_docs; --", null, false));
            assert_cmpuint (special.status, CompareOperator.EQ, 200);
            assert_cmpint ((int) docs.query ().count (db), CompareOperator.EQ, 25);

            // Charlie without adm_fts_docs.view gets 403.
            var charlie = server.client ();
            assert_cmpuint (charlie.get ("/admin/login/").status, CompareOperator.EQ, 200);
            assert_cmpuint (charlie.post_form ("/admin/login/", {
                "csrf", charlie.get_cookie ("vr_login_csrf") ?? "",
                "username", "charlie", "password", "MotDePasseCharlie123!"
            }).status, CompareOperator.EQ, 303);
            assert_cmpuint (charlie.get ("/admin/docs/?q=vala").status, CompareOperator.EQ, 403);
            assert_cmpuint (charlie.get ("/admin/docs/export.csv?q=vala").status, CompareOperator.EQ, 403);
        } finally {
            server.stop ();
        }
    } catch (Error error) {
        Test.fail_printf ("check_admin_full_text_search (%s): %s", postgres ? "pg" : "sqlite", error.message);
    }
}

private class PrivateCounterComponent : Component {
    public int value;

    public PrivateCounterComponent (int value) {
        this.value = value;
    }

    public override string render () {
        return "<output data-vr-val>%d</output><button data-vr-event=\"1\">+1</button>".printf (value);
    }

    public override bool dispatch (int event_id) {
        if (event_id != 1)
            return false;
        value++;
        return true;
    }
}

private void check_private_circuit_hardening_with_db (Database db, bool postgres) throws DatabaseError {
    db.migrate ({
        PublicAccountStore.migration (1),
        new Migration (2, {
            "CREATE TABLE priv_counters (owner_email TEXT PRIMARY KEY NOT NULL REFERENCES vr_public_accounts (email) ON DELETE CASCADE, "
                + "val INTEGER NOT NULL, revision BIGINT NOT NULL)"
        })
    });

    var store = new PublicAccountStore (db);
    string? token = null;
    try {
        store.register ("alice@example.test", "MotDePasseAlice123!");
        token = store.sign_in ("alice@example.test", "MotDePasseAlice123!");
        assert_nonnull (token);
        string? code = store.issue_verification (token);
        assert_nonnull (code);
        assert_true (store.verify_email (token, code));
    } catch (AuthError error) {
        Test.fail_printf ("%s", error.message);
    }
    db.query ("INSERT INTO priv_counters (owner_email, val, revision) VALUES ($1, 0, 1)", { "alice@example.test" });

    bool allow_events = true;
    bool simulate_race_bump = false;
    bool post_rollback_bump = false;
    bool simulate_hard_constraint = false;
    var observed_cids = new GenericArray<string> ();
    Mutex cid_mutex = Mutex ();

    var policy = new AccessPolicy ();
    policy.allow ("priv_counter", "view", (principal, resource, action, target_id) => {
        return principal.kind == PrincipalKind.PUBLIC && principal.identifier == "alice@example.test";
    });
    policy.allow ("priv_counter", "mutate", (principal, resource, action, target_id) => {
        return principal.kind == PrincipalKind.PUBLIC && principal.identifier == "alice@example.test" && allow_events;
    });

    var app = new ValaReborn.Application ();
    string log_path = Path.build_filename (Environment.get_tmp_dir (),
        "vr-priv-hardening-%s-%d.jsonl".printf (postgres ? "pg" : "sqlite", Random.int_range (10000, 99999)));
    string phase = "configuration";
    try {
        var executor = new DatabaseExecutor (2, 8);
        var logger = new StructuredLogger.to_file (log_path, LogLevel.DEBUG);
        app.enable_observability (logger, true);
        executor.logger = logger;

        app.add_authorized_private_circuit ("priv-v1", db, executor, policy, "priv_counter", "view", "mutate",
            (conn, account) => {
                string? active_cid = Observability.current_correlation_id ();
                if (active_cid != null) {
                    cid_mutex.lock ();
                    observed_cids.add (active_cid);
                    cid_mutex.unlock ();
                }
                if (post_rollback_bump) {
                    post_rollback_bump = false;
                    conn.query ("UPDATE priv_counters SET val = val + 10, revision = revision + 1 WHERE owner_email = $1",
                        { account.email });
                }
                var rows = conn.query ("SELECT val, revision FROM priv_counters WHERE owner_email = $1",
                    { account.email });
                int val = (int) (rows[0].get_integer (0) ?? 0);
                string rev = rows[0].get (1);
                var comp = new PrivateCounterComponent (val);
                var mount = new ValaReborn.Mount (comp, RenderMode.INTERACTIVE_SERVER);
                return new PrivateView (mount, rev, () => {
                    if (simulate_hard_constraint) {
                        simulate_hard_constraint = false;
                        throw new DatabaseError.CONSTRAINT ("Contrainte métier violée");
                    }
                    if (simulate_race_bump) {
                        simulate_race_bump = false;
                        // Simulate another session committing a revision bump right before our UPDATE.
                        post_rollback_bump = true;
                        throw new DatabaseError.CONSTRAINT ("Révision obsolète");
                    }
                    var updated = conn.query (
                        "UPDATE priv_counters SET val = $1, revision = revision + 1 "
                        + "WHERE owner_email = $2 AND revision = $3 RETURNING revision",
                        { comp.value.to_string (), account.email, rev });
                    if (updated.length != 1)
                        throw new DatabaseError.CONSTRAINT ("Révision obsolète");
                });
            });

        app.add_route ("/priv/", { "GET" }, request => {
            try {
                var rows = db.query ("SELECT val FROM priv_counters WHERE owner_email = $1", { "alice@example.test" });
                int val = (int) (rows[0].get_integer (0) ?? 0);
                app.respond_private_page (request.message, "Compteur privé",
                    new ValaReborn.Mount (new PrivateCounterComponent (val), RenderMode.INTERACTIVE_SERVER), "priv-v1");
            } catch (Error error) {
                request.respond (500, "text/plain; charset=utf-8", error.message);
            }
        });

        app.add_route ("/priv-metrics/", { "GET" }, request => {
            try {
                request.respond (200, "text/plain; version=0.0.4; charset=utf-8",
                    app.format_metrics (executor));
            } catch (DatabaseError error) {
                request.respond (500, "text/plain; charset=utf-8", error.message);
            }
        });

        var server = new ValaReborn.Testing.TestServer (app);
        try {
            var client = server.client ();
            client.set_cookie ("vr_public_session", token);

            var page = client.get ("/priv/");
            assert_cmpuint (page.status, CompareOperator.EQ, 200);
            // MatchInfo borrows its subject; page.body returns a fresh owned string.
            string body = page.body;
            MatchInfo info;
            var re = new Regex ("data-vr-ticket=\"(p\\.v1\\.priv-v1\\.[^\"]+)\"");
            assert_true (re.match (body, 0, out info));
            string ticket = info.fetch (1);

            // 1. Connect with custom X-Request-ID and perform normal event + optimistic save-race conflict!
            phase = "connexion initiale";
            var ws = client.connect_websocket ("/_vr/socket?" + ticket, { "X-Request-ID", "priv-trace-42" });
            try {
                string f0 = ws.receive_text ();
                assert_true ("<output data-vr-val>0</output>" in f0);
                string ready0 = ws.receive_text ();
                assert_true (ready0.has_prefix ("ready\n"));
                string challenge = ready0.split ("\n")[1];

                // Event 1: normal mutation (0 -> 1, rev 1 -> 2), inherits priv-trace-42:e1.
                phase = "mutation";
                ws.send_text (challenge + ":1:1");
                string f1 = ws.receive_text ();
                assert_true ("<output data-vr-val>1</output>" in f1);
                string ready1 = ws.receive_text ();
                assert_false ("conflict" in ready1);
                challenge = ready1.split ("\n")[1];

                // Event 2: concurrent revision bump between load and save -> clean conflict frame (NOT 1011!).
                phase = "conflit de révision";
                simulate_race_bump = true;
                ws.send_text (challenge + ":1:1");
                string f2 = ws.receive_text ();
                assert_true ("<output data-vr-val>11</output>" in f2);
                string ready2 = ws.receive_text ();
                assert_true (ready2.has_suffix ("\nconflict"));
                challenge = ready2.split ("\n")[1];

                // Event 3: real non-revision CONSTRAINT error -> closes socket (1011).
                phase = "contrainte SQL";
                simulate_hard_constraint = true;
                ws.send_text (challenge + ":1:1");
                try {
                    ws.receive_text (3);
                    assert_not_reached ();
                } catch (ValaReborn.Testing.TestError.WEBSOCKET_CLOSED expected) {}
            } finally {
                ws.close ();
            }

            // 2. Mid-circuit AccessPolicy revocation -> 1008 close.
            phase = "révocation de politique";
            var ws_policy = client.connect_websocket ("/_vr/socket?" + ticket);
            try {
                ws_policy.receive_text ();
                string challenge = ws_policy.receive_text ().split ("\n")[1];
                allow_events = false;
                ws_policy.send_text (challenge + ":1:1");
                try {
                    ws_policy.receive_text (3);
                    assert_not_reached ();
                } catch (ValaReborn.Testing.TestError.WEBSOCKET_CLOSED expected) {}
            } finally {
                allow_events = true;
                ws_policy.close ();
            }

            // 3. Stale/malformed challenge -> 1008 close.
            phase = "défi périmé";
            var ws_bad = client.connect_websocket ("/_vr/socket?" + ticket);
            try {
                ws_bad.receive_text ();
                ws_bad.receive_text ();
                ws_bad.send_text (string.nfill (64, 'a') + ":1:1");
                try {
                    ws_bad.receive_text (3);
                    assert_not_reached ();
                } catch (ValaReborn.Testing.TestError.WEBSOCKET_CLOSED expected) {}
            } finally {
                ws_bad.close ();
            }

            // 4. Mid-circuit session revocation -> 1008 close.
            phase = "révocation de session";
            var ws_rev = client.connect_websocket ("/_vr/socket?" + ticket);
            try {
                ws_rev.receive_text ();
                string challenge = ws_rev.receive_text ().split ("\n")[1];
                store.sign_out (token);
                ws_rev.send_text (challenge + ":1:1");
                try {
                    ws_rev.receive_text (3);
                    assert_not_reached ();
                } catch (ValaReborn.Testing.TestError.WEBSOCKET_CLOSED expected) {}
            } finally {
                ws_rev.close ();
            }

            // 5. Verify X-Request-ID propagation (connect + derived :e1, :e2) and Prometheus metrics.
            phase = "métriques et journaux";
            bool saw_connect_cid = false;
            bool saw_event1_cid = false;
            bool saw_event2_cid = false;
            cid_mutex.lock ();
            for (uint i = 0; i < observed_cids.length; i++) {
                if (observed_cids[i] == "priv-trace-42")
                    saw_connect_cid = true;
                else if (observed_cids[i] == "priv-trace-42:e1")
                    saw_event1_cid = true;
                else if (observed_cids[i] == "priv-trace-42:e2")
                    saw_event2_cid = true;
            }
            cid_mutex.unlock ();
            assert_true (saw_connect_cid);
            assert_true (saw_event1_cid);
            assert_true (saw_event2_cid);

            var metrics_resp = client.get ("/priv-metrics/");
            assert_cmpuint (metrics_resp.status, CompareOperator.EQ, 200);
            string metrics = metrics_resp.body;
            assert_true ("vr_private_connects_total{scope=\"priv-v1\"} 4\n" in metrics);
            assert_true ("vr_private_events_total{scope=\"priv-v1\"} 2\n" in metrics);
            assert_true ("vr_private_conflicts_total{scope=\"priv-v1\"} 1\n" in metrics);
            assert_true ("vr_private_rejected_total{scope=\"priv-v1\"} 0\n" in metrics);
            assert_true ("vr_private_transaction_microseconds_count{scope=\"priv-v1\"} 6\n" in metrics);

            string log_text = "";
            FileUtils.get_contents (log_path, out log_text);
            assert_true ("\"correlation_id\":\"priv-trace-42\"" in log_text);
            assert_true ("\"correlation_id\":\"priv-trace-42:e1\"" in log_text);
            assert_true ("\"event\":\"stale_or_invalid\"" in log_text);
        } finally {
            server.stop ();
        }
    } catch (Error error) {
        Test.fail_printf ("check_private_circuit_hardening (%s, %s): %s",
            postgres ? "pg" : "sqlite", phase, error.message);
    } finally {
        FileUtils.unlink (log_path);
    }
}

private void check_private_circuit_hardening () {
    try {
        if (ValaReborn.Testing.TestPostgresDatabase.is_configured ("VR_TEST_POSTGRES")) {
            var pg = ValaReborn.Testing.TestPostgresDatabase.from_environment ("VR_TEST_POSTGRES");
            try {
                check_private_circuit_hardening_with_db (pg.database, true);
            } finally {
                pg.cleanup ();
            }
        } else {
            var tmp = new ValaReborn.Testing.TempSqliteDatabase ("vr-priv-hardening");
            try {
                check_private_circuit_hardening_with_db (tmp.database, false);
            } finally {
                tmp.cleanup ();
            }
        }
    } catch (Error error) {
        Test.fail_printf ("check_private_circuit_hardening: %s", error.message);
    }
}

private void check_session_management (Database db) throws Error {
    db.migrate ({ AuthStore.migration (1), PublicAccountStore.migration (2) });

    // 1. AuthStore active session listing, selective revocation, and revoke_other_sessions.
    var auth = new AuthStore (db);
    auth.bootstrap_admin ("admin", "admin-mot-de-passe-123");
    auth.create_account ("bob", "bob-mot-de-passe-456");

    string? a1 = auth.sign_in ("admin", "admin-mot-de-passe-123");
    string? a2 = auth.sign_in ("admin", "admin-mot-de-passe-123");
    string? a3 = auth.sign_in ("admin", "admin-mot-de-passe-123");
    string? b1 = auth.sign_in ("bob", "bob-mot-de-passe-456");
    assert_nonnull (a1);
    assert_nonnull (a2);
    assert_nonnull (a3);
    assert_nonnull (b1);

    // Insert an already-expired session for admin to ensure it is never listed.
    string expired_hash = Checksum.compute_for_string (ChecksumType.SHA256, "expired-admin-token");
    db.query ("INSERT INTO vr_sessions (token_hash, username, csrf_token, expires_at) VALUES ($1, $2, $3, 1)",
        { expired_hash, "admin", string.nfill (64, '0') });

    string a1_hash = Checksum.compute_for_string (ChecksumType.SHA256, a1);
    var admin_sessions = auth.list_sessions ("admin", a1);
    assert_cmpuint (admin_sessions.length, CompareOperator.EQ, 3);
    int current_count = 0;
    string? non_current_id = null;
    for (uint i = 0; i < admin_sessions.length; i++) {
        var info = admin_sessions[i];
        assert_cmpstr (info.account, CompareOperator.EQ, "admin");
        assert_cmpint (info.id.length, CompareOperator.EQ, 24);
        // Never expose raw token or stored token_hash (not even as prefix).
        assert_false (info.id in a1);
        assert_false (info.id in a1_hash);
        assert_true (info.expires_at > info.created_at);
        assert_cmpint ((int) (info.expires_at - info.created_at), CompareOperator.EQ, AuthStore.SESSION_SECONDS);
        if (info.is_current)
            current_count++;
        else if (non_current_id == null)
            non_current_id = info.id;
    }
    assert_cmpint (current_count, CompareOperator.EQ, 1);
    assert_nonnull (non_current_id);

    // Cross-account isolation: bob cannot revoke admin's session; invalid IDs fail cleanly.
    assert_false (auth.revoke_session ("bob", non_current_id));
    assert_false (auth.revoke_session ("admin", "not-a-valid-id"));
    assert_false (auth.revoke_session ("admin", string.nfill (24, 'f')));
    assert_cmpuint (auth.list_sessions ("admin", a1).length, CompareOperator.EQ, 3);

    // Selective revocation of one non-current admin session keeps a1 valid and revokes that exact session.
    assert_true (auth.revoke_session ("admin", non_current_id));
    assert_false (auth.revoke_session ("admin", non_current_id));
    assert_nonnull (auth.find_session (a1));
    assert_cmpuint (auth.list_sessions ("admin", a1).length, CompareOperator.EQ, 2);

    // revoke_other_sessions revokes remaining other admin session, keeps a1 and bob's b1 intact.
    assert_cmpint (auth.revoke_other_sessions (a1), CompareOperator.EQ, 1);
    assert_cmpint (auth.revoke_other_sessions (a1), CompareOperator.EQ, 0);
    assert_nonnull (auth.find_session (a1));
    assert_null (auth.find_session (a2));
    assert_null (auth.find_session (a3));
    assert_nonnull (auth.find_session (b1));
    assert_cmpuint (auth.list_sessions ("admin", a1).length, CompareOperator.EQ, 1);

    // 2. PublicAccountStore active session listing, selective revocation, and revoke_other_sessions.
    var pub = new PublicAccountStore (db);
    assert_true (pub.register ("alice@example.test", "alice-mot-de-passe-123"));
    assert_true (pub.register ("bob@example.test", "bob-mot-de-passe-456"));

    string? p1 = pub.sign_in ("alice@example.test", "alice-mot-de-passe-123");
    string? p2 = pub.sign_in ("alice@example.test", "alice-mot-de-passe-123");
    string? p3 = pub.sign_in ("alice@example.test", "alice-mot-de-passe-123");
    string? pb1 = pub.sign_in ("bob@example.test", "bob-mot-de-passe-456");
    assert_nonnull (p1);
    assert_nonnull (p2);
    assert_nonnull (p3);
    assert_nonnull (pb1);

    // Insert an expired public session to confirm exclusion.
    string expired_pub_hash = Checksum.compute_for_string (ChecksumType.SHA256, "expired-pub-token");
    db.query ("INSERT INTO vr_public_sessions (token_hash, email, credential_version, expires_at) VALUES ($1, $2, 0, 1)",
        { expired_pub_hash, "alice@example.test" });

    string p1_hash = Checksum.compute_for_string (ChecksumType.SHA256, p1);
    var pub_sessions = pub.list_sessions ("ALICE@example.test", p1);
    assert_cmpuint (pub_sessions.length, CompareOperator.EQ, 3);
    int pub_cur = 0;
    string? pub_other_id = null;
    for (uint i = 0; i < pub_sessions.length; i++) {
        var info = pub_sessions[i];
        assert_cmpstr (info.account, CompareOperator.EQ, "alice@example.test");
        assert_cmpint (info.id.length, CompareOperator.EQ, 24);
        assert_false (info.id in p1);
        assert_false (info.id in p1_hash);
        if (info.is_current)
            pub_cur++;
        else if (pub_other_id == null)
            pub_other_id = info.id;
    }
    assert_cmpint (pub_cur, CompareOperator.EQ, 1);
    assert_nonnull (pub_other_id);

    // Cross-account isolation & selective revocation.
    assert_false (pub.revoke_session ("bob@example.test", pub_other_id));
    assert_true (pub.revoke_session ("alice@example.test", pub_other_id));
    assert_false (pub.revoke_session ("alice@example.test", pub_other_id));
    assert_cmpuint (pub.list_sessions ("alice@example.test", p1).length, CompareOperator.EQ, 2);

    // revoke_other_sessions keeps p1 and bob's session intact.
    assert_cmpint (pub.revoke_other_sessions (p1), CompareOperator.EQ, 1);
    assert_nonnull (pub.find_session (p1));
    assert_null (pub.find_session (p2));
    assert_null (pub.find_session (p3));
    assert_nonnull (pub.find_session (pb1));
    assert_cmpuint (pub.list_sessions ("alice@example.test", p1).length, CompareOperator.EQ, 1);
}

private void check_public_account_rate_limit () {
    try {
        var app = new ValaReborn.Application ();
        var limiter = new RateLimiter (2, 60);
        app.add_route ("/public-login/", { "POST" }, request => {
            if (!PublicAccountHttp.check_rate_limit (request.message, limiter, "login"))
                return;
            request.respond (200, "text/plain; charset=utf-8", "ok");
        });
        app.add_route ("/public-unlimited/", { "POST" }, request => {
            if (!PublicAccountHttp.check_rate_limit (request.message, null, "login"))
                return;
            request.respond (200, "text/plain; charset=utf-8", "ok");
        });
        var server = new ValaReborn.Testing.TestServer (app);
        try {
            var client = server.client ();
            var r1 = client.post_form ("/public-login/", {});
            assert_cmpuint (r1.status, CompareOperator.EQ, 200);
            assert_cmpstr (r1.header ("X-RateLimit-Limit"), CompareOperator.EQ, "2");
            assert_cmpstr (r1.header ("X-RateLimit-Remaining"), CompareOperator.EQ, "1");

            var r2 = client.post_form ("/public-login/", {});
            assert_cmpuint (r2.status, CompareOperator.EQ, 200);
            assert_cmpstr (r2.header ("X-RateLimit-Remaining"), CompareOperator.EQ, "0");

            var r3 = client.post_form ("/public-login/", {});
            assert_cmpuint (r3.status, CompareOperator.EQ, 429);
            assert_cmpstr (r3.header ("Cache-Control"), CompareOperator.EQ, "no-store");
            assert_nonnull (r3.header ("Retry-After"));
            assert_true (r3.contains ("Trop de tentatives"));

            // Null limiter always passes.
            assert_cmpuint (client.post_form ("/public-unlimited/", {}).status, CompareOperator.EQ, 200);
        } finally {
            server.stop ();
        }
    } catch (Error error) {
        Test.fail_printf ("check_public_account_rate_limit: %s", error.message);
    }
}

private void check_admin_audit_viewer_with_db (Database db) throws Error {
    db.migrate ({ AuthStore.migration (1), AdminAudit.migration (2) });
    var store = new AuthStore (db);
    store.bootstrap_admin ("admin", "admin-mot-de-passe-123");
    store.create_account ("auditor", "auditor-mot-de-passe-123");
    store.create_account ("viewer", "viewer-mot-de-passe-123");
    store.set_permission ("auditor", "vr_admin_audit.view", true);
    store.set_permission ("viewer", "custom_audit.read", true);

    // Seed 23 audit rows to verify pagination (20 per page), HTML escaping, formula neutralization & filtering.
    for (int i = 1; i <= 22; i++) {
        AdminAudit.record (db, i % 2 == 0 ? "alice" : "bob", i % 3 == 0 ? "projects" : "tasks",
            "update", i, "cid-%d".printf (i));
    }
    AdminAudit.record (db, "=EVIL<b>", "tasks", "bulk:<script>x</script>", 99, "cid-xss");
    db.query ("UPDATE vr_admin_audit SET occurred_at = 86399 WHERE action = 'update'");
    assert (AdminAudit.list (db, null, null, 100, 0, null, "update", 86399, 86399).length == 22);
    assert (AdminAudit.list (db, null, null, 100, 0, null, "update", 86400).length == 0);

    var app = new ValaReborn.Application ();
    var executor = new DatabaseExecutor (2, 8);
    var auth = new AdminAuth.with_executor (app, store, "/admin/", executor);
    mount_admin_audit (app, "/admin/audit/", db, auth, "vr_admin_audit.view", true);
    mount_admin_audit (app, "/admin/audit-nocsv/", db, auth, "custom_audit.read", false);
    var sync_auth = new AdminAuth (app, store, "/sync-admin/");
    mount_admin_audit (app, "/sync-admin/audit/", db, sync_auth, "vr_admin_audit.view", false);

    var server = new ValaReborn.Testing.TestServer (app);
    try {
        var anon = server.client ();
        assert_cmpuint (anon.get ("/admin/audit/").status, CompareOperator.EQ, 303);
        assert_cmpuint (anon.get ("/admin/audit/export.csv").status, CompareOperator.EQ, 303);

        string? auditor_token = store.sign_in ("auditor", "auditor-mot-de-passe-123");
        string? viewer_token = store.sign_in ("viewer", "viewer-mot-de-passe-123");
        assert_nonnull (auditor_token);
        assert_nonnull (viewer_token);

        var auditor = server.client ();
        auditor.set_cookie ("vr_session", auditor_token, "/admin/");
        auditor.set_cookie ("vr_session", auditor_token, "/sync-admin/");
        var viewer = server.client ();
        viewer.set_cookie ("vr_session", viewer_token, "/admin/");

        // Permission enforcement.
        assert_cmpuint (viewer.get ("/admin/audit/").status, CompareOperator.EQ, 403);
        assert_cmpuint (auditor.get ("/admin/audit-nocsv/").status, CompareOperator.EQ, 403);
        assert_cmpuint (viewer.get ("/admin/audit-nocsv/").status, CompareOperator.EQ, 200);
        // Sync AdminAuth path works identically.
        var sync_page = auditor.get ("/sync-admin/audit/?correlation_id=cid-xss");
        assert_cmpuint (sync_page.status, CompareOperator.EQ, 200);
        assert_true (sync_page.contains ("cid-xss"));
        // CSV disabled -> 404 even when authorized.
        assert_cmpuint (viewer.get ("/admin/audit-nocsv/export.csv").status, CompareOperator.EQ, 404);
        assert_cmpuint (viewer.get ("/admin/audit-nocsv/?export=csv").status, CompareOperator.EQ, 404);
        assert_false (viewer.get ("/admin/audit-nocsv/").contains ("export.csv"));

        // Page 1 (20 newest rows including row 23 with hostile HTML/formula), plus Suivant link.
        var page1 = auditor.get ("/admin/audit/");
        assert_cmpuint (page1.status, CompareOperator.EQ, 200);
        assert_cmpstr (page1.header ("Cache-Control"), CompareOperator.EQ, "no-store");
        assert_true (page1.contains ("&lt;script&gt;x&lt;/script&gt;"));
        assert_false (page1.contains ("<script>x</script>"));
        assert_true (page1.contains ("=EVIL&lt;b&gt;"));
        assert_true (page1.contains ("?offset=20"));
        assert_false (page1.contains ("Précédent"));

        // Page 2 (remaining 3 rows) with Précédent link and no Suivant link.
        var page2 = auditor.get ("/admin/audit/?offset=20");
        assert_cmpuint (page2.status, CompareOperator.EQ, 200);
        assert_true (page2.contains ("Précédent"));
        assert_false (page2.contains ("Suivant"));
        assert_true (page2.contains ("cid-1"));
        assert_false (page2.contains ("cid-xss"));

        // Invalid offset -> 400.
        assert_cmpuint (auditor.get ("/admin/audit/?offset=-5").status, CompareOperator.EQ, 400);
        string filters = "action=update&since=0&until=1970-01-01";
        var dated = auditor.get ("/admin/audit/?" + filters);
        assert_true (dated.contains ("offset=20&amp;action=update&amp;since=0&amp;until=1970-01-01"));
        assert_true (dated.contains ("export.csv?action=update&amp;since=0&amp;until=1970-01-01"));
        assert_true (auditor.get ("/admin/audit/?offset=20&" + filters).contains ("cid-1"));
        assert_false (auditor.get ("/admin/audit/?export=csv&" + filters).contains ("cid-xss"));
        assert_true (auditor.get ("/admin/audit/?action=%22%3Cx%3E").contains ("&quot;&lt;x&gt;"));
        foreach (string invalid in new string[] { "2025-02-29", "2024-2-01", "1x", "99999999999999999999", "2&until=1" })
            assert_cmpuint (auditor.get ("/admin/audit/?since=" + invalid).status, CompareOperator.EQ, 400);

        // Filters by model, actor, correlation_id.
        var by_cid = auditor.get ("/admin/audit/?correlation_id=cid-xss");
        assert_cmpuint (by_cid.status, CompareOperator.EQ, 200);
        assert_true (by_cid.contains ("cid-xss"));
        assert_false (by_cid.contains ("cid-22"));

        var by_model = auditor.get ("/admin/audit/?model=projects&actor=alice");
        assert_cmpuint (by_model.status, CompareOperator.EQ, 200);
        assert_true (by_model.contains ("cid-6"));
        assert_false (by_model.contains ("cid-3"));

        // CSV export neutralizes leading '=' formula injection.
        var csv = auditor.get ("/admin/audit/export.csv?correlation_id=cid-xss");
        assert_cmpuint (csv.status, CompareOperator.EQ, 200);
        assert_true ("'=EVIL<b>,tasks,bulk:<script>x</script>,99," in csv.body);
        assert_false ("cid-22" in csv.body);

        // Read-only enforcement.
        assert_cmpuint (auditor.post_form ("/admin/audit/", {}).status, CompareOperator.EQ, 405);
    } finally {
        server.stop ();
    }
}

private void check_admin_audit_viewer () {
    try {
        if (ValaReborn.Testing.TestPostgresDatabase.is_configured ("VR_TEST_POSTGRES")) {
            var pg = ValaReborn.Testing.TestPostgresDatabase.from_environment ("VR_TEST_POSTGRES");
            try {
                check_admin_audit_viewer_with_db (pg.database);
            } finally {
                pg.cleanup ();
            }
        } else {
            var tmp = new ValaReborn.Testing.TempSqliteDatabase ("vr-audit-viewer");
            try {
                check_admin_audit_viewer_with_db (tmp.database);
            } finally {
                tmp.cleanup ();
            }
        }
    } catch (Error error) {
        Test.fail_printf ("check_admin_audit_viewer: %s", error.message);
    }
}

private void check_admin_sessions_ui_with_db (Database db) throws Error {
    db.migrate ({ AuthStore.migration (1), AdminAudit.migration (2) });
    var store = new AuthStore (db);
    store.bootstrap_admin ("admin", "admin-mot-de-passe-123");
    store.create_account ("alice", "alice-mot-de-passe-123");
    store.create_account ("bob", "bob-mot-de-passe-123");

    var app = new ValaReborn.Application ();
    var executor = new DatabaseExecutor (2, 8);
    var auth = new AdminAuth.with_executor (app, store, "/admin/", executor);
    mount_admin_sessions (app, "/admin/sessions/", db, auth, true);
    var sync_auth = new AdminAuth (app, store, "/sync-admin/");
    mount_admin_sessions (app, "/sync-admin/sessions/", db, sync_auth, false);

    var server = new ValaReborn.Testing.TestServer (app);
    try {
        // Unauthenticated requests redirect to login.
        var anon = server.client ();
        var anon_get = anon.get ("/admin/sessions/");
        assert_cmpuint (anon_get.status, CompareOperator.EQ, 303);
        assert_cmpstr (anon_get.location (), CompareOperator.EQ, "/admin/login/");
        assert_cmpuint (anon.post_form ("/admin/sessions/", { "action", "revoke_others" }).status, CompareOperator.EQ, 303);

        string? alice_t1 = store.sign_in ("alice", "alice-mot-de-passe-123");
        string? alice_t2 = store.sign_in ("alice", "alice-mot-de-passe-123");
        string? alice_t3 = store.sign_in ("alice", "alice-mot-de-passe-123");
        string? bob_t1 = store.sign_in ("bob", "bob-mot-de-passe-123");
        assert_nonnull (alice_t1);
        assert_nonnull (alice_t2);
        assert_nonnull (alice_t3);
        assert_nonnull (bob_t1);

        string alice_h1 = Checksum.compute_for_string (ChecksumType.SHA256, alice_t1);
        string alice_h2 = Checksum.compute_for_string (ChecksumType.SHA256, alice_t2);
        var alice_list = store.list_sessions ("alice", alice_t1);
        assert_cmpuint (alice_list.length, CompareOperator.EQ, 3);
        string alice_id1 = "";
        string alice_id2 = "";
        for (uint i = 0; i < alice_list.length; i++) {
            if (alice_list[i].is_current)
                alice_id1 = alice_list[i].id;
            else if (alice_id2 == "")
                alice_id2 = alice_list[i].id;
        }
        var bob_list = store.list_sessions ("bob", bob_t1);
        assert_cmpuint (bob_list.length, CompareOperator.EQ, 1);
        string bob_id1 = bob_list[0].id;

        var alice = server.client ();
        alice.set_cookie ("vr_session", alice_t1, "/admin/");
        alice.set_cookie ("vr_session", alice_t1, "/sync-admin/");

        // GET & HEAD on async executor path: security headers, session ids, current badge, zero token/hash leak.
        var page = alice.get ("/admin/sessions/");
        assert_cmpuint (page.status, CompareOperator.EQ, 200);
        assert_cmpstr (page.header ("Cache-Control"), CompareOperator.EQ, "no-store");
        assert_cmpstr (page.header ("X-Frame-Options"), CompareOperator.EQ, "DENY");
        assert_true (page.contains ("Sessions actives"));
        assert_true (page.contains ("Session courante"));
        assert_true (page.contains (alice_id1));
        assert_true (page.contains (alice_id2));
        assert_false (page.contains (bob_id1));
        assert_false (page.contains (alice_t1));
        assert_false (page.contains (alice_t2));
        assert_false (page.contains (alice_h1));
        assert_false (page.contains (alice_h2));
        assert_true (page.contains ("/admin/sessions/"));
        assert_cmpuint (alice.head ("/admin/sessions/").status, CompareOperator.EQ, 200);

        // Sync AdminAuth mode works identically.
        var sync_page = alice.get ("/sync-admin/sessions/");
        assert_cmpuint (sync_page.status, CompareOperator.EQ, 200);
        assert_true (sync_page.contains (alice_id1));

        // Extract CSRF token.
        var alice_sess = store.find_session (alice_t1);
        assert_nonnull (alice_sess);
        string csrf = alice_sess.csrf_token;

        // CSRF and same-origin protection.
        assert_cmpuint (alice.post_form ("/admin/sessions/", {
            "csrf", "mauvais-jeton", "action", "revoke", "session_id", alice_id2
        }).status, CompareOperator.EQ, 403);
        assert_cmpuint (alice.post_form ("/admin/sessions/", {
            "csrf", csrf, "action", "revoke", "session_id", alice_id2
        }, { "Origin", "https://evil.example" }).status, CompareOperator.EQ, 403);

        // Invalid session_id or unknown action -> 400; unsupported method -> 405.
        assert_cmpuint (alice.post_form ("/admin/sessions/", {
            "csrf", csrf, "action", "revoke", "session_id", "bad"
        }).status, CompareOperator.EQ, 400);
        assert_cmpuint (alice.post_form ("/admin/sessions/", {
            "csrf", csrf, "action", "unknown"
        }).status, CompareOperator.EQ, 400);
        assert_cmpuint (alice.delete ("/admin/sessions/").status, CompareOperator.EQ, 405);

        // Strict cross-account isolation: Alice cannot revoke Bob's session_id.
        assert_cmpuint (alice.post_form ("/admin/sessions/", {
            "csrf", csrf, "action", "revoke", "session_id", bob_id1
        }).status, CompareOperator.EQ, 404);
        assert_nonnull (store.find_session (bob_t1));

        // Revoke one specific other session of Alice -> 303 back to /admin/sessions/ + audit entry.
        var rev_one = alice.post_form ("/admin/sessions/", {
            "csrf", csrf, "action", "revoke", "session_id", alice_id2
        }, { "X-Request-ID", "sess-revoke-one-42" });
        assert_cmpuint (rev_one.status, CompareOperator.EQ, 303);
        assert_cmpstr (rev_one.location (), CompareOperator.EQ, "/admin/sessions/");
        assert_cmpuint (store.list_sessions ("alice", alice_t1).length, CompareOperator.EQ, 2);

        // Revoke all other sessions -> keeps current session active, logs audit entry.
        var rev_others = alice.post_form ("/admin/sessions/", {
            "csrf", csrf, "action", "revoke_others"
        }, { "X-Request-ID", "sess-revoke-others-43" });
        assert_cmpuint (rev_others.status, CompareOperator.EQ, 303);
        assert_cmpstr (rev_others.location (), CompareOperator.EQ, "/admin/sessions/");
        assert_cmpuint (store.list_sessions ("alice", alice_t1).length, CompareOperator.EQ, 1);
        assert_nonnull (store.find_session (alice_t1));
        assert_null (store.find_session (alice_t2));
        assert_null (store.find_session (alice_t3));

        // Verify audit entries were recorded with correlation IDs.
        var audit_one = AdminAudit.list (db, "vr_sessions", "alice", 10, 0, "sess-revoke-one-42");
        assert_cmpuint (audit_one.length, CompareOperator.EQ, 1);
        assert_cmpstr (audit_one[0].get (3), CompareOperator.EQ, "revoke_session");
        var audit_others = AdminAudit.list (db, "vr_sessions", "alice", 10, 0, "sess-revoke-others-43");
        assert_cmpuint (audit_others.length, CompareOperator.EQ, 1);
        assert_cmpstr (audit_others[0].get (3), CompareOperator.EQ, "revoke_other_sessions");

        // Revoking the current session clears vr_session cookie and redirects to login.
        var rev_self = alice.post_form ("/admin/sessions/", {
            "csrf", csrf, "action", "revoke", "session_id", alice_id1
        });
        assert_cmpuint (rev_self.status, CompareOperator.EQ, 303);
        assert_cmpstr (rev_self.location (), CompareOperator.EQ, "/admin/login/");
        assert_null (store.find_session (alice_t1));
        bool cleared = false;
        foreach (string header in rev_self.header_values ("Set-Cookie")) {
            if ("vr_session=;" in header && "Max-Age=0" in header)
                cleared = true;
        }
        assert_true (cleared);
        // Bob's session remained untouched throughout.
        assert_nonnull (store.find_session (bob_t1));
    } finally {
        server.stop ();
    }
}

private void check_admin_sessions_ui () {
    try {
        if (ValaReborn.Testing.TestPostgresDatabase.is_configured ("VR_TEST_POSTGRES")) {
            var pg = ValaReborn.Testing.TestPostgresDatabase.from_environment ("VR_TEST_POSTGRES");
            try {
                check_admin_sessions_ui_with_db (pg.database);
            } finally {
                pg.cleanup ();
            }
        } else {
            var tmp = new ValaReborn.Testing.TempSqliteDatabase ("vr-admin-sessions");
            try {
                check_admin_sessions_ui_with_db (tmp.database);
            } finally {
                tmp.cleanup ();
            }
        }
    } catch (Error error) {
        Test.fail_printf ("check_admin_sessions_ui: %s", error.message);
    }
}

private void check_trusted_proxies () {
    try {
        // 1. CIDR IPv4 / IPv6 matching & validation.
        var loopback = TrustedProxies.loopback ();
        assert_null (TrustedProxies.parse (null));
        assert_null (TrustedProxies.parse (" "));
        assert_true (TrustedProxies.parse ("loopback").is_trusted ("::1"));
        assert_true (TrustedProxies.parse ("::1, 10.0.0.0/8").is_trusted ("10.0.0.1"));
        try {
            TrustedProxies.parse ("::1,invalid");
            assert_not_reached ();
        } catch (IOError.INVALID_ARGUMENT error) {}
        assert_true (loopback.is_trusted ("127.0.0.1"));
        assert_true (loopback.is_trusted ("127.0.1.9"));
        assert_true (loopback.is_trusted ("::1"));
        assert_true (loopback.is_trusted ("[::1]"));
        assert_true (loopback.is_trusted ("::ffff:127.0.0.1"));
        assert_false (loopback.is_trusted ("10.0.0.1"));
        assert_false (loopback.is_trusted ("198.51.100.10"));
        assert_false (loopback.is_trusted ("2001:db8::1"));
        assert_false (loopback.is_trusted ("not-an-ip"));
        assert_false (loopback.is_trusted (null));

        var custom = new TrustedProxies ({ "10.0.0.0/8", "192.168.1.5", "fd00::/8", "2001:db8:abcd::1/128" });
        assert_true (custom.is_trusted ("10.24.0.9"));
        assert_true (custom.is_trusted ("192.168.1.5"));
        assert_false (custom.is_trusted ("192.168.1.6"));
        assert_true (custom.is_trusted ("fd12:3456::1"));
        assert_true (custom.is_trusted ("2001:db8:abcd::1"));
        assert_false (custom.is_trusted ("2001:db8:abcd::2"));
        assert_false (custom.is_trusted ("127.0.0.1"));

        bool bad_cidr_rejected = false;
        try {
            new TrustedProxies ({ "999.999.999.999/8" });
        } catch (IOError.INVALID_ARGUMENT expected) {
            bad_cidr_rejected = true;
        }
        assert_true (bad_cidr_rejected);

        // 2. Trusted multi-hop proxy server (127.0.0.0/8 + 10.0.0.0/8 + fd00::/8).
        var db_tmp = new ValaReborn.Testing.TempSqliteDatabase ("vr-trusted-proxies");
        try {
            db_tmp.migrate ({ AuthStore.migration (1) });
            var auth_store = new AuthStore (db_tmp.database);

            var trusted_chain = TrustedProxies.loopback ();
            trusted_chain.add ("10.0.0.0/8");
            trusted_chain.add ("fd00::/8");

            var trusted_app = new ValaReborn.Application ();
            trusted_app.trusted_proxies = trusted_chain;
            var trusted_headers = new SecurityHeaders.strict (false, 86400, false);
            trusted_headers.trusted_proxies = trusted_chain;
            trusted_app.security_headers = trusted_headers;
            new AdminAuth (trusted_app, auth_store, "/admin/");

            var trusted_limiter = new RateLimiter (2, 60);
            trusted_limiter.trusted_proxies = trusted_chain;
            trusted_app.add_route ("/whoami", { "GET" }, request => {
                string resolved = trusted_chain.resolve_client_ip (request.message);
                bool https = trusted_chain.is_https (request.message);
                request.respond (200, "text/plain; charset=utf-8",
                    "%s|%s".printf (resolved, https ? "https" : "http"));
            }).use (trusted_limiter.middleware ("trusted"));

            var trusted_server = new ValaReborn.Testing.TestServer (trusted_app);
            try {
                var client = trusted_server.client ();
                // Right-to-left walk stops at first untrusted hop (ignores spoofed 9.9.9.9).
                var r1 = client.get ("/whoami", {
                    "X-Forwarded-For", "9.9.9.9, 198.51.100.42, 10.0.0.5",
                    "X-Forwarded-Proto", "https"
                });
                assert_cmpuint (r1.status, CompareOperator.EQ, 200);
                assert_cmpstr (r1.body, CompareOperator.EQ, "198.51.100.42|https");
                assert_cmpstr (r1.header ("Strict-Transport-Security"), CompareOperator.EQ, "max-age=86400");

                // Rotating spoofed leftmost hop still hits the same 198.51.100.42 rate-limit bucket!
                var r2 = client.get ("/whoami", {
                    "X-Forwarded-For", "8.8.8.8, 198.51.100.42, 10.0.0.9",
                    "X-Forwarded-Proto", "https, http"
                });
                assert_cmpuint (r2.status, CompareOperator.EQ, 200);
                assert_cmpstr (r2.body, CompareOperator.EQ, "198.51.100.42|http");
                assert_null (r2.header ("Strict-Transport-Security"));

                var r3 = client.get ("/whoami", {
                    "X-Forwarded-For", "7.7.7.7, 198.51.100.42"
                });
                assert_cmpuint (r3.status, CompareOperator.EQ, 429);

                // Distinct IPv6 client behind trusted IPv6 proxy gets its own bucket.
                var r_v6 = client.get ("/whoami", {
                    "X-Forwarded-For", "2001:db8::99, fd00::5"
                });
                assert_cmpuint (r_v6.status, CompareOperator.EQ, 200);
                assert_cmpstr (r_v6.body, CompareOperator.EQ, "2001:db8::99|http");

                // Malformed X-Forwarded-For falls back safely to peer IP.
                var r_bad = client.get ("/whoami", { "X-Forwarded-For", "not-an-ip" });
                assert_cmpuint (r_bad.status, CompareOperator.EQ, 200);
                assert_cmpstr (r_bad.body, CompareOperator.EQ, "127.0.0.1|http");

                // All-trusted X-Forwarded-For returns leftmost trusted hop.
                var r_all = client.get ("/whoami", { "X-Forwarded-For", "10.0.0.2, 10.0.0.5" });
                assert_cmpuint (r_all.status, CompareOperator.EQ, 200);
                assert_cmpstr (r_all.body, CompareOperator.EQ, "10.0.0.2|http");

                // Application.uses_https emits Secure cookie when trusted proxy sends X-Forwarded-Proto: https.
                var login_https = client.get ("/admin/login/", { "X-Forwarded-Proto", "https" });
                assert_cmpuint (login_https.status, CompareOperator.EQ, 200);
                bool has_secure = false;
                foreach (string set_cookie in login_https.header_values ("Set-Cookie")) {
                    if ("vr_login_csrf=" in set_cookie && "; Secure" in set_cookie)
                        has_secure = true;
                }
                assert_true (has_secure);
            } finally {
                trusted_server.stop ();
            }

            // 3. Untrusted peer (127.0.0.1 NOT in trusted list) forging X-Forwarded-For and X-Forwarded-Proto.
            var untrusted_policy = new TrustedProxies ({ "10.0.0.0/8" });
            var strict_app = new ValaReborn.Application ();
            strict_app.trusted_proxies = untrusted_policy;
            var strict_headers = new SecurityHeaders.strict (false, 86400, true);
            strict_headers.trusted_proxies = untrusted_policy;
            strict_app.security_headers = strict_headers;
            new AdminAuth (strict_app, auth_store, "/admin/");

            var strict_limiter = new RateLimiter (2, 60);
            strict_limiter.trust_forwarded_for = true;
            strict_limiter.trusted_proxies = untrusted_policy;
            strict_app.add_route ("/ping", { "GET" }, request => {
                request.respond (200, "text/plain; charset=utf-8",
                    untrusted_policy.resolve_client_ip (request.message));
            }).use (strict_limiter.middleware ("strict"));

            var strict_server = new ValaReborn.Testing.TestServer (strict_app);
            try {
                var attacker = strict_server.client ();
                // Forged X-Forwarded-For + X-Forwarded-Proto are completely ignored.
                var a1 = attacker.get ("/ping", {
                    "X-Forwarded-For", "198.51.100.1",
                    "X-Forwarded-Proto", "https"
                });
                assert_cmpuint (a1.status, CompareOperator.EQ, 200);
                assert_cmpstr (a1.body, CompareOperator.EQ, "127.0.0.1");
                assert_null (a1.header ("Strict-Transport-Security"));

                var a2 = attacker.get ("/ping", {
                    "X-Forwarded-For", "198.51.100.2",
                    "X-Forwarded-Proto", "https"
                });
                assert_cmpuint (a2.status, CompareOperator.EQ, 200);

                // 3rd request with yet another forged IP still triggers 429 on real peer 127.0.0.1!
                var a3 = attacker.get ("/ping", {
                    "X-Forwarded-For", "198.51.100.3",
                    "X-Forwarded-Proto", "https"
                });
                assert_cmpuint (a3.status, CompareOperator.EQ, 429);

                // Forged X-Forwarded-Proto does NOT cause Secure cookie flag.
                var forged_login = attacker.get ("/admin/login/", { "X-Forwarded-Proto", "https" });
                assert_cmpuint (forged_login.status, CompareOperator.EQ, 200);
                foreach (string set_cookie in forged_login.header_values ("Set-Cookie")) {
                    if ("vr_login_csrf=" in set_cookie)
                        assert_false ("; Secure" in set_cookie);
                }
            } finally {
                strict_server.stop ();
            }
        } finally {
            db_tmp.cleanup ();
        }
    } catch (Error error) {
        Test.fail_printf ("check_trusted_proxies: %s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/render/modes", render_modes);
    Test.add_func ("/render/keyed-reconciliation", keyed_reconciliation);
    Test.add_func ("/render/async-mount", async_mount);
    Test.add_func ("/forms/memory-and-field-validation", forms_memory_and_field_validation);
    Test.add_func ("/forms/cross-field-rules", forms_cross_field_rules);
    Test.add_func ("/render/local-list", local_list);
    Test.add_func ("/http/router", http_router);
    Test.add_func ("/database/crud-and-migrations", database);
    Test.add_func ("/database/composable-orm", () => check_database_in_isolation (check_composable_orm));
    Test.add_func ("/database/full-text-search", () => check_database_in_isolation (check_full_text_search));
    Test.add_func ("/database/migration-plans-and-backup",
        () => check_database_in_isolation (check_migration_plans_and_backup));
    Test.add_func ("/authorization/transversal-policy", transversal_authz);
    Test.add_func ("/jobs/durable-queue", () => check_database_in_isolation (check_jobs_queue));
    Test.add_func ("/jobs/background-polling", check_jobs_background_polling);
    Test.add_func ("/media/storage-and-policy", () => check_database_in_isolation (check_media_storage));
    Test.add_func ("/i18n/catalog-plurals-negotiation", check_i18n);
    Test.add_func ("/observability/correlation-logs-metrics",
        () => check_database_in_isolation (check_observability));
    Test.add_func ("/database/nested-relations", () => check_database_in_isolation ((db) => check_nested_relations (db)));
    Test.add_func ("/database/schema-migrations/fresh", () => schema_migrations (false));
    Test.add_func ("/database/schema-migrations/upgrade", () => schema_migrations (true));
    Test.add_func ("/database/schema-migrations/identifiers", schema_migration_identifiers);
    Test.add_func ("/database/schema-drops", schema_drops);
    Test.add_func ("/database/column-changes", () => check_database_in_isolation (check_column_changes));
    Test.add_func ("/database/public-account-migration",
        () => check_database_in_isolation ((db) => public_account_migration (db)));
    Test.add_func ("/auth/session-management",
        () => check_database_in_isolation (check_session_management));
    Test.add_func ("/auth/public-account-rate-limit", check_public_account_rate_limit);
    Test.add_func ("/database/worker-pool", database_pool);
    Test.add_func ("/rate-limit/local-and-http-middleware", check_rate_limiter);
    Test.add_func ("/security/headers-cors-admin-limiter", check_security_headers_cors_and_admin_limiter);
    Test.add_func ("/security/trusted-proxies", check_trusted_proxies);
    Test.add_func ("/admin/csv-export-escaping", check_admin_csv_export);
    Test.add_func ("/admin/full-text-search", () => check_database_in_isolation (check_admin_full_text_search));
    Test.add_func ("/admin/audit-viewer", check_admin_audit_viewer);
    Test.add_func ("/admin/sessions-ui", check_admin_sessions_ui);
    Test.add_func ("/private-circuits/hardening-and-correlation", check_private_circuit_hardening);
    Test.add_func ("/redis/cache-round-trip", redis_cache);
    Test.add_func ("/redis/rate-limit-round-trip", redis_rate_limit);
    return Test.run ();
}
