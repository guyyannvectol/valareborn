using ValaReborn;

private class TestComponent : Component {
    public override string render () { return "<p>rendu</p>"; }
}

private void render_modes () {
    var app = new ValaReborn.Application ();
    app.render_mode = RenderMode.INTERACTIVE_SERVER;
    app.add_page ("/", "Test", () => new ValaReborn.Mount (new TestComponent ()),
        RenderMode.STATIC, true);
    try {
        string directory = DirUtils.make_tmp ("valareborn-test-XXXXXX");
        app.export_static (directory);
        string path = Path.build_filename (directory, "index.html");
        string html;
        FileUtils.get_contents (path, out html);
        assert ("<p>rendu</p>" in html);
        assert (!("data-vr-mode" in html));
        FileUtils.unlink (path);
        FileUtils.unlink (Path.build_filename (directory, "_vr", "runtime.js"));
        FileUtils.unlink (Path.build_filename (directory, "_vr", "style.css"));
        DirUtils.remove (Path.build_filename (directory, "_vr"));
        DirUtils.remove (directory);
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

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/render/modes", render_modes);
    Test.add_func ("/render/local-list", local_list);
    Test.add_func ("/http/router", http_router);
    Test.add_func ("/database/crud-and-migrations", database);
    Test.add_func ("/redis/cache-round-trip", redis_cache);
    return Test.run ();
}
