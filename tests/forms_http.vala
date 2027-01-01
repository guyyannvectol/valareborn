using ValaReborn;
using ValaReborn.Testing;
using DemoTest;

private const string DEMO_FORM = "/demo/formulaire/";
private const string TEST_TITLE = "Été 東京 🌱 <b>\"A+B & C\"</b>";
private const string ESCAPED_TITLE = "Été 東京 🌱 &lt;b&gt;&quot;A+B &amp; C&quot;&lt;/b&gt;";

private void exercise_demo_forms (TestClient client) throws Error {
    var page = client.get (DEMO_FORM);
    assert_cmpuint (page.status, CompareOperator.EQ, 200);
    assert_true (page.contains ("<form method=\"post\" action=\"/demo/formulaire/\" enctype=\"multipart/form-data\">"));
    assert_false (page.contains ("<script"));

    var bad = client.post_form (DEMO_FORM, { "titre", TEST_TITLE, "quantite", "2,5", "suivi", "<oui>" });
    assert_cmpuint (bad.status, CompareOperator.EQ, 422);
    assert_true (bad.contains ("name=\"titre\" value=\"" + ESCAPED_TITLE + "\""));
    assert_true (bad.contains ("name=\"quantite\" value=\"2,5\""));
    assert_true (bad.contains ("<option value=\"&lt;oui&gt;\" selected>&lt;oui&gt;</option>"));
    assert_true (bad.contains ("Valeur invalide pour Quantité"));
    assert_true (bad.contains ("Valeur invalide pour Suivi demandé"));
    assert_false (bad.contains (TEST_TITLE));

    var empty = client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded", new Bytes ({}));
    assert_cmpuint (empty.status, CompareOperator.EQ, 422);
    assert_true (empty.contains ("Champ obligatoire : Titre"));
    assert_true (empty.contains ("Champ obligatoire : Quantité"));
    assert_true (empty.contains ("Champ obligatoire : Suivi demandé"));
    assert_false (empty.contains ("Champ obligatoire : Note"));

    var zero = client.post_form (DEMO_FORM, { "titre", TEST_TITLE, "quantite", "0", "suivi", "0" });
    assert_cmpuint (zero.status, CompareOperator.EQ, 422);
    assert_true (zero.contains ("La quantité doit être positive."));

    var overflow = client.post_form (DEMO_FORM, { "titre", TEST_TITLE, "quantite", "9223372036854775808", "suivi", "0" });
    assert_cmpuint (overflow.status, CompareOperator.EQ, 422);
    assert_true (overflow.contains ("Valeur invalide pour Quantité"));

    var rule = client.post_form (DEMO_FORM, { "titre", TEST_TITLE, "quantite", "1", "suivi", "1" });
    assert_cmpuint (rule.status, CompareOperator.EQ, 422);
    assert_true (rule.contains ("Ajoutez une note si vous demandez un suivi."));

    string encoded_valid = TestClient.encode_form ({ "titre", "  " + TEST_TITLE + "  ", "quantite", " +0042 ", "suivi", "0" });
    var preview = client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded; charset=UTF-8",
        new Bytes (encoded_valid.data));
    assert_cmpuint (preview.status, CompareOperator.EQ, 200);
    assert_true (preview.contains ("<dd>" + ESCAPED_TITLE + "</dd>"));
    assert_false (preview.contains (TEST_TITLE));
    assert_true (preview.contains ("<dd>42</dd>"));
    assert_true (preview.contains ("<dd>Non</dd>"));
    assert_true (preview.contains ("<dd>—</dd>"));
    assert_true (preview.contains ("Aucune donnée enregistrée."));

    var empty_note = client.post_form (DEMO_FORM, { "titre", "  " + TEST_TITLE + "  ", "quantite", " +0042 ", "suivi", "0", "note", "" });
    assert_cmpuint (empty_note.status, CompareOperator.EQ, 200);
    assert_true (empty_note.contains ("<dd>—</dd>"));

    var encoded_note = client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded",
        new Bytes ("titre=Déjà&quantite=1&suivi=1&note=a%3Db%26c".data));
    assert_cmpuint (encoded_note.status, CompareOperator.EQ, 200);
    assert_true (encoded_note.contains ("<dd>Déjà</dd>"));
    assert_true (encoded_note.contains ("<dd>Oui</dd>"));
    assert_true (encoded_note.contains ("<dd>a=b&amp;c</dd>"));
    assert_false (client.get (DEMO_FORM).contains (ESCAPED_TITLE));

    string[] bad_bodies = { "titre=a&%74itre=b", "x=1&x=2", "titre=%GG", "titre=%FF", "titre=%00" };
    foreach (string body in bad_bodies) {
        var r = client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded", new Bytes (body.data));
        assert_cmpuint (r.status, CompareOperator.EQ, 400);
    }
    uint8[] nul_body = { 't', 'i', 't', 'r', 'e', '=', 'a', 0 };
    assert_cmpuint (client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded", new Bytes (nul_body)).status,
        CompareOperator.EQ, 400);
    assert_cmpuint (client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded; charset=latin1",
        new Bytes ("x=1".data)).status, CompareOperator.EQ, 415);

    var json_ok = client.post_text (DEMO_FORM, "{\"titre\":\"JSON\",\"quantite\":4,\"suivi\":false}", "application/json");
    assert_cmpuint (json_ok.status, CompareOperator.EQ, 200);
    assert_true (json_ok.contains ("<dd>JSON</dd>"));
    assert_true (json_ok.contains ("<dd>4</dd>"));

    // Cross-field FormSchema rules apply identically to JSON and MULTIPART.
    var json_rule = client.post_text (DEMO_FORM, "{\"titre\":\"JSON\",\"quantite\":4,\"suivi\":true}", "application/json");
    assert_cmpuint (json_rule.status, CompareOperator.EQ, 422);
    assert_true (json_rule.contains ("Ajoutez une note si vous demandez un suivi."));

    var mp_rule = client.post_multipart (DEMO_FORM,
        { "titre", "Multipart", "quantite", "2", "suivi", "1" }, {});
    assert_cmpuint (mp_rule.status, CompareOperator.EQ, 422);
    assert_true (mp_rule.contains ("Ajoutez une note si vous demandez un suivi."));

    string[] bad_jsons = {
        "x=1", "{\"a\":1,\"a\":2}", "{\"a\":{}}", "{\"a\":\"nul\\u0000\"}",
        "{\"a\":1} {\"b\":2}", "{'a':1}", "{/*comment*/\"a\":1}", "{\"a\":01}", "{\"a\":1,}"
    };
    foreach (string body in bad_jsons) {
        var r = client.post_text (DEMO_FORM, body, "application/json");
        assert_cmpuint (r.status, CompareOperator.EQ, 400);
    }

    // Multipart upload via ValaReborn.Testing.TestClient.post_multipart.
    uint8[] bin_payload = { 0x00, 0xff };
    var mp_ok = client.post_multipart (DEMO_FORM,
        { "titre", "Multipart", "quantite", "2", "suivi", "0" },
        { new TestMultipartFile ("document", "<test>.bin", "application/octet-stream", new Bytes (bin_payload)) }
    );
    assert_cmpuint (mp_ok.status, CompareOperator.EQ, 200);
    assert_true (mp_ok.contains ("<dd>Multipart</dd>"));
    assert_true (mp_ok.contains ("&lt;test&gt;.bin (2 octets)"));

    // Duplicate multipart part -> 400; missing boundary -> 400.
    var dup_buf = new ByteArray ();
    string part_once =
        "--vr-test\r\nContent-Disposition: form-data; name=\"titre\"\r\n\r\nMultipart\r\n" +
        "--vr-test\r\nContent-Disposition: form-data; name=\"quantite\"\r\n\r\n2\r\n" +
        "--vr-test\r\nContent-Disposition: form-data; name=\"suivi\"\r\n\r\n0\r\n";
    dup_buf.append (part_once.data);
    dup_buf.append (part_once.data);
    dup_buf.append ("--vr-test--\r\n".data);
    assert_cmpuint (client.post_raw (DEMO_FORM, "multipart/form-data; boundary=vr-test",
        ByteArray.free_to_bytes ((owned) dup_buf)).status, CompareOperator.EQ, 400);
    assert_cmpuint (client.post_raw (DEMO_FORM, "multipart/form-data", new Bytes ("x=1".data)).status,
        CompareOperator.EQ, 400);

    // Body size limit: 65536 bytes accepted, 65537 rejected with 413.
    string prefix = "titre=A&quantite=1&suivi=0&extra=";
    string limit = prefix + string.nfill (65536 - prefix.length, 'x');
    var at_limit = client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded", new Bytes (limit.data));
    assert_cmpuint (at_limit.status, CompareOperator.EQ, 200);
    assert_true (at_limit.contains ("<h2>Aperçu</h2>"));
    var over_limit = client.post_raw (DEMO_FORM, "application/x-www-form-urlencoded", new Bytes ((limit + "x").data));
    assert_cmpuint (over_limit.status, CompareOperator.EQ, 413);
}

