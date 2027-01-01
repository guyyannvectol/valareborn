using ValaReborn;
using ValaReborn.Testing;
using DemoTest;

private const string POLICY_ADMIN = "/admin/taches-politique/";
private const string POLICY_API = "/api/politique/taches/";
private const string AUDIT_ADMIN = "/admin/audit/";
private const string SESSIONS_ADMIN = "/admin/sessions/";

private GenericArray<Row> fetch_audit (DemoServer demo, string actor) throws DatabaseError {
    var db = demo.open_database ();
    return db.query (
        "SELECT actor, model, action, record_id, correlation_id FROM vr_admin_audit WHERE actor = '%s' ORDER BY id ASC".printf (actor)
    );
}

int main (string[] args) {
    if (args.length != 2) {
        stderr.printf ("Usage : %s DEMO\n", args[0]);
        return 2;
    }
    try {
        var demo = new DemoServer (args[1], "vr-authz-bulk", "VR_TEST_AUTHZ_POSTGRES");
        demo.account ({ "bootstrap", "admin" }, true);
        demo.account ({ "create", "alice" }, true);
        demo.account ({ "create", "bob" }, true);
        demo.account ({ "create", "charlie" }, true);
        foreach (string perm in new string[] { "tasks.view", "tasks.update", "tasks.delete" })
            demo.account ({ "grant", "alice", perm }, false);
        foreach (string perm in new string[] { "tasks.view", "tasks.update" })
            demo.account ({ "grant", "bob", perm }, false);

        demo.start ();
        try {
            var admin = new AdminClient (demo.port);
            var alice = new AdminClient (demo.port);
            var bob = new AdminClient (demo.port);
            var anon = new AdminClient (demo.port);

            admin.login ("admin");
            admin.submit (PROJECTS, "create", { "field_title", "alice" }, 303);
            string[] p_alice = extract_ids (admin.http.get (PROJECTS).body);
            assert_cmpint (p_alice.length, CompareOperator.EQ, 1);
            string proj_alice = p_alice[0];

            admin.submit (PROJECTS, "create", { "field_title", "bob" }, 303);
            string[] p_all = extract_ids (admin.http.get (PROJECTS).body);
            assert_cmpint (p_all.length, CompareOperator.EQ, 2);
            string proj_bob = p_all[0];

            admin.submit (TASKS, "create", { "field_title", "Alice 1", "field_done", "0", "field_project_id", proj_alice }, 303);
            admin.submit (TASKS, "create", { "field_title", "Alice 2", "field_done", "0", "field_project_id", proj_alice }, 303);
            admin.submit (TASKS, "create", { "field_title", "Bob 1", "field_done", "0", "field_project_id", proj_bob }, 303);

            string[] task_ids = extract_ids (admin.http.get (TASKS).body);
            assert_cmpint (task_ids.length, CompareOperator.EQ, 3);
            string bob_task = task_ids[0];
            string alice_task_2 = task_ids[1];
            string alice_task_1 = task_ids[2];

            alice.login ("alice");
            bob.login ("bob");

            // 1. Shared AccessPolicy on HTTP API routes.
            assert_cmpuint (anon.http.get (POLICY_API).status, CompareOperator.EQ, 401);
            assert_cmpuint (anon.http.get (POLICY_API + alice_task_1 + "/").status, CompareOperator.EQ, 401);

            string[] alice_auth = { "Authorization", alice.bearer_header_value () };
            string[] bob_auth = { "Authorization", bob.bearer_header_value () };
            string[] admin_auth = { "Authorization", admin.bearer_header_value () };

            var alice_api = alice.http.get (POLICY_API, alice_auth);
            assert_cmpuint (alice_api.status, CompareOperator.EQ, 200);
            assert_cmpint (alice_api.json_array_length (), CompareOperator.EQ, 2);
            assert_cmpstr ((alice_api.json_array_int (0, "id") ?? -1).to_string (), CompareOperator.EQ, alice_task_1);
            assert_cmpstr ((alice_api.json_array_int (1, "id") ?? -1).to_string (), CompareOperator.EQ, alice_task_2);
            assert_true (alice_api.json_array_bool (0, "done") == false);
            assert_true (alice_api.json_array_bool (1, "done") == false);

            assert_cmpuint (alice.http.get (POLICY_API + alice_task_1 + "/", alice_auth).status, CompareOperator.EQ, 200);
            assert_cmpuint (alice.http.get (POLICY_API + bob_task + "/", alice_auth).status, CompareOperator.EQ, 403);

            var admin_api = admin.http.get (POLICY_API, admin_auth);
            assert_cmpuint (admin_api.status, CompareOperator.EQ, 200);
            assert_cmpint (admin_api.json_array_length (), CompareOperator.EQ, 3);

            // 2. Shared AccessPolicy on Admin with bulk actions.
            var alice_html = alice.http.get (POLICY_ADMIN);
            assert_cmpuint (alice_html.status, CompareOperator.EQ, 200);
            string[] alice_admin_ids = extract_ids (alice_html.body);
            assert_cmpint (alice_admin_ids.length, CompareOperator.EQ, 2);
            assert_cmpstr (alice_admin_ids[0], CompareOperator.EQ, alice_task_2);
            assert_cmpstr (alice_admin_ids[1], CompareOperator.EQ, alice_task_1);
            assert_true (alice_html.contains ("id=\"vr-bulk-form\""));
            assert_true (alice_html.contains ("value=\"mark_done\""));
            assert_true (alice_html.contains ("value=\"bulk_delete\""));
            assert_true (alice_html.contains ("name=\"selected_" + alice_task_1 + "\""));
            assert_false (alice_html.contains ("name=\"selected_" + bob_task + "\""));

            var bob_html = bob.http.get (POLICY_ADMIN);
            assert_cmpuint (bob_html.status, CompareOperator.EQ, 200);
            string[] bob_admin_ids = extract_ids (bob_html.body);
            assert_cmpint (bob_admin_ids.length, CompareOperator.EQ, 1);
            assert_cmpstr (bob_admin_ids[0], CompareOperator.EQ, bob_task);
            assert_true (bob_html.contains ("value=\"mark_done\""));
            assert_false (bob_html.contains ("value=\"bulk_delete\""));

            // 3. Bulk mark_done by Alice -> 303 + 2 individual audit entries.
            alice.submit (POLICY_ADMIN, "bulk", {
                "bulk_action", "mark_done",
                "selected_" + alice_task_1, "1",
                "selected_" + alice_task_2, "1"
            }, 303);
            var alice_after = alice.http.get (POLICY_API, alice_auth);
            assert_true (alice_after.json_array_bool (0, "done") == true);
            assert_true (alice_after.json_array_bool (1, "done") == true);
            var alice_audit = fetch_audit (demo, "alice");
            assert_cmpuint (alice_audit.length, CompareOperator.EQ, 2);
            assert_cmpstr (alice_audit[0].get (2), CompareOperator.EQ, "bulk:mark_done");
            assert_cmpstr (alice_audit[0].get (3), CompareOperator.EQ, alice_task_1);
            assert_cmpstr (alice_audit[1].get (2), CompareOperator.EQ, "bulk:mark_done");
            assert_cmpstr (alice_audit[1].get (3), CompareOperator.EQ, alice_task_2);

            // 4. Cross-tenant tampering -> atomic 403, zero mutation, zero audit.
            bob.submit (POLICY_ADMIN, "bulk", {
                "bulk_action", "mark_done",
                "selected_" + bob_task, "1",
                "selected_" + alice_task_1, "1"
            }, 403);
            var bob_after_tamper = bob.http.get (POLICY_API + bob_task + "/", bob_auth);
            assert_cmpuint (bob_after_tamper.status, CompareOperator.EQ, 200);
            assert_true (bob_after_tamper.json_bool ("done") == false);
            assert_cmpuint (fetch_audit (demo, "bob").length, CompareOperator.EQ, 0);

            // 5. Unauthorized bulk action (Bob lacks tasks.delete) -> 403, zero mutation.
            bob.submit (POLICY_ADMIN, "bulk", {
                "bulk_action", "bulk_delete",
                "selected_" + bob_task, "1"
            }, 403);
            assert_cmpint (bob.http.get (POLICY_API, bob_auth).json_array_length (), CompareOperator.EQ, 1);

            // 6. Validation errors: empty selection (400), unknown action (400), missing record (404), bad CSRF (403).
            alice.submit (POLICY_ADMIN, "bulk", { "bulk_action", "mark_done" }, 400);
            alice.submit (POLICY_ADMIN, "bulk", { "bulk_action", "unknown", "selected_" + alice_task_1, "1" }, 400);
            alice.submit (POLICY_ADMIN, "bulk", {
                "bulk_action", "bulk_delete", "selected_" + alice_task_1, "1", "selected_999999", "1"
            }, 404);
            assert_cmpint (alice.http.get (POLICY_API, alice_auth).json_array_length (), CompareOperator.EQ, 2);
            alice.submit (POLICY_ADMIN, "bulk", {
                "csrf", "invalid", "bulk_action", "bulk_delete", "selected_" + alice_task_1, "1"
            }, 403);

            // 7. Authorized bulk_delete by Alice removes selected row and logs audit entry.
            alice.submit (POLICY_ADMIN, "bulk", {
                "bulk_action", "bulk_delete", "selected_" + alice_task_1, "1"
            }, 303);
            var remaining = alice.http.get (POLICY_API, alice_auth);
            assert_cmpint (remaining.json_array_length (), CompareOperator.EQ, 1);
            assert_cmpstr ((remaining.json_array_int (0, "id") ?? -1).to_string (), CompareOperator.EQ, alice_task_2);
            var final_audit = fetch_audit (demo, "alice");
            assert_cmpuint (final_audit.length, CompareOperator.EQ, 3);
            assert_cmpstr (final_audit[2].get (2), CompareOperator.EQ, "bulk:bulk_delete");
            assert_cmpstr (final_audit[2].get (3), CompareOperator.EQ, alice_task_1);

            // 8. Opt-in secure CSV export: 404 when not enabled, 303 anon, 403 without permission,
            //    scoped rows, active filter, RFC 4180 + formula neutralization, AdminAudit + X-Request-ID.
            assert_cmpuint (admin.http.get (TASKS + "export.csv").status, CompareOperator.EQ, 404);
            assert_cmpuint (admin.http.get (TASKS + "?export=csv").status, CompareOperator.EQ, 404);
            assert_cmpuint (anon.http.get (POLICY_ADMIN + "export.csv").status, CompareOperator.EQ, 303);

            var charlie = new AdminClient (demo.port);
            var charlie_login = charlie.http.get (LOGIN);
            assert_cmpuint (charlie_login.status, CompareOperator.EQ, 200);
            assert_cmpuint (charlie.http.post_form (LOGIN, {
                "username", "charlie",
                "password", PASSWORD,
                "csrf", extract_csrf (charlie_login.body)
            }).status, CompareOperator.EQ, 303);
            assert_cmpuint (charlie.http.get (POLICY_ADMIN + "export.csv").status, CompareOperator.EQ, 403);
            assert_cmpuint (alice.http.post_form (POLICY_ADMIN + "export.csv", {}).status, CompareOperator.EQ, 405);

            // Add a task with formula injection + CSV metacharacters for Alice.
            admin.submit (TASKS, "create", {
                "field_title", "=CMD|' /C calc'!A0,\"quoted\"",
                "field_done", "0",
                "field_project_id", proj_alice
            }, 303);
            assert_true (alice.http.get (POLICY_ADMIN).contains ("export.csv?"));

            var csv_resp = alice.http.get (POLICY_ADMIN + "export.csv?order=id&direction=asc");
            assert_cmpuint (csv_resp.status, CompareOperator.EQ, 200);
            assert_cmpstr (csv_resp.header ("Content-Type"), CompareOperator.EQ, "text/csv; charset=utf-8");
            assert_cmpstr (csv_resp.header ("Content-Disposition"), CompareOperator.EQ,
                "attachment; filename=\"tasks.csv\"");
            assert_cmpstr (csv_resp.header ("Cache-Control"), CompareOperator.EQ, "no-store");
            assert_cmpstr (csv_resp.header ("X-Content-Type-Options"), CompareOperator.EQ, "nosniff");
            string? csv_req_id = csv_resp.header ("X-Request-ID");
            assert_nonnull (csv_req_id);
            assert_true (csv_resp.body.has_prefix ("id,title,done,project_id\r\n"));
            assert_true ("Alice 2" in csv_resp.body);
            assert_true ("\"'=CMD|' /C calc'!A0,\"\"quoted\"\"\"" in csv_resp.body);
            assert_false ("Bob 1" in csv_resp.body);

            // Filtered CSV via ?export=csv returns only matching scoped rows.
            var filtered_csv = alice.http.get (POLICY_ADMIN + "?export=csv&column=done&value=0");
            assert_cmpuint (filtered_csv.status, CompareOperator.EQ, 200);
            assert_false ("Alice 2" in filtered_csv.body);
            assert_true ("\"'=CMD|' /C calc'!A0,\"\"quoted\"\"\"" in filtered_csv.body);

            // Audit entries logged with export_csv action, row count, and X-Request-ID correlation.
            var export_audit = fetch_audit (demo, "alice");
            assert_cmpuint (export_audit.length, CompareOperator.EQ, 5);
            assert_cmpstr (export_audit[3].get (2), CompareOperator.EQ, "export_csv");
            assert_cmpstr (export_audit[3].get (3), CompareOperator.EQ, "2");
            assert_cmpstr (export_audit[3].get (4), CompareOperator.EQ, csv_req_id);
            assert_cmpstr (export_audit[4].get (2), CompareOperator.EQ, "export_csv");
            assert_cmpstr (export_audit[4].get (3), CompareOperator.EQ, "1");

            // 9. Opt-in full-text search in admin (/admin/taches-politique/) vs standard admin (/admin/).
            assert_false (admin.http.get (TASKS).contains ("name=\"q\""));
            assert_true (alice.http.get (POLICY_ADMIN).contains ("name=\"q\""));

            admin.submit (TASKS, "create", {
                "field_title", "Notes vala client",
                "field_done", "0",
                "field_project_id", proj_alice
            }, 303);
            admin.submit (TASKS, "create", {
                "field_title", "Rapport vala vala vala serveur",
                "field_done", "0",
                "field_project_id", proj_alice
            }, 303);
            admin.submit (TASKS, "create", {
                "field_title", "Rapport vala vala secret bob",
                "field_done", "0",
                "field_project_id", proj_bob
            }, 303);

            // Relevance order by default + tenant scoping (Bob's row excluded for Alice).
            var search_resp = alice.http.get (POLICY_ADMIN + "?q=vala");
            assert_cmpuint (search_resp.status, CompareOperator.EQ, 200);
            assert_true (search_resp.contains ("Rapport vala vala vala serveur"));
            assert_true (search_resp.contains ("Notes vala client"));
            assert_false (search_resp.contains ("Rapport vala vala secret bob"));
            assert_false (search_resp.contains ("Alice 2"));
            assert_true (search_resp.body.index_of ("Rapport vala vala vala serveur")
                < search_resp.body.index_of ("Notes vala client"));
            assert_true (search_resp.contains ("export.csv?q=vala\""));

            // Explicit sort override (id ASC puts older "Notes vala client" before newer "Rapport ...").
            var search_asc = alice.http.get (POLICY_ADMIN + "?q=vala&order=id&direction=asc");
            assert_cmpuint (search_asc.status, CompareOperator.EQ, 200);
            assert_true (search_asc.body.index_of ("Notes vala client")
                < search_asc.body.index_of ("Rapport vala vala vala serveur"));

            // Combined with column/value filter.
            var search_done = alice.http.get (POLICY_ADMIN + "?q=vala&column=done&value=1");
            assert_cmpuint (search_done.status, CompareOperator.EQ, 200);
            assert_cmpint (extract_ids (search_done.body).length, CompareOperator.EQ, 0);

            var search_undone = alice.http.get (POLICY_ADMIN + "?q=vala&column=done&value=0");
            assert_cmpuint (search_undone.status, CompareOperator.EQ, 200);
            assert_cmpint (extract_ids (search_undone.body).length, CompareOperator.EQ, 2);

            // CSV export preserves q, relevance order, explicit order and scope.
            var search_csv = alice.http.get (POLICY_ADMIN + "export.csv?q=vala");
            assert_cmpuint (search_csv.status, CompareOperator.EQ, 200);
            assert_true (search_csv.body.index_of ("Rapport vala vala vala serveur")
                < search_csv.body.index_of ("Notes vala client"));
            assert_false ("secret bob" in search_csv.body);
            assert_false ("Alice 2" in search_csv.body);

            var search_csv_q = alice.http.get (POLICY_ADMIN + "?export=csv&q=vala&order=id&direction=asc");
            assert_cmpuint (search_csv_q.status, CompareOperator.EQ, 200);
            assert_true (search_csv_q.body.index_of ("Notes vala client")
                < search_csv_q.body.index_of ("Rapport vala vala vala serveur"));

            // FTS5 special characters & SQL injection attempts: 200 without errors.
            var fts_ops = alice.http.get (POLICY_ADMIN + "?q="
                + Uri.escape_string ("\"vala\"* -serveur: (OR)", null, false));
            assert_cmpuint (fts_ops.status, CompareOperator.EQ, 200);
            var fts_empty_tokens = alice.http.get (POLICY_ADMIN + "?q="
                + Uri.escape_string ("*** --- \"\" () :", null, false));
            assert_cmpuint (fts_empty_tokens.status, CompareOperator.EQ, 200);
            assert_cmpint (extract_ids (fts_empty_tokens.body).length, CompareOperator.EQ, 0);
            var fts_sqli = alice.http.get (POLICY_ADMIN + "?q="
                + Uri.escape_string ("'; DROP TABLE tasks; --", null, false));
            assert_cmpuint (fts_sqli.status, CompareOperator.EQ, 200);
            assert_cmpint (extract_ids (fts_sqli.body).length, CompareOperator.EQ, 0);

            // Permission tasks.view strictly enforced on search & search CSV export.
            assert_cmpuint (charlie.http.get (POLICY_ADMIN + "?q=vala").status, CompareOperator.EQ, 403);
            assert_cmpuint (charlie.http.get (POLICY_ADMIN + "export.csv?q=vala").status, CompareOperator.EQ, 403);
            assert_cmpuint (anon.http.get (POLICY_ADMIN + "?q=vala").status, CompareOperator.EQ, 303);

            // 10. Read-only AdminAudit back-office viewer (/admin/audit/).
            assert_cmpuint (anon.http.get (AUDIT_ADMIN).status, CompareOperator.EQ, 303);
            assert_cmpuint (anon.http.get (AUDIT_ADMIN + "export.csv").status, CompareOperator.EQ, 303);
            // Alice and Charlie do not have vr_admin_audit.view.
            assert_cmpuint (alice.http.get (AUDIT_ADMIN).status, CompareOperator.EQ, 403);
            assert_cmpuint (alice.http.get (AUDIT_ADMIN + "export.csv").status, CompareOperator.EQ, 403);
            assert_cmpuint (charlie.http.get (AUDIT_ADMIN).status, CompareOperator.EQ, 403);
            // Read-only: POST is rejected with 405 Allow: GET, HEAD.
            var post_audit = admin.http.post_form (AUDIT_ADMIN, {});
            assert_cmpuint (post_audit.status, CompareOperator.EQ, 405);
            assert_cmpstr (post_audit.header ("Allow"), CompareOperator.EQ, "GET, HEAD");

            // Superuser admin can view, filter and export the audit log.
            var audit_page = admin.http.get (AUDIT_ADMIN);
            assert_cmpuint (audit_page.status, CompareOperator.EQ, 200);
            assert_cmpstr (audit_page.header ("Cache-Control"), CompareOperator.EQ, "no-store");
            assert_cmpstr (audit_page.header ("X-Frame-Options"), CompareOperator.EQ, "DENY");
            assert_true (audit_page.contains ("<h1>Journal d’audit</h1>"));
            assert_true (audit_page.contains ("bulk:mark_done"));
            assert_true (audit_page.contains ("export_csv"));
            assert_true (audit_page.contains (csv_req_id));
            assert_true (audit_page.contains ("export.csv"));
            string range = "?action=export_csv&since=1970-01-01&until=253402300799";
            foreach (string suffix in new string[] { range, "export.csv" + range, range + "&export=csv" }) {
                var filtered = admin.http.get (AUDIT_ADMIN + suffix);
                assert_cmpuint (filtered.status, CompareOperator.EQ, 200);
                assert_true (filtered.contains (csv_req_id));
                assert_false (filtered.contains ("bulk:mark_done"));
            }
            assert_true (admin.http.get (AUDIT_ADMIN + "?until=0").contains ("Aucune entrée"));
            assert_cmpuint (admin.http.get (AUDIT_ADMIN + "export.csv?until=2024-04-31").status, CompareOperator.EQ, 400);

            // Filter by correlation_id narrows down to the exact CSV export entry.
            var cid_page = admin.http.get (AUDIT_ADMIN + "?correlation_id=" + Uri.escape_string (csv_req_id, null, false));
            assert_cmpuint (cid_page.status, CompareOperator.EQ, 200);
            assert_true (cid_page.contains ("export_csv"));
            assert_false (cid_page.contains ("bulk:mark_done"));

            // Filter by actor & model, plus HTML escaping of hostile filter input.
            var escaped_page = admin.http.get (AUDIT_ADMIN + "?actor=" + Uri.escape_string ("<script>alert(1)</script>", null, false));
            assert_cmpuint (escaped_page.status, CompareOperator.EQ, 200);
            assert_false (escaped_page.contains ("<script>alert(1)</script>"));
            assert_true (escaped_page.contains ("&lt;script&gt;alert(1)&lt;/script&gt;"));
            assert_true (escaped_page.contains ("Aucune entrée d’audit."));

            // CSV export of audit log respects filters and RFC 4180 headers.
            var audit_csv = admin.http.get (AUDIT_ADMIN + "export.csv?actor=alice&model=tasks&correlation_id="
                + Uri.escape_string (csv_req_id, null, false));
            assert_cmpuint (audit_csv.status, CompareOperator.EQ, 200);
            assert_cmpstr (audit_csv.header ("Content-Type"), CompareOperator.EQ, "text/csv; charset=utf-8");
            assert_cmpstr (audit_csv.header ("Content-Disposition"), CompareOperator.EQ,
                "attachment; filename=\"admin-audit.csv\"");
            assert_cmpstr (audit_csv.header ("Cache-Control"), CompareOperator.EQ, "no-store");
            assert_cmpstr (audit_csv.header ("X-Content-Type-Options"), CompareOperator.EQ, "nosniff");
            assert_true (audit_csv.body.has_prefix ("id,actor,model,action,record_id,occurred_at,correlation_id\r\n"));
            assert_true ("alice,tasks,export_csv,2," in audit_csv.body);
            assert_true (csv_req_id in audit_csv.body);
            assert_false ("bulk:mark_done" in audit_csv.body);

            // Grant vr_admin_audit.view explicitly to Charlie -> now authorized.
            demo.account ({ "grant", "charlie", "vr_admin_audit.view" }, false);
            var charlie_audit = charlie.http.get (AUDIT_ADMIN + "?actor=alice");
            assert_cmpuint (charlie_audit.status, CompareOperator.EQ, 200);
            assert_true (charlie_audit.contains ("bulk:mark_done"));
            var charlie_csv = charlie.http.get (AUDIT_ADMIN + "?export=csv&actor=alice");
            assert_cmpuint (charlie_csv.status, CompareOperator.EQ, 200);
            assert_true ("bulk:mark_done" in charlie_csv.body);

            // Admin sessions back-office (/admin/sessions/): Charlie can inspect & revoke their own extra session.
            var charlie2 = new AdminClient (demo.port);
            var charlie2_login = charlie2.http.get (LOGIN);
            assert_cmpuint (charlie2_login.status, CompareOperator.EQ, 200);
            assert_cmpuint (charlie2.http.post_form (LOGIN, {
                "username", "charlie",
                "password", PASSWORD,
                "csrf", extract_csrf (charlie2_login.body)
            }).status, CompareOperator.EQ, 303);
            var sess_page = charlie.http.get (SESSIONS_ADMIN);
            assert_cmpuint (sess_page.status, CompareOperator.EQ, 200);
            assert_true ("Sessions actives" in sess_page.body);
            assert_true ("Session courante" in sess_page.body);
            assert_true ("Révoquer les autres sessions" in sess_page.body);
            // Navigation link appears on admin pages.
            assert_true ("href=\"/admin/sessions/\"" in sess_page.body);
            // Charlie revokes other sessions -> charlie2 gets redirected to login, charlie stays signed in.
            var rev = charlie.http.post_form (SESSIONS_ADMIN, {
                "csrf", extract_csrf (sess_page.body),
                "action", "revoke_others"
            });
            assert_cmpuint (rev.status, CompareOperator.EQ, 303);
            assert_cmpstr (rev.location (), CompareOperator.EQ, SESSIONS_ADMIN);
            assert_cmpuint (charlie.http.get (SESSIONS_ADMIN).status, CompareOperator.EQ, 200);
            assert_cmpuint (charlie2.http.get (SESSIONS_ADMIN).status, CompareOperator.EQ, 303);
            // Audit trail recorded charlie's session revocation.
            var sess_audit = charlie.http.get (AUDIT_ADMIN + "?model=vr_sessions&actor=charlie");
            assert_cmpuint (sess_audit.status, CompareOperator.EQ, 200);
            assert_true ("revoke_other_sessions" in sess_audit.body);
        } finally {
            demo.stop ();
        }
    } catch (Error error) {
        stderr.printf ("Échec authz-bulk : %s\n", error.message);
        return 1;
    }
    print ("Autorisation transversale et actions groupées admin : OK\n");
    return 0;
}
