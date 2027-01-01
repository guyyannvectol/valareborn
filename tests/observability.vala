using ValaReborn;
using ValaReborn.Testing;
using DemoTest;

private GenericArray<Json.Object> read_json_logs (string path) {
    var entries = new GenericArray<Json.Object> ();
    string content;
    try {
        FileUtils.get_contents (path, out content);
    } catch (FileError error) {
        return entries;
    }
    foreach (string raw_line in content.split ("\n")) {
        string line = raw_line.strip ();
        if (line == "")
            continue;
        var parser = new Json.Parser ();
        try {
            if (parser.load_from_data (line, (ssize_t) line.length)) {
                var root = parser.get_root ();
                if (root != null && root.get_node_type () == Json.NodeType.OBJECT)
                    entries.add (root.get_object ());
            }
        } catch (Error error) {
        }
    }
    return entries;
}

private string? obj_str (Json.Object obj, string member) {
    if (!obj.has_member (member))
        return null;
    unowned Json.Node? node = obj.get_member (member);
    if (node == null || node.get_node_type () != Json.NodeType.VALUE)
        return null;
    return node.get_value_type () == typeof (string) ? node.get_string () : null;
}

private GenericArray<Json.Object> wait_for_circuit_event_log (string log_path) throws Error {
    int64 deadline = get_monotonic_time () + 5 * 1000 * 1000;
    while (true) {
        var entries = read_json_logs (log_path);
        for (uint i = 0; i < entries.length; i++) {
            if (obj_str (entries[i], "component") == "circuit" && obj_str (entries[i], "event") == "event")
                return entries;
        }
        if (get_monotonic_time () >= deadline)
            throw new TestError.TIMEOUT ("Entrée de journal structuré circuit/event absente (%u lignes)".printf (entries.length));
        Thread.usleep (50 * 1000);
    }
}

