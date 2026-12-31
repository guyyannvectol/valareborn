using ValaReborn;
using ValaReborn.Testing;

private class DashboardComponent : Component {
    private string username;
    private int64 total_projects;
    private int64 total_tags;

    public DashboardComponent (string username, int64 total_projects, int64 total_tags) {
        this.username = username;
        this.total_projects = total_projects;
        this.total_tags = total_tags;
    }

    public override string render () {
        return "<section><h1>Tableau de bord de %s</h1><p>Projets : %s</p><p>Étiquettes : %s</p></section>".printf (
            Markup.escape_text (username),
            total_projects.to_string (),
            total_tags.to_string ()
        );
    }
}

private class RealisticAppFixture : Object {
    public TempSqliteDatabase temp_db;
    public Database db;
    public AuthStore auth;
    public Model project_model;
    public Model tag_model;
    public ManyToMany project_tags;
    public ValaReborn.Application app;
    public TestServer server;

    public RealisticAppFixture () throws Error {
        temp_db = new TempSqliteDatabase ("vr-realistic-app");
        db = temp_db.database;

        project_model = new Model.with_fields ("projects", "Projets", {
            new TextField ("title", "Titre", 120),
            new TextField ("owner", "Propriétaire", 80),
            new IntegerField ("priority", "Priorité")
        });
        tag_model = new Model.with_fields ("tags", "Étiquettes", {
            new TextField ("name", "Nom", 60)
        });
        project_tags = new ManyToMany ("project_tags", project_model, tag_model);

        db.migrate ({
            AuthStore.migration (1),
            project_model.create_table (2),
            tag_model.create_table (3),
            project_tags.create_table (4)
        });

        auth = new AuthStore (db);
        auth.bootstrap_admin ("alice", "MotDePasseTest!2026");

        // Seed tags and initial projects.
        int64 tag_arm = tag_model.insert (db, { "arm64" });
        int64 tag_ssr = tag_model.insert (db, { "ssr" });
        int64 tag_orm = tag_model.insert (db, { "orm" });

        int64 p1 = project_model.insert (db, { "Portail ARM", "alice", "1" });
        int64 p2 = project_model.insert (db, { "Catalogue SSR", "alice", "2" });
        int64 p3 = project_model.insert (db, { "Migration SQL", "alice", "3" });
        project_tags.replace (db, p1, { tag_arm, tag_ssr });
        project_tags.replace (db, p2, { tag_ssr });
        project_tags.replace (db, p3, { tag_orm, tag_arm });

        app = new ValaReborn.Application ();
        mount_routes ();
        server = new TestServer (app);
    }

    private AccountSession? require_session (HttpRequest request) {
        string? cookie_header = request.message.get_request_headers ().get_one ("Cookie");
        if (cookie_header == null)
            return null;
        foreach (string part in cookie_header.split (";")) {
            string trimmed = part.strip ();
            if (trimmed.has_prefix ("vr_test_session=")) {
                string token = trimmed.substring ("vr_test_session=".length);
                try {
                    return auth.find_session (token);
                } catch (DatabaseError error) {
                    return null;
                }
            }
        }
        return null;
    }