private void exercise_admin_forms (DemoServer demo, AdminClient owner) throws Error {
    string[] base_fields = { "action", "create", "field_title", TEST_TITLE, "field_done", "1" };

    var visitor = new AdminClient (demo.port);
    var v_resp = visitor.http.post_form (TASKS, base_fields);
    assert_cmpuint (v_resp.status, CompareOperator.EQ, 303);
    assert_cmpstr (v_resp.location (), CompareOperator.EQ, LOGIN);

    var reader = new AdminClient (demo.port);
    reader.login ("reader");
    reader.submit (TASKS, "create", { "field_title", TEST_TITLE, "field_done", "1" }, 403);
    assert_cmpint (extract_ids (owner.http.get (TASKS).body).length, CompareOperator.EQ, 0);

    // Missing CSRF, bad CSRF, bad Origin, duplicate fields.
    assert_cmpuint (owner.http.post_form (TASKS, base_fields).status, CompareOperator.EQ, 403);
    owner.submit (TASKS, "create", { "csrf", "invalid", "field_title", TEST_TITLE, "field_done", "1" }, 403);
    owner.submit (TASKS, "create", { "field_title", TEST_TITLE, "field_done", "1" }, 403,
        { "Origin", "https://example.invalid" });
    assert_cmpuint (owner.http.post_form (TASKS, {
        "action", "create", "field_title", TEST_TITLE, "field_done", "1", "csrf", owner.token, "csrf", "other"
    }).status, CompareOperator.EQ, 400);
    assert_cmpuint (owner.http.post_form (TASKS, {
        "action", "create", "field_title", TEST_TITLE, "field_done", "1", "csrf", owner.token, "field_title", "Autre titre"
    }).status, CompareOperator.EQ, 400);

    owner.submit (TAGS, "create", { "field_name", "Étiquette" }, 303);
    string[] tag_ids = extract_ids (owner.http.get (TAGS).body);
    assert_cmpint (tag_ids.length, CompareOperator.EQ, 1);
    string tag = tag_ids[0];

    var inv = owner.submit (TASKS, "create", {
        "field_title", TEST_TITLE, "field_done", "<invalide>", "field_project_id", "0",
        "related", "1", "related_" + tag, "1"
    }, 400);
    assert_true (inv.contains ("name=\"field_title\" value=\"" + ESCAPED_TITLE + "\""));
    assert_false (inv.contains (TEST_TITLE));
    assert_true (inv.contains ("<option value=\"&lt;invalide&gt;\" selected>&lt;invalide&gt;</option>"));
    assert_true (inv.contains ("name=\"related_%s\" value=\"1\" checked".printf (tag)));
    assert_true (inv.contains ("Valeur invalide pour Terminée"));
    assert_true (inv.contains ("Valeur invalide pour Projet"));

    var missing = owner.submit (TASKS, "create", {}, 400);
    assert_true (missing.contains ("Champ obligatoire : Titre"));
    assert_true (missing.contains ("Champ obligatoire : Terminée"));

    var too_long = new StringBuilder ();
    for (int i = 0; i < 201; i++)
        too_long.append ("界");
    owner.submit (TASKS, "create", { "field_title", too_long.str, "field_done", "1" }, 400);
    assert_cmpint (extract_ids (owner.http.get (TASKS).body).length, CompareOperator.EQ, 0);

    var created = owner.submit (TASKS, "create", { "field_title", TEST_TITLE, "field_done", "1" }, 303);
    assert_cmpstr (created.location (), CompareOperator.EQ, TASKS);
    assert_true (owner.http.get (TASKS).contains (ESCAPED_TITLE));

    var db = demo.open_database ();
    var task_rows = db.query ("SELECT title, done, project_id FROM tasks");
    assert_cmpuint (task_rows.length, CompareOperator.EQ, 1);
    assert_cmpstr (task_rows[0].get (0), CompareOperator.EQ, TEST_TITLE);
    assert_cmpstr (task_rows[0].get (1), CompareOperator.EQ, "1");
    assert_null (task_rows[0].get (2));
    var link_rows = db.query ("SELECT count(*) FROM task_tags");
    assert_cmpstr (link_rows[0].get (0), CompareOperator.EQ, "0");

    string scoped = "/admin/etiquette-personnelle/";
    assert_cmpint (extract_ids (owner.http.get (scoped).body).length, CompareOperator.EQ, 0);
    owner.submit (scoped, "update", { "id", tag, "field_name", "admin" }, 404);
    owner.submit (scoped, "create", { "field_name", "autre" }, 403);
    owner.submit (scoped, "create", { "field_name", "admin" }, 303);
    string[] personal_ids = extract_ids (owner.http.get (scoped).body);
    assert_cmpint (personal_ids.length, CompareOperator.EQ, 1);
    string personal = personal_ids[0];
    owner.submit (scoped, "update", { "id", personal, "field_name", "autre" }, 403);
    owner.submit (scoped, "update", { "id", personal, "field_name", "admin" }, 303);
    owner.submit (scoped, "delete", { "id", personal }, 303);
    assert_cmpint (extract_ids (owner.http.get (scoped).body).length, CompareOperator.EQ, 0);

    var audit_rows = db.query ("SELECT actor, model, action, record_id FROM vr_admin_audit ORDER BY id");
    assert_cmpuint (audit_rows.length, CompareOperator.EQ, 3);
    string[] expected_actions = { "create", "update", "delete" };
    for (int i = 0; i < 3; i++) {
        assert_cmpstr (audit_rows[i].get (0), CompareOperator.EQ, "admin");
        assert_cmpstr (audit_rows[i].get (1), CompareOperator.EQ, "tags");
        assert_cmpstr (audit_rows[i].get (2), CompareOperator.EQ, expected_actions[i]);
        assert_cmpstr (audit_rows[i].get (3), CompareOperator.EQ, personal);
    }
}

int main (string[] args) {
    if (args.length != 2) {
        stderr.printf ("Usage : %s DEMO\n", args[0]);
        return 2;
    }
    try {
        var demo = new DemoServer (args[1], "vr-forms-http");
        demo.account ({ "bootstrap", "admin" }, true);
        demo.account ({ "create", "reader" }, true);
        demo.account ({ "grant", "reader", "tasks.view" }, false);
        demo.start ();
        try {
            var owner = new AdminClient (demo.port);
            exercise_demo_forms (owner.http);
            owner.login ("admin");
            exercise_admin_forms (demo, owner);
        } finally {
            demo.stop ();
        }
    } catch (Error error) {
        stderr.printf ("Échec forms-http : %s\n", error.message);
        return 1;
    }
    print ("Formulaires HTTP, multipart et administration : OK\n");
    return 0;
}