int main (string[] args) {
    if (args.length != 2) {
        stderr.printf ("Usage : %s DEMO\n", args[0]);
        return 2;
    }
    try {
        var limiter = new RateLimiter (1, 60);
        var registry = new MetricsRegistry (new ValaReborn.Application ());
        registry.add_rate_limiter ("a\"\n", limiter);
        limiter.check ("alice");
        limiter.check ("alice");
        limiter.clear ();
        string exported = registry.format_prometheus ();
        assert_true ("vr_rate_limit_decisions_total{scope=\"a\\\"\\n\",decision=\"allowed\"} 1\n" in exported);
        assert_true ("vr_rate_limit_decisions_total{scope=\"a\\\"\\n\",decision=\"rejected\"} 1\n" in exported);
        Environment.set_variable ("VR_TRUSTED_PROXIES", "loopback", true);
        var demo = new DemoServer (args[1], "vr-observability", "VR_TEST_OBSERVABILITY_POSTGRES", true, true);
        demo.account ({ "bootstrap", "admin" }, true);
        demo.account ({ "create", "alice" }, true);
        foreach (string perm in new string[] { "tasks.view", "tasks.create", "tasks.update", "tasks.delete", "vr_admin_audit.view" })
            demo.account ({ "grant", "alice", perm }, false);

        demo.start ();
        try {
            var admin = new AdminClient (demo.port);
            var alice = new AdminClient (demo.port);
            var anon = new AdminClient (demo.port);

            // 1. Request ID propagation: valid echoed, invalid replaced.
            var r_valid = anon.http.get ("/api/demo/projets/atlas/", { "X-Request-ID", "trace-http-001" });
            assert_cmpuint (r_valid.status, CompareOperator.EQ, 200);
            assert_cmpstr (r_valid.header ("Referrer-Policy"), CompareOperator.EQ, "strict-origin-when-cross-origin");
            assert_cmpstr (r_valid.header ("X-Request-ID"), CompareOperator.EQ, "trace-http-001");

            var r_invalid = anon.http.get ("/api/demo/projets/atlas/", { "X-Request-ID", "bad id !!" });
            assert_cmpuint (r_invalid.status, CompareOperator.EQ, 200);
            string generated = r_invalid.header ("X-Request-ID") ?? "";
            assert_true (generated != "" && generated != "bad id !!" && !(" " in generated));

            // 2. Admin bulk action through DatabaseExecutor -> AdminAudit carries X-Request-ID.
            admin.login ("admin");
            admin.submit (PROJECTS, "create", { "field_title", "alice" }, 303);
            string proj_alice = extract_ids (admin.http.get (PROJECTS).body)[0];
            admin.submit (TASKS, "create", {
                "field_title", "Tâche corrélée", "field_done", "0", "field_project_id", proj_alice
            }, 303);
            string task_id = extract_ids (admin.http.get (TASKS).body)[0];

            alice.login ("alice");
            string alice_bearer = alice.bearer_header_value ();
            string[] alice_auth = { "Authorization", alice_bearer };

            string audit_cid = "trace-admin-bulk-42";
            alice.submit ("/admin/taches-politique/", "bulk", {
                "bulk_action", "mark_done", "selected_" + task_id, "1"
            }, 303, { "X-Request-ID", audit_cid });

            var audit_resp = alice.http.get ("/api/politique/audit/?model=tasks&correlation_id=" + audit_cid, alice_auth);
            assert_cmpuint (audit_resp.status, CompareOperator.EQ, 200);
            assert_cmpint (audit_resp.json_array_length (), CompareOperator.EQ, 1);
            assert_cmpstr (audit_resp.json_array_string (0, "actor"), CompareOperator.EQ, "alice");
            assert_cmpstr (audit_resp.json_array_string (0, "action"), CompareOperator.EQ, "bulk:mark_done");
            assert_cmpstr ((audit_resp.json_array_int (0, "record_id") ?? -1).to_string (), CompareOperator.EQ, task_id);
            assert_cmpstr (audit_resp.json_array_string (0, "correlation_id"), CompareOperator.EQ, audit_cid);

            // 3. Transactional JobQueue.enqueue -> vr_jobs.correlation_id -> worker log.
            string job_cid = "trace-job-confirm-99";
            var job_resp = alice.http.post_raw ("/api/politique/taches/" + task_id + "/confirmer/",
                "application/octet-stream", new Bytes ({}),
                { "Authorization", alice_bearer, "X-Request-ID", job_cid });
            assert_cmpuint (job_resp.status, CompareOperator.EQ, 201);
            assert_cmpstr (job_resp.header ("X-Request-ID"), CompareOperator.EQ, job_cid);
            int64 job_id = job_resp.json_int ("job_id") ?? 0;
            assert_true (job_id > 0);

            var jobs_resp = alice.http.get ("/api/politique/jobs/?correlation_id=" + job_cid, alice_auth);
            assert_cmpuint (jobs_resp.status, CompareOperator.EQ, 200);
            assert_cmpint (jobs_resp.json_array_length (), CompareOperator.EQ, 1);
            assert_cmpint ((int) (jobs_resp.json_array_int (0, "id") ?? -1), CompareOperator.EQ, (int) job_id);
            assert_cmpstr (jobs_resp.json_array_string (0, "correlation_id"), CompareOperator.EQ, job_cid);

            var drain_resp = alice.http.post_raw ("/api/politique/jobs/drain/",
                "application/octet-stream", new Bytes ({}),
                { "Authorization", alice_bearer, "X-Request-ID", "trace-drain-call" });
            assert_cmpuint (drain_resp.status, CompareOperator.EQ, 200);
            assert_cmpint ((int) (drain_resp.json_int ("processed") ?? -1), CompareOperator.EQ, 1);

            // 4. Interactive circuit WebSocket event carries derived correlation id in structured logs.
            var page = anon.http.get ("/i18n/?count=0", { "X-Request-ID", "trace-page-ws" });
            assert_cmpuint (page.status, CompareOperator.EQ, 200);
            string ticket = extract_match (page.body, "data-vr-ticket=\"([^\"]+)\"");
            string comp_id = extract_match (page.body, "data-vr-component=\"(\\d+)\"");
            string add_ev = extract_match (page.body, "data-vr-event=\"(\\d+)\"[^>]*data-vr-action=\"add\"");

            var ws = anon.http.connect_websocket ("/_vr/socket?" + ticket);
            ws.send_text ("%s:%s:".printf (comp_id, add_ev));
            string frame = ws.receive_text ();
            assert_true ("1 article" in frame);
            ws.close ();

            // 5. Unified Prometheus metrics endpoint.
            var metrics = anon.http.get ("/_demo/metrics");
            assert_cmpuint (metrics.status, CompareOperator.EQ, 200);
            assert_true (metrics.contains ("# TYPE vr_http_requests_total counter"));
            assert_true (metrics.contains ("vr_http_requests_total{method=\"GET\",status=\"200\"}"));
            string missing = "vr_http_requests_total{method=\"GET\",status=\"404\"} ";
            assert_false (metrics.contains (missing));
            for (int i = 1; i <= 11; i++) {
                assert (anon.http.get ("/missing-metrics-test").status == 404);
                if (i == 1 || i == 11)
                    assert_true (anon.http.get ("/_demo/metrics").contains (missing + i.to_string () + "\n"));
            }
            assert_true (anon.http.get ("/_demo/metrics").contains (missing + "11\n"));
            assert_true (metrics.contains ("# TYPE vr_http_request_duration_microseconds histogram"));
            assert_true (metrics.contains ("# TYPE vr_circuits_active gauge"));
            assert_true (metrics.contains ("# TYPE vr_circuits_pending gauge"));
            assert_true (metrics.contains ("vr_db_queue_depth "));
            assert_true (metrics.contains ("vr_db_job_duration_microseconds_count "));
            assert_true (metrics.contains ("vr_jobs_claimed_total{worker=\"demo-worker\"} 1"));
            assert_true (metrics.contains ("vr_jobs_succeeded_total{worker=\"demo-worker\"} 1"));
            assert_true (metrics.contains ("vr_jobs_queue_size{status=\"succeeded\"} 1"));

            // 6. Structured JSONL logs contain correlated HTTP, DatabaseExecutor, JobQueue & circuit events.
            var logs = wait_for_circuit_event_log (demo.log_path);
            bool has_http = false;
            bool has_db = false;
            bool has_job = false;
            bool has_circuit = false;
            for (uint i = 0; i < logs.length; i++) {
                var e = logs[i];
                string? comp = obj_str (e, "component");
                string? ev = obj_str (e, "event");
                string? cid = obj_str (e, "correlation_id");
                if (comp == "http" && ev == "request_completed" && cid == "trace-http-001")
                    has_http = true;
                if (comp == "database_executor" && ev == "job_completed" && cid == audit_cid)
                    has_db = true;
                if (comp == "job_queue" && ev == "succeeded" && cid == job_cid && obj_str (e, "job_id") == job_id.to_string ())
                    has_job = true;
                if (comp == "circuit" && ev == "event" && cid != null && cid.has_suffix (":e1"))
                    has_circuit = true;
            }
            assert_true (has_http);
            assert_true (has_db);
            assert_true (has_job);
            assert_true (has_circuit);
        } finally {
            demo.stop ();
        }
    } catch (Error error) {
        stderr.printf ("Échec observability : %s\n", error.message);
        return 1;
    }
    print ("Observabilité, corrélation et métriques unifiées : OK\n");
    return 0;
}