    private void mount_routes () throws RouteError {
        // Authentication endpoint (form-based login issuing HttpOnly session cookie).
        app.add_route ("/login/", { "POST" }, request => {
            uint status;
            var form = FormData.read (request.message, out status);
            if (form == null) {
                request.respond (status, "application/json", "{\"error\":\"formulaire invalide\"}");
                return;
            }
            string user = form.lookup ("username") ?? "";
            string pass = form.lookup ("password") ?? "";
            try {
                string? token = auth.sign_in (user, pass);
                if (token == null) {
                    request.respond (401, "application/json", "{\"error\":\"identifiants invalides\"}");
                    return;
                }
                request.message.get_response_headers ().append ("Set-Cookie",
                    "vr_test_session=%s; Path=/; HttpOnly; SameSite=Lax".printf (token));
                request.respond (200, "application/json", "{\"ok\":true,\"user\":\"%s\"}".printf (user));
            } catch (Error error) {
                request.respond (500, "application/json", "{\"error\":\"erreur interne\"}");
            }
        });

        // Protected SSR dashboard.
        app.add_route ("/dashboard/", { "GET" }, request => {
            var session = require_session (request);
            if (session == null) {
                request.respond (401, "text/plain; charset=utf-8", "Authentification requise");
                return;
            }
            try {
                int64 proj_count = project_model.query ().count (db);
                int64 tag_count = tag_model.query ().count (db);
                app.respond_page (request.message, "Tableau de bord",
                    new ValaReborn.Mount (new DashboardComponent (session.username, proj_count, tag_count)),
                    RenderMode.STATIC);
            } catch (DatabaseError error) {
                request.respond (500, "text/plain; charset=utf-8", error.message);
            }
        });

        // Paginated JSON list + transactional creation with tags.
        app.add_route ("/api/projects/", { "GET", "POST" }, request => {
            var session = require_session (request);
            if (session == null) {
                request.respond (401, "application/json", "{\"error\":\"authentification requise\"}");
                return;
            }
            if (request.message.get_method () == "GET") {
                int page = 1;
                int per_page = 2;
                string? page_raw = request.query_param ("page");
                string? per_raw = request.query_param ("per_page");
                if (page_raw != null && (!int.try_parse (page_raw, out page) || page < 1)) {
                    request.respond (400, "application/json", "{\"error\":\"paramètre page invalide\"}");
                    return;
                }
                if (per_raw != null && (!int.try_parse (per_raw, out per_page) || per_page < 1 || per_page > 50)) {
                    request.respond (400, "application/json", "{\"error\":\"paramètre per_page invalide\"}");
                    return;
                }
                try {
                    int64 total = project_model.query ().count (db);
                    var rows = project_model.query ()
                        .order ("id", false)
                        .page (page, per_page)
                        .list (db);
                    var json = new StringBuilder ();
                    json.append_printf ("{\"page\":%d,\"per_page\":%d,\"total\":%" + int64.FORMAT + ",\"items\":[",
                        page, per_page, total);
                    for (uint i = 0; i < rows.length; i++) {
                        if (i > 0)
                            json.append_c (',');
                        json.append_printf ("{\"id\":%s,\"title\":\"%s\",\"priority\":%s}",
                            rows[i].get (0), rows[i].get (1), rows[i].get (3));
                    }
                    json.append ("]}");
                    request.respond (200, "application/json; charset=utf-8", json.str);
                } catch (DatabaseError error) {
                    request.respond (500, "application/json", "{\"error\":\"erreur sql\"}");
                }
                return;
            }

            // POST /api/projects/ — transactional creation (project + tag associations).
            uint status;
            var body = FormData.read_with_encodings (request.message, FormEncoding.JSON, out status);
            if (body == null) {
                request.respond (400, "application/json", "{\"error\":\"corps JSON invalide\"}");
                return;
            }
            string title = (body.lookup ("title") ?? "").strip ();
            string prio_raw = body.lookup ("priority") ?? "";
            string tags_raw = body.lookup ("tags") ?? "";
            int priority = 0;
            if (title == "" || !int.try_parse (prio_raw, out priority) || priority < 1 || priority > 10) {
                request.respond (400, "application/json", "{\"error\":\"champs invalides\"}");
                return;
            }

            int64 created_id = 0;
            try {
                db.transaction (() => {
                    created_id = project_model.insert (db, { title, session.username, priority.to_string () });
                    if (tags_raw != "") {
                        int64[] tag_ids = {};
                        foreach (string raw_tag in tags_raw.split (",")) {
                            string name = raw_tag.strip ();
                            if (name == "")
                                continue;
                            var found = tag_model.query ().filter (new Filter ("name", name)).list (db);
                            if (found.length == 0)
                                throw new DatabaseError.INVALID_VALUE ("étiquette inconnue : " + name);
                            tag_ids += found[0].get_integer (0) ?? 0;
                        }
                        if (tag_ids.length > 0)
                            project_tags.replace (db, created_id, tag_ids);
                    }
                });
                request.respond (201, "application/json; charset=utf-8",
                    ("{\"id\":%" + int64.FORMAT + ",\"title\":\"%s\"}").printf (created_id, title));
            } catch (DatabaseError.INVALID_VALUE error) {
                request.respond (400, "application/json", "{\"error\":\"étiquette inconnue\"}");
            } catch (DatabaseError error) {
                request.respond (500, "application/json", "{\"error\":\"échec transaction\"}");
            }
        });

        // Detail endpoint with ManyToMany tags join.
        app.add_route ("/api/projects/{id}/", { "GET" }, request => {
            var session = require_session (request);
            if (session == null) {
                request.respond (401, "application/json", "{\"error\":\"authentification requise\"}");
                return;
            }
            int64 project_id;
            if (!int64.try_parse (request.param ("id") ?? "", out project_id) || project_id < 1) {
                request.respond (404, "application/json", "{\"error\":\"projet introuvable\"}");
                return;
            }
            try {
                var rows = project_model.query ().filter (new Filter ("id", project_id.to_string ())).list (db);
                if (rows.length == 0) {
                    request.respond (404, "application/json", "{\"error\":\"projet introuvable\"}");
                    return;
                }
                var tag_rows = project_tags.list (db, project_id);
                var json = new StringBuilder ();
                json.append_printf ("{\"id\":%s,\"title\":\"%s\",\"owner\":\"%s\",\"priority\":%s,\"tags\":[",
                    rows[0].get (0), rows[0].get (1), rows[0].get (2), rows[0].get (3));
                for (uint i = 0; i < tag_rows.length; i++) {
                    if (i > 0)
                        json.append_c (',');
                    json.append_printf ("\"%s\"", tag_rows[i].get (1));
                }
                json.append ("]}");
                request.respond (200, "application/json; charset=utf-8", json.str);
            } catch (DatabaseError error) {
                request.respond (500, "application/json", "{\"error\":\"erreur sql\"}");
            }
        });
    }

