using ValaReborn;
using ValaReborn.Testing;
using DemoTest;

private const string POLICY_ADMIN = "/admin/taches-politique/";
private const string POLICY_API = "/api/politique/taches/";

private GenericArray<Row> fetch_audit (DemoServer demo, string actor) throws DatabaseError {
    var db = demo.open_database ();
    return db.query (
        "SELECT actor, model, action, record_id FROM vr_admin_audit WHERE actor = '%s' ORDER BY id ASC".printf (actor)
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
