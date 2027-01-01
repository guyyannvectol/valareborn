using ValaReborn;
using ValaReborn.Testing;
using DemoTest;

private string frame_body (string frame) throws Error {
    int nl = frame.index_of_char ('\n');
    if (nl < 0)
        throw new TestError.INVALID_ARGUMENT ("Trame WebSocket sans saut de ligne : " + frame);
    return frame.substring (nl + 1);
}

private void check_interactive_form (TestClient client) throws Error {
    var page = client.get ("/formulaire-interactif/");
    assert_cmpuint (page.status, CompareOperator.EQ, 200);
    string ticket = extract_match (page.body, "data-vr-ticket=\"([^\"]+)\"");
    string comp_id = extract_match (page.body, "data-vr-component=\"(\\d+)\" data-vr-mode=\"server\"");
    assert_true (page.contains ("data-vr-loading=\"1\""));
    assert_true (page.contains ("Chargement des préférences…"));

    var ws = client.connect_websocket ("/_vr/socket?" + ticket);
    try {
        // 1. on_mount_async completes and pushes the loaded form frame automatically.
        string loaded = ws.receive_text ();
        assert_true (loaded.has_prefix (comp_id + "\n"));
        string body = frame_body (loaded);
        assert_false ("data-vr-loading=\"1\"" in body);
        assert_true ("data-vr-value=\"express\"" in body);
        assert_true ("name=\"title\"" in body);

        string form_event = extract_match (body, "<form[^>]*data-vr-event=\"(\\d+)\"");
        string title_event = extract_match (body, "<input[^>]*name=\"title\"[^>]*data-vr-event=\"(\\d+)\"");
        string quantity_event = extract_match (body, "<input[^>]*name=\"quantity\"[^>]*data-vr-event=\"(\\d+)\"");
        string priority_event = extract_match (body, "<select[^>]*name=\"priority\"[^>]*data-vr-event=\"(\\d+)\"");
        string urgent_event = extract_match (body, "<input[^>]*name=\"urgent\"[^>]*data-vr-event=\"(\\d+)\"");
        string note_event = extract_match (body, "<textarea[^>]*name=\"note\"[^>]*data-vr-event=\"(\\d+)\"");

        assert_true ("data-vr-event=\"%s\" data-vr-bind=\"input\"".printf (title_event) in body);
        assert_true ("data-vr-event=\"%s\" data-vr-bind=\"change\"".printf (quantity_event) in body);
        assert_true ("data-vr-event=\"%s\" data-vr-bind=\"change\"".printf (priority_event) in body);
        assert_true ("data-vr-event=\"%s\" data-vr-bind=\"change\"".printf (urgent_event) in body);
        assert_true ("data-vr-event=\"%s\" data-vr-bind=\"change\"".printf (note_event) in body);

        // 2. Live validation via @bind:input + @bind:after.
        ws.send_text ("%s:%s:".printf (comp_id, title_event));
        string view = frame_body (ws.receive_text ());
        assert_true ("data-vr-error=\"title\"" in view);
        assert_true ("Champ obligatoire : Titre" in view);

        ws.send_text ("%s:%s:   ".printf (comp_id, title_event));
        view = frame_body (ws.receive_text ());
        assert_true ("data-vr-error=\"title\"" in view);
        assert_true ("Valeur invalide pour Titre" in view);

        ws.send_text ("%s:%s:Commande <b>Nord</b>".printf (comp_id, title_event));
        view = frame_body (ws.receive_text ());
        assert_false ("data-vr-error=\"title\"" in view);
        assert_true ("value=\"Commande &lt;b&gt;Nord&lt;/b&gt;\"" in view);

        // 3. Quantity validation (non-positive rejected, then valid).
        ws.send_text ("%s:%s:0".printf (comp_id, quantity_event));
        view = frame_body (ws.receive_text ());
        assert_true ("data-vr-error=\"quantity\"" in view);
        assert_true ("positive" in view);

        ws.send_text ("%s:%s:4".printf (comp_id, quantity_event));
        view = frame_body (ws.receive_text ());
        assert_false ("data-vr-error=\"quantity\"" in view);

        // 4. Select, checkbox and textarea two-way bindings.
        ws.send_text ("%s:%s:standard".printf (comp_id, priority_event));
        view = frame_body (ws.receive_text ());
        assert_true ("data-vr-value=\"standard\"" in view);

        ws.send_text ("%s:%s:1".printf (comp_id, urgent_event));
        view = frame_body (ws.receive_text ());
        assert_true ((" checked>" in view) || (" checked " in view));

        // 4b. Submitting with urgent=1 and empty note triggers cross-field FormSchema rule.
        ws.send_text ("%s:%s".printf (comp_id, form_event));
        view = frame_body (ws.receive_text ());
        assert_true ("data-vr-error=\"form\"" in view);
        assert_true ("Ajoutez une note pour un suivi prioritaire." in view);
        assert_false ("data-vr-summary=\"1\"" in view);

        ws.send_text ("%s:%s:Livrer <matin>".printf (comp_id, note_event));
        view = frame_body (ws.receive_text ());
        assert_true (">Livrer &lt;matin&gt;</textarea>" in view);

        // 5. Submit form without vr-payload -> summary + @foreach history.
        ws.send_text ("%s:%s".printf (comp_id, form_event));
        view = frame_body (ws.receive_text ());
        assert_false ("data-vr-error=\"form\"" in view);
        assert_true ("data-vr-summary=\"1\"" in view);
        assert_true ("Enregistré : Commande &lt;b&gt;Nord&lt;/b&gt; (4, standard, suivi)" in view);
        assert_true ("<li>Commande &lt;b&gt;Nord&lt;/b&gt; (4, standard, suivi)</li>" in view);
    } finally {
        ws.close ();
    }
}

int main (string[] args) {
    if (args.length != 2) {
        stderr.printf ("Usage : %s DEMO\n", args[0]);
        return 2;
    }
    try {
        var demo = new DemoServer (args[1], "vr-async-binding");
        demo.start ();
        try {
            var client = new AdminClient (demo.port);
            check_interactive_form (client.http);
        } finally {
            demo.stop ();
        }
    } catch (Error error) {
        stderr.printf ("Échec async-binding : %s\n", error.message);
        return 1;
    }
    print ("Initialisation asynchrone, liaison bidirectionnelle @bind et validation : OK\n");
    return 0;
}