    public void teardown () {
        server.stop ();
        temp_db.cleanup ();
    }
}

private void test_server_lifecycle_and_requests () {
    try {
        var app = new ValaReborn.Application ();
        app.add_route ("/echo/", { "GET", "POST" }, request => {
            string custom = request.message.get_request_headers ().get_one ("X-Custom") ?? "";
            string cookie = request.message.get_request_headers ().get_one ("Cookie") ?? "";
            var body = request.message.get_request_body ().flatten ();
            unowned uint8[] data = body.get_data ();
            var copy = new uint8[data.length + 1];
            if (data.length > 0)
                Memory.copy (copy, data, data.length);
            copy[data.length] = 0;
            request.message.get_response_headers ().replace ("X-Seen-Custom", custom);
            request.message.get_response_headers ().replace ("X-Seen-Cookie", cookie);
            request.respond (200, "text/plain; charset=utf-8", (string) copy);
        });
        app.add_route ("/redirect/", { "GET" }, request => {
            request.message.get_response_headers ().replace ("Location", "/echo/");
            request.message.get_response_headers ().append ("Set-Cookie", "step=redirected; Path=/");
            request.respond (302, "text/plain; charset=utf-8", "");
        });

        var server = new TestServer (app);
        assert_true (server.running);
        assert_cmpuint (server.port, CompareOperator.GT, 0);
        assert_true (server.url.has_prefix ("http://127.0.0.1:"));
        assert_cmpstr (app.local_url, CompareOperator.EQ, server.url);

        var client = server.client ();
        client.set_header ("X-Custom", "vala-native");
        client.set_cookie ("theme", "compact");

        var raw = client.post_raw ("/echo/", "application/octet-stream", new Bytes ("brut-42".data));
        assert_cmpuint (raw.status, CompareOperator.EQ, 200);
        assert_cmpstr (raw.body, CompareOperator.EQ, "brut-42");
        assert_cmpstr (raw.header ("x-seen-custom"), CompareOperator.EQ, "vala-native");
        assert_true ("theme=compact" in (raw.header ("X-Seen-Cookie") ?? ""));

        var redir = client.get ("/redirect/");
        assert_cmpuint (redir.status, CompareOperator.EQ, 302);
        assert_true (redir.is_redirect ());
        assert_cmpstr (redir.location (), CompareOperator.EQ, "/echo/");
        assert_cmpstr (redir.cookie ("step"), CompareOperator.EQ, "redirected");
        assert_cmpstr (client.get_cookie ("step"), CompareOperator.EQ, "redirected");

        client.clear_cookies ();
        assert_null (client.get_cookie ("step"));

        server.stop ();
        server.stop (); // Idempotent stop.
        assert_false (server.running);
        assert_cmpuint (app.bound_port, CompareOperator.EQ, 0);
        assert_null (app.local_url);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_realistic_integration_workflow () {
    try {
        var fixture = new RealisticAppFixture ();
        var client = fixture.server.client ();

        // 1. Unauthenticated requests -> 401.
        var unauth_dash = client.get ("/dashboard/");
        assert_cmpuint (unauth_dash.status, CompareOperator.EQ, 401);
        var unauth_list = client.get ("/api/projects/");
        assert_cmpuint (unauth_list.status, CompareOperator.EQ, 401);
        var unauth_detail = client.get ("/api/projects/1/");
        assert_cmpuint (unauth_detail.status, CompareOperator.EQ, 401);

        // 2. Wrong credentials -> 401; valid login -> 200 + session cookie stored in jar.
        var bad_login = client.post_form ("/login/", { "username", "alice", "password", "mauvais" });
        assert_cmpuint (bad_login.status, CompareOperator.EQ, 401);

        var ok_login = client.post_form ("/login/", { "username", "alice", "password", "MotDePasseTest!2026" });
        assert_cmpuint (ok_login.status, CompareOperator.EQ, 200);
        assert_true (ok_login.json_bool ("ok") == true);
        assert_nonnull (ok_login.cookie ("vr_test_session"));
        assert_nonnull (client.get_cookie ("vr_test_session"));

        // 3. Authenticated SSR dashboard.
        var dash = client.get ("/dashboard/");
        assert_cmpuint (dash.status, CompareOperator.EQ, 200);
        assert_true ("text/html" in (dash.content_type () ?? ""));
        assert_true (dash.contains ("<h1>Tableau de bord de alice</h1>"));
        assert_true (dash.contains ("<p>Projets : 3</p>"));
        assert_true (dash.contains ("<p>Étiquettes : 3</p>"));

        // 4. Paginated list (page 1 & page 2) + invalid pagination (400).
        var page1 = client.get ("/api/projects/?page=1&per_page=2");
        assert_cmpuint (page1.status, CompareOperator.EQ, 200);
        assert_true (page1.is_valid_json ());
        assert_cmpint ((int) (page1.json_int ("total") ?? -1), CompareOperator.EQ, 3);
        assert_cmpint (page1.json_array_length ("items"), CompareOperator.EQ, 2);
        assert_true (page1.contains ("Portail ARM"));
        assert_true (page1.contains ("Catalogue SSR"));

        var page2 = client.get ("/api/projects/?page=2&per_page=2");
        assert_cmpuint (page2.status, CompareOperator.EQ, 200);
        assert_cmpint (page2.json_array_length ("items"), CompareOperator.EQ, 1);
        assert_true (page2.contains ("Migration SQL"));

        var bad_page = client.get ("/api/projects/?page=0");
        assert_cmpuint (bad_page.status, CompareOperator.EQ, 400);

        // 5. Detail with ManyToMany tags join + 404 cases.
        var detail = client.get ("/api/projects/1/");
        assert_cmpuint (detail.status, CompareOperator.EQ, 200);
        assert_cmpstr (detail.json_string ("title"), CompareOperator.EQ, "Portail ARM");
        assert_cmpint (detail.json_array_length ("tags"), CompareOperator.EQ, 2);
        assert_true (detail.contains ("\"arm64\""));
        assert_true (detail.contains ("\"ssr\""));

        var missing = client.get ("/api/projects/9999/");
        assert_cmpuint (missing.status, CompareOperator.EQ, 404);
        var invalid_id = client.get ("/api/projects/abc/");
        assert_cmpuint (invalid_id.status, CompareOperator.EQ, 404);

        // 6. Transactional creation: failure rolls back cleanly (400), valid succeeds (201).
        var bad_json = client.post_text ("/api/projects/", "{json casse", "application/json");
        assert_cmpuint (bad_json.status, CompareOperator.EQ, 400);

        var rollback_tx = client.post_json ("/api/projects/",
            "{\"title\":\"Projet Annule\",\"priority\":\"2\",\"tags\":\"arm64,inconnue\"}");
        assert_cmpuint (rollback_tx.status, CompareOperator.EQ, 400);
        // Confirm rollback: still 3 projects total!
        var after_rollback = client.get ("/api/projects/?page=1&per_page=10");
        assert_cmpint ((int) (after_rollback.json_int ("total") ?? -1), CompareOperator.EQ, 3);
        assert_false (after_rollback.contains ("Projet Annule"));

        var created = client.post_json ("/api/projects/",
            "{\"title\":\"Suite Vala\",\"priority\":\"4\",\"tags\":\"arm64,orm\"}");
        assert_cmpuint (created.status, CompareOperator.EQ, 201);
        int64 new_id = created.json_int ("id") ?? 0;
        assert_true (new_id > 0);

        var created_detail = client.get (("/api/projects/%" + int64.FORMAT + "/").printf (new_id));
        assert_cmpuint (created_detail.status, CompareOperator.EQ, 200);
        assert_cmpstr (created_detail.json_string ("title"), CompareOperator.EQ, "Suite Vala");
        assert_cmpint (created_detail.json_array_length ("tags"), CompareOperator.EQ, 2);
        assert_true (created_detail.contains ("\"arm64\""));
        assert_true (created_detail.contains ("\"orm\""));

        string db_dir = fixture.temp_db.directory;
        string db_path = fixture.temp_db.path;
        fixture.teardown ();
        assert_false (FileUtils.test (db_path, FileTest.EXISTS));
        assert_false (FileUtils.test (db_dir, FileTest.EXISTS));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_postgres_safety_guard () {
    // Reject remote hosts by default.
    try {
        new TestPostgresDatabase ("postgresql://prod-db.example.com/myapp_test");
        Test.fail_printf ("Un hôte distant doit être refusé par défaut");
    } catch (TestError.UNSAFE_DATABASE expected) {
    } catch (Error error) {
        Test.fail_printf ("Erreur inattendue : %s", error.message);
    }

    // Reject production-looking database names on localhost.
    try {
        new TestPostgresDatabase ("postgresql://127.0.0.1/production_app");
        Test.fail_printf ("Une base de nom production_app doit être refusée");
    } catch (TestError.UNSAFE_DATABASE expected) {
    } catch (Error error) {
        Test.fail_printf ("Erreur inattendue : %s", error.message);
    }

    // If VR_TEST_POSTGRES is set in the environment, exercise isolated schema creation & cleanup.
    if (TestPostgresDatabase.is_configured ()) {
        try {
            var pg = TestPostgresDatabase.from_environment ();
            assert_nonnull (pg);
            var model = new Model.with_fields ("items", "Articles", {
                new TextField ("label", "Libellé", 80)
            });
            pg.migrate ({ model.create_table (1) });
            int64 id = model.insert (pg.database, { "Isolé dans " + pg.schema_name });
            assert_true (id > 0);
            pg.cleanup ();
        } catch (Error error) {
            Test.fail_printf ("Échec TestPostgresDatabase : %s", error.message);
        }
    }
}

private class CounterTestComponent : Component {
    private int count;

    public override string render () {
        return "<output>%d</output><button data-vr-event=\"1\">+</button>".printf (count);
    }

    public override bool dispatch_payload (int event_id, string payload) {
        if (event_id == 1) {
            count++;
            return true;
        }
        return false;
    }
}

private void test_multipart_and_websocket_helpers () {
    try {
        var app = new ValaReborn.Application ();
        app.add_route ("/upload/", { "POST" }, request => {
            uint status;
            var form = FormData.read_with_encodings (request.message, FormEncoding.MULTIPART, out status);
            if (form == null) {
                request.respond (status, "application/json", "{\"error\":\"multipart invalide\"}");
                return;
            }
            string title = form.lookup ("titre") ?? "";
            var file = form.lookup_file ("document");
            if (file == null) {
                request.respond (422, "application/json", "{\"error\":\"fichier manquant\"}");
                return;
            }
            request.respond (201, "application/json; charset=utf-8",
                "{\"titre\":\"%s\",\"filename\":\"%s\",\"size\":%u,\"content_type\":\"%s\"}".printf (
                    title, file.filename, (uint) file.bytes.get_size (), file.content_type ?? ""));
        });

        app.add_page_route ("/compteur/", "Compteur",
            request => new ValaReborn.Mount (new CounterTestComponent ()),
            RenderMode.INTERACTIVE_SERVER);

        app.add_channel ("/ws/chat", new ChannelGroup ("chat-test"));

        var server = new TestServer (app);
        var client = server.client ();

        // 1. Multipart file upload with binary bytes (including NUL and 0xff).
        uint8[] payload = { 0x25, 0x50, 0x44, 0x46, 0x00, 0xff };
        var upload = client.post_multipart ("/upload/",
            { "titre", "Facture 2026" },
            { new TestMultipartFile ("document", "facture.bin", "application/octet-stream", new Bytes (payload)) }
        );
        assert_cmpuint (upload.status, CompareOperator.EQ, 201);
        assert_cmpstr (upload.json_string ("titre"), CompareOperator.EQ, "Facture 2026");
        assert_cmpstr (upload.json_string ("filename"), CompareOperator.EQ, "facture.bin");
        assert_cmpint ((int) (upload.json_int ("size") ?? -1), CompareOperator.EQ, 6);

        // 2. InteractiveServer circuit over TestWebSocket.
        var page = client.get ("/compteur/");
        assert_cmpuint (page.status, CompareOperator.EQ, 200);
        string page_body = page.body;
        assert_true ("<output>0</output>" in page_body);
        MatchInfo match;
        var ticket_re = new Regex ("data-vr-ticket=\"([^\"]+)\"");
        assert_true (ticket_re.match (page_body, 0, out match));
        string ticket = match.fetch (1);
        var comp_re = new Regex ("data-vr-component=\"(\\d+)\"");
        assert_true (comp_re.match (page_body, 0, out match));
        string comp_id = match.fetch (1);

        var circuit_ws = client.connect_websocket ("/_vr/socket?" + ticket);
        circuit_ws.send_text ("%s:1:".printf (comp_id));
        string frame1 = circuit_ws.receive_text ();
        assert_true ("<output>1</output>" in frame1);
        circuit_ws.send_text ("%s:1:".printf (comp_id));
        string frame2 = circuit_ws.receive_text ();
        assert_true ("<output>2</output>" in frame2);
        circuit_ws.close ();
        assert_true (circuit_ws.closed);

        // 3. ChannelGroup broadcast across two TestWebSocket clients.
        var client2 = server.client ();
        var ws1 = client.connect_websocket ("/ws/chat");
        var ws2 = client2.connect_websocket ("/ws/chat");
        ws1.send_text ("Bonjour depuis ValaReborn.Testing");
        assert_cmpstr (ws1.receive_text (), CompareOperator.EQ, "Bonjour depuis ValaReborn.Testing");
        assert_cmpstr (ws2.receive_text (), CompareOperator.EQ, "Bonjour depuis ValaReborn.Testing");
        ws1.close ();
        ws2.close ();

        server.stop ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/testing/server-lifecycle-and-requests", test_server_lifecycle_and_requests);
    Test.add_func ("/testing/realistic-integration-workflow", test_realistic_integration_workflow);
    Test.add_func ("/testing/multipart-and-websocket", test_multipart_and_websocket_helpers);
    Test.add_func ("/testing/postgres-safety-guard", test_postgres_safety_guard);
    return Test.run ();
}
