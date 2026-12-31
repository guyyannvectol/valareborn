using ValaReborn;
using ValaReborn.Testing;
using DemoTest;

int main (string[] args) {
    if (args.length != 2) {
        stderr.printf ("Usage : %s DEMO\n", args[0]);
        return 2;
    }
    try {
        var demo = new DemoServer (args[1], "vr-jobs-media-i18n", "VR_TEST_JOBS_MEDIA_POSTGRES", true, false);
        demo.account ({ "bootstrap", "admin" }, true);
        demo.account ({ "create", "alice" }, true);
        demo.account ({ "create", "bob" }, true);
        foreach (string user in new string[] { "alice", "bob" }) {
            foreach (string perm in new string[] {
                "tasks.view", "tasks.update", "media.view", "media.upload", "media.download", "media.delete"
            }) {
                demo.account ({ "grant", user, perm }, false);
            }
        }

        demo.start ();
        try {
            var admin = new AdminClient (demo.port);
            var alice = new AdminClient (demo.port);
            var bob = new AdminClient (demo.port);
            var anon = new AdminClient (demo.port);

            admin.login ("admin");
            admin.submit (PROJECTS, "create", { "field_title", "alice" }, 303);
            string proj_alice = extract_ids (admin.http.get (PROJECTS).body)[0];
            admin.submit (PROJECTS, "create", { "field_title", "bob" }, 303);
            string proj_bob = extract_ids (admin.http.get (PROJECTS).body)[0];

            admin.submit (TASKS, "create", { "field_title", "Commande Alice", "field_done", "0", "field_project_id", proj_alice }, 303);
            admin.submit (TASKS, "create", { "field_title", "Commande Bob", "field_done", "0", "field_project_id", proj_bob }, 303);
            string[] t_ids = extract_ids (admin.http.get (TASKS).body);
            assert_cmpint (t_ids.length, CompareOperator.EQ, 2);
            string bob_task = t_ids[0];
            string alice_task = t_ids[1];

            alice.login ("alice");
            bob.login ("bob");
            string[] alice_auth = { "Authorization", alice.bearer_header_value () };
            string[] bob_auth = { "Authorization", bob.bearer_header_value () };

            // 1. Durable confirmation job after commit, idempotency, worker drain & metrics.
            assert_cmpuint (anon.http.post_raw ("/api/politique/taches/" + alice_task + "/confirmer/",
                "application/octet-stream", new Bytes ({})).status, CompareOperator.EQ, 401);
            assert_cmpuint (alice.http.post_raw ("/api/politique/taches/" + bob_task + "/confirmer/",
                "application/octet-stream", new Bytes ({}), alice_auth).status, CompareOperator.EQ, 403);

            var created = alice.http.post_raw ("/api/politique/taches/" + alice_task + "/confirmer/",
                "application/octet-stream", new Bytes ({}), alice_auth);
            assert_cmpuint (created.status, CompareOperator.EQ, 201);
            int64 job_id = created.json_int ("job_id") ?? 0;
            assert_true (job_id > 0);
            assert_true (created.json_bool ("deduplicated") == false);

            var dup = alice.http.post_raw ("/api/politique/taches/" + alice_task + "/confirmer/",
                "application/octet-stream", new Bytes ({}), alice_auth);
            assert_cmpuint (dup.status, CompareOperator.EQ, 200);
            assert_cmpint ((int) (dup.json_int ("job_id") ?? -1), CompareOperator.EQ, (int) job_id);
            assert_true (dup.json_bool ("deduplicated") == true);

            var before_drain = alice.http.get ("/api/politique/taches/" + alice_task + "/", alice_auth);
            assert_cmpuint (before_drain.status, CompareOperator.EQ, 200);
            assert_true (before_drain.json_bool ("done") == true);
            assert_true (before_drain.json_is_null ("notes"));

            var drained = alice.http.post_raw ("/api/politique/jobs/drain/",
                "application/octet-stream", new Bytes ({}), alice_auth);
            assert_cmpuint (drained.status, CompareOperator.EQ, 200);
            assert_cmpint ((int) (drained.json_int ("processed") ?? -1), CompareOperator.EQ, 1);

            var drained_again = alice.http.post_raw ("/api/politique/jobs/drain/",
                "application/octet-stream", new Bytes ({}), alice_auth);
            assert_cmpuint (drained_again.status, CompareOperator.EQ, 200);
            assert_cmpint ((int) (drained_again.json_int ("processed") ?? -1), CompareOperator.EQ, 0);

            var after_drain = alice.http.get ("/api/politique/taches/" + alice_task + "/", alice_auth);
            assert_cmpstr (after_drain.json_string ("notes"), CompareOperator.EQ, "Confirmation envoyée à alice");

            var metrics = anon.http.get ("/_demo/job-metrics");
            assert_cmpuint (metrics.status, CompareOperator.EQ, 200);
            assert_true (metrics.contains ("vr_jobs_claimed_total{worker=\"demo-worker\"} 1"));
            assert_true (metrics.contains ("vr_jobs_succeeded_total{worker=\"demo-worker\"} 1"));
            assert_true (metrics.contains ("vr_jobs_queue_size{status=\"succeeded\"} 1"));

            // 2. Private receipt media with shared AccessPolicy, MIME/size checks & atomic deletion.
            assert_cmpuint (anon.http.get ("/api/politique/justificatifs/").status, CompareOperator.EQ, 401);

            string pdf_payload = "%PDF-1.4\n1 0 obj <<>> endobj\nJustificatif Alice 2026\n";
            var up = alice.http.post_multipart ("/api/politique/justificatifs/", {}, {
                new TestMultipartFile.from_string ("file", "../../facture_2026.pdf", "application/pdf", pdf_payload)
            }, alice_auth);
            assert_cmpuint (up.status, CompareOperator.EQ, 201);
            int64 media_id = up.json_int ("id") ?? 0;
            assert_true (media_id > 0);
            assert_cmpstr (up.json_string ("original_name"), CompareOperator.EQ, "facture_2026.pdf");
            assert_cmpstr (up.json_string ("content_type"), CompareOperator.EQ, "application/pdf");
            assert_cmpint ((int) (up.json_int ("size_bytes") ?? -1), CompareOperator.EQ, pdf_payload.length);

            // Reject spoofed HTML claiming application/pdf.
            var spoof = alice.http.post_multipart ("/api/politique/justificatifs/", {}, {
                new TestMultipartFile.from_string ("file", "spoof.pdf", "application/pdf", "<html><script>1</script></html>")
            }, alice_auth);
            assert_cmpuint (spoof.status, CompareOperator.EQ, 415);

            // Alice lists & downloads her private receipt with hardened headers.
            var alice_list = alice.http.get ("/api/politique/justificatifs/", alice_auth);
            assert_cmpuint (alice_list.status, CompareOperator.EQ, 200);
            assert_cmpint (alice_list.json_array_length (), CompareOperator.EQ, 1);
            assert_cmpint ((int) (alice_list.json_array_int (0, "id") ?? -1), CompareOperator.EQ, (int) media_id);

            string media_url = "/api/politique/justificatifs/%" + int64.FORMAT + "/";
            string item_path = media_url.printf (media_id);
            var dl = alice.http.get (item_path, alice_auth);
            assert_cmpuint (dl.status, CompareOperator.EQ, 200);
            assert_cmpstr (dl.body, CompareOperator.EQ, pdf_payload);
            assert_cmpstr (dl.content_type (), CompareOperator.EQ, "application/pdf");
            assert_true ("no-store" in (dl.header ("Cache-Control") ?? ""));
            assert_cmpstr (dl.header ("X-Content-Type-Options"), CompareOperator.EQ, "nosniff");
            assert_true ("sandbox" in (dl.header ("Content-Security-Policy") ?? ""));
            assert_true ("attachment; filename=\"facture_2026.pdf\"" in (dl.header ("Content-Disposition") ?? ""));

            // Anonymous & cross-tenant access denied.
            assert_cmpuint (anon.http.get (item_path).status, CompareOperator.EQ, 401);
            assert_cmpuint (anon.http.delete (item_path).status, CompareOperator.EQ, 401);
            var bob_list = bob.http.get ("/api/politique/justificatifs/", bob_auth);
            assert_cmpuint (bob_list.status, CompareOperator.EQ, 200);
            assert_cmpint (bob_list.json_array_length (), CompareOperator.EQ, 0);
            assert_cmpuint (bob.http.get (item_path, bob_auth).status, CompareOperator.EQ, 403);
            assert_cmpuint (bob.http.delete (item_path, bob_auth).status, CompareOperator.EQ, 403);

            // Alice deletes her receipt -> removed from SQL and filesystem.
            assert_cmpuint (alice.http.delete (item_path, alice_auth).status, CompareOperator.EQ, 204);
            assert_cmpuint (alice.http.get (item_path, alice_auth).status, CompareOperator.EQ, 404);
            assert_false (has_any_file (demo.media_dir));

            // 3. Internationalization: Accept-Language, ?lang=, plurals & interactive .vr WebSocket.
            var fr = anon.http.get ("/i18n/?count=0&name=Lina", { "Accept-Language", "fr-FR,fr;q=0.9" });
            assert_cmpuint (fr.status, CompareOperator.EQ, 200);
            assert_cmpstr (fr.header ("Content-Language"), CompareOperator.EQ, "fr");
            assert_true ("Accept-Language" in (fr.header ("Vary") ?? ""));
            assert_true (fr.contains ("<html lang=\"fr\">"));
            assert_true (fr.contains ("Suivi multilingue"));
            assert_true (fr.contains ("Bonjour Lina"));
            assert_true (fr.contains ("0 article"));
            assert_true (fr.contains ("26/12/2026"));

            var en = anon.http.get ("/i18n/?count=0&name=Lina", { "Accept-Language", "en-US,en;q=0.9" });
            assert_cmpuint (en.status, CompareOperator.EQ, 200);
            assert_cmpstr (en.header ("Content-Language"), CompareOperator.EQ, "en");
            assert_true (en.contains ("<html lang=\"en\">"));
            assert_true (en.contains ("Multilingual tracker"));
            assert_true (en.contains ("Hello Lina"));
            assert_true (en.contains ("0 items"));
            assert_true (en.contains ("2026-12-26"));

            var ov = anon.http.get ("/i18n/?lang=en&count=1", { "Accept-Language", "fr-FR" });
            assert_cmpuint (ov.status, CompareOperator.EQ, 200);
            assert_cmpstr (ov.header ("Content-Language"), CompareOperator.EQ, "en");
            assert_true (ov.contains ("1 item"));
            assert_true (ov.contains ("1,250.50 EUR"));

            var api_fr = anon.http.get ("/api/i18n/resume/?count=1234", { "Accept-Language", "fr" });
            assert_cmpuint (api_fr.status, CompareOperator.EQ, 200);
            assert_cmpstr (api_fr.json_string ("locale"), CompareOperator.EQ, "fr");
            assert_cmpstr (api_fr.json_string ("items"), CompareOperator.EQ, "1234 articles");
            assert_cmpstr (api_fr.json_string ("formatted_count"), CompareOperator.EQ, "1\u202f234");
            assert_cmpstr (api_fr.json_string ("formatted_date"), CompareOperator.EQ, "26/12/2026");

            var api_en = anon.http.get ("/api/i18n/resume/?count=1234", { "Accept-Language", "en" });
            assert_cmpuint (api_en.status, CompareOperator.EQ, 200);
            assert_cmpstr (api_en.json_string ("locale"), CompareOperator.EQ, "en");
            assert_cmpstr (api_en.json_string ("items"), CompareOperator.EQ, "1234 items");
            assert_cmpstr (api_en.json_string ("formatted_count"), CompareOperator.EQ, "1,234");
            assert_cmpstr (api_en.json_string ("formatted_date"), CompareOperator.EQ, "2026-12-26");

            // Interactive .vr component over TestWebSocket: 0->1->2 in FR, then switch to EN.
            string ticket = extract_match (fr.body, "data-vr-ticket=\"([^\"]+)\"");
            string comp_id = extract_match (fr.body, "data-vr-component=\"(\\d+)\"");
            string add_ev = extract_match (fr.body, "data-vr-event=\"(\\d+)\"[^>]*data-vr-action=\"add\"");
            string en_ev = extract_match (fr.body, "data-vr-event=\"(\\d+)\"[^>]*data-vr-action=\"en\"");

            var ws = anon.http.connect_websocket ("/_vr/socket?" + ticket);
            ws.send_text ("%s:%s:".printf (comp_id, add_ev));
            string frame1 = ws.receive_text ();
            assert_true ("1 article" in frame1);
            assert_true ("1\u202f250,50" in frame1);

            ws.send_text ("%s:%s:".printf (comp_id, add_ev));
            string frame2 = ws.receive_text ();
            assert_true ("2 articles" in frame2);
            assert_true ("2\u202f501,00" in frame2);

            ws.send_text ("%s:%s:".printf (comp_id, en_ev));
            string frame3 = ws.receive_text ();
            assert_true ("data-vr-locale=\"en\"" in frame3);
            assert_true ("2 items" in frame3);
            assert_true ("2,501.00 EUR" in frame3);
            ws.close ();
        } finally {
            demo.stop ();
        }
    } catch (Error error) {
        stderr.printf ("Échec jobs-media-i18n : %s\n", error.message);
        return 1;
    }
    print ("Tâches différées durables, médias privés et i18n : OK\n");
    return 0;
}
