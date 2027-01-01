using ValaReborn;
using ValaReborn.Testing;
using DemoTest;

private Json.Object parse_patch (string frame) throws Error {
    assert_true (frame.has_prefix ("children\n"));
    string payload = frame.substring ("children\n".length);
    var parser = new Json.Parser ();
    if (!parser.load_from_data (payload, (ssize_t) payload.length))
        throw new TestError.INVALID_JSON ("JSON de patch invalide : " + payload);
    return parser.get_root ().get_object ();
}

private void assert_int_array (Json.Array arr, int64[] expected) {
    assert_cmpuint (arr.get_length (), CompareOperator.EQ, expected.length);
    for (int i = 0; i < expected.length; i++)
        assert_cmpint ((int) arr.get_int_element ((uint) i), CompareOperator.EQ, (int) expected[i]);
}

private void check_keyed_lines (TestClient client) throws Error {
    var page = client.get ("/lignes/");
    assert_cmpuint (page.status, CompareOperator.EQ, 200);
    string ticket = extract_match (page.body, "data-vr-ticket=\"([^\"]+)\"");
    assert_true (page.contains ("data-vr-key=\"carnets\""));
    assert_true (page.contains ("data-vr-key=\"stylos\""));
    assert_true (page.contains ("0 / 5 — En cours"));

    string parent = extract_match (page.body, "data-vr-component=\"(\\d+)\" data-vr-mode=\"server\">");
    string carnets = extract_match (page.body, "data-vr-component=\"(\\d+)\" data-vr-mode=\"server\" data-vr-key=\"carnets\"");
    string stylos = extract_match (page.body, "data-vr-component=\"(\\d+)\" data-vr-mode=\"server\" data-vr-key=\"stylos\"");
    int64 parent_i = int64.parse (parent);
    int64 carnets_i = int64.parse (carnets);
    int64 stylos_i = int64.parse (stylos);

    var ws = client.connect_websocket ("/_vr/socket?" + ticket);
    try {
        // Pack carnets twice and stylos once.
        string[] step_cids = { carnets, carnets, stylos };
        string[] step_expected = { "1 / 3", "2 / 3", "1 / 2" };
        string[] step_totals = { "1", "2", "3" };
        for (int i = 0; i < step_cids.length; i++) {
            ws.send_text (step_cids[i] + ":1");
            string view = ws.receive_text ();
            assert_true (view.has_prefix (step_cids[i] + "\n"));
            assert_true ("<output>%s</output>".printf (step_expected[i]) in view);
            string summary = ws.receive_text ();
            assert_true (summary.has_prefix (parent + "\n"));
            assert_true ("%s / 5 — En cours".printf (step_totals[i]) in summary);
        }

        // Insert "classeurs" at head.
        ws.send_text (parent + ":1");
        string summary = ws.receive_text ();
        assert_true (summary.has_prefix (parent + "\n"));
        assert_true ("3 / 9 — En cours" in summary);
        var patch = parse_patch (ws.receive_text ());
        assert_cmpint ((int) patch.get_int_member ("parent"), CompareOperator.EQ, (int) parent_i);
        assert_cmpuint (patch.get_array_member ("removed").get_length (), CompareOperator.EQ, 0);
        var added = patch.get_array_member ("added");
        assert_cmpuint (added.get_length (), CompareOperator.EQ, 1);
        var added_obj = added.get_object_element (0);
        int64 classeurs_i = added_obj.get_int_member ("id");
        string classeurs = classeurs_i.to_string ();
        assert_true ("data-vr-key=\"classeurs\"" in added_obj.get_string_member ("html"));
        assert_int_array (patch.get_array_member ("order"), { classeurs_i, carnets_i, stylos_i });

        // Reverse order: no additions, no removals, exact reversed IDs.
        ws.send_text (parent + ":2");
        ws.receive_text ();
        patch = parse_patch (ws.receive_text ());
        assert_cmpuint (patch.get_array_member ("added").get_length (), CompareOperator.EQ, 0);
        assert_cmpuint (patch.get_array_member ("removed").get_length (), CompareOperator.EQ, 0);
        assert_int_array (patch.get_array_member ("order"), { stylos_i, carnets_i, classeurs_i });

        // Update target parameter of "stylos" via Mount.keyed updater without remount.
        ws.send_text (parent + ":4");
        summary = ws.receive_text ();
        assert_true ("3 / 11 — En cours" in summary);
        string stylos_view = ws.receive_text ();
        assert_true (stylos_view.has_prefix (stylos + "\n"));
        assert_true ("<output>1 / 4</output>" in stylos_view);

        // Remove first item ("stylos"): "carnets" keeps 2/3, "classeurs" keeps 0/4.
        ws.send_text (parent + ":3");
        summary = ws.receive_text ();
        assert_true ("2 / 7 — En cours" in summary);
        patch = parse_patch (ws.receive_text ());
        assert_int_array (patch.get_array_member ("removed"), { stylos_i });
        assert_int_array (patch.get_array_member ("order"), { carnets_i, classeurs_i });

        // Newly inserted "classeurs" handles events and updates parent total.
        ws.send_text (classeurs + ":1");
        string view = ws.receive_text ();
        assert_true (view.has_prefix (classeurs + "\n"));
        assert_true ("<output>1 / 4</output>" in view);
        summary = ws.receive_text ();
        assert_true ("3 / 7 — En cours" in summary);
    } finally {
        ws.close ();
    }
}

private void check_preparation_parity (TestClient client, string node) throws Error {
    var page = client.get ("/preparation-parite/");
    assert_cmpuint (page.status, CompareOperator.EQ, 200);
    string body = page.body;
    string ticket = extract_match (body, "data-vr-ticket=\"([^\"]+)\"");
    string server_id = extract_match (body, "data-vr-component=\"(\\d+)\" data-vr-mode=\"server\"");
    var wasm_re = new Regex ("data-vr-mode=\"wasm\" data-vr-module=\"([^\"]+)\" data-vr-initial-text=\"([^\"]+)\"");
    MatchInfo info;
    assert_true (wasm_re.match (body, 0, out info));
    string module_url = info.fetch (1);
    string initial_b64 = info.fetch (2);
    assert_true ("data-vr-mode=\"auto\" data-vr-module=\"" in body);

    uint8[] decoded = Base64.decode (initial_b64);
    var init_buf = new uint8[decoded.length + 1];
    if (decoded.length > 0)
        Memory.copy (init_buf, decoded, decoded.length);
    init_buf[decoded.length] = 0;
    string initial_state = (string) init_buf;

    // Fetch compiled WASM binary.
    var wasm_resp = client.get (module_url);
    assert_cmpuint (wasm_resp.status, CompareOperator.EQ, 200);
    assert_true ((wasm_resp.content_type () ?? "").has_prefix ("application/wasm"));

    // Collect HTML after each step on Server (@onclick, @bind:input on <input>/<textarea>, @bind on <select>, @if int comparisons).
    // Event IDs in PreparationParity: 1 = @bind:input="note", 2 = @onclick="pack", 3 = @onclick="unpack",
    // 4 = @bind="priority" (<select>), 5 = @bind:input="details" (<textarea>), 6 = target (int).
    int[] step_events = { 3, 2, 1, 4, 5, 2, 2, 1, 2, 3, 1, 5, 6, 6, 6 };
    string[] step_payloads = {
        "", "", "Urgent <café> & \"urgent\"", "express", "Ligne 1\nLigne <2> & \"ok\"",
        "", "", "Note finale 🌱", "", "", "", "", "2", "-2147483648", "2147483647"
    };
    string[] server_views = {};
    var ws = client.connect_websocket ("/_vr/socket?" + ticket);
    try {
        ws.send_text (server_id + ":0");
        string f0 = ws.receive_text ();
        server_views += f0.substring (f0.index_of_char ('\n') + 1);
        for (int i = 0; i < step_events.length; i++) {
            if (i == 1) {
                foreach (string invalid in new string[] { "2147483648", "-2147483649", "2.5", " 3", "1x", "" })
                    ws.send_text (server_id + ":6:" + invalid);
            }
            string msg = step_payloads[i] == ""
                ? "%s:%d".printf (server_id, step_events[i])
                : "%s:%d:%s".printf (server_id, step_events[i], step_payloads[i]);
            ws.send_text (msg);
            string fn = ws.receive_text ();
            server_views += fn.substring (fn.index_of_char ('\n') + 1);
        }
    } finally {
        ws.close ();
    }
    assert_true ("<p data-vr-empty>Aucun carnet emballé</p>" in server_views[0]);
    assert_false ("data-vr-progress" in server_views[0]);
    assert_false ("data-vr-remaining" in server_views[0]);
    assert_false ("data-vr-dispatch-badge" in server_views[0]);
    assert_true ("<p data-vr-progress>Progression en cours</p>" in server_views[2]);
    assert_true ("<p data-vr-remaining>Emballage partiel</p>" in server_views[2]);
    assert_false ("data-vr-dispatch-badge" in server_views[2]);
    assert_false ("data-vr-empty" in server_views[2]);
    assert_true ("Urgent &lt;café&gt; &amp; &quot;urgent&quot;" in server_views[3]);
    assert_true ("data-vr-value=\"express\"" in server_views[4]);
    assert_true ("<p data-vr-priority>express</p>" in server_views[4]);
    assert_true ("<p data-vr-dispatch-badge>Expédition prioritaire ou prête</p>" in server_views[4]);
    assert_true ("Ligne 1\nLigne &lt;2&gt; &amp; &quot;ok&quot;</textarea>" in server_views[5]);
    assert_true ("<p data-vr-details>Ligne 1\nLigne &lt;2&gt; &amp; &quot;ok&quot;</p>" in server_views[5]);
    assert_false ("data-vr-remaining" in server_views[7]);
    assert_true ("<p data-vr-note>Note finale 🌱</p>" in server_views[8]);
    assert_true ("<p data-vr-remaining>Emballage partiel</p>" in server_views[10]);
    assert_false ("data-vr-note" in server_views[11]);
    assert_false ("data-vr-details" in server_views[12]);
    assert_true ("2 / 2 — Prête" in server_views[13]);
    assert_false ("data-vr-expedite" in server_views[13]);
    assert_true ("value=\"-2147483648\"" in server_views[14]);
    assert_true ("data-vr-expedite" in server_views[15]);

    // Build JSON payload for Node WebAssembly parity check.
    var builder = new Json.Builder ();
    builder.begin_object ();
    builder.set_member_name ("initial").add_string_value (initial_state);
    builder.set_member_name ("steps").begin_array ();
    for (int i = 0; i < step_events.length; i++) {
        builder.begin_object ();
        builder.set_member_name ("event").add_int_value (step_events[i]);
        builder.set_member_name ("payload").add_string_value (step_payloads[i]);
        builder.end_object ();
    }
    builder.end_array ();
    builder.set_member_name ("expected").begin_array ();
    foreach (string view in server_views)
        builder.add_string_value (view);
    builder.end_array ();
    builder.end_object ();
    var gen = new Json.Generator ();
    gen.set_root (builder.get_root ());
    string payload = gen.to_data (null);

    string wasm_script = """
        const assert = require("node:assert/strict");
        const { initial, steps, expected } = JSON.parse(process.argv[1]);
        const module = new WebAssembly.Module(require("node:fs").readFileSync(0));
        assert.deepEqual(WebAssembly.Module.imports(module), []);
        const api = new WebAssembly.Instance(module).exports;
        function put(text) {
            const bytes = new TextEncoder().encode(text + String.fromCharCode(0));
            const pointer = api.malloc(bytes.length);
            new Uint8Array(api.memory.buffer).set(bytes, pointer);
            return pointer;
        }
        function read(pointer) {
            const bytes = new Uint8Array(api.memory.buffer);
            return new TextDecoder().decode(bytes.subarray(pointer, bytes.indexOf(0, pointer)));
        }
        let state = put(initial);
        assert.equal(api.vr_text_validate(state), 1);
        assert.equal(read(api.vr_text_view(state)), expected[0]);
        for (const invalid of ["2147483648", "-2147483649", "2.5", " 3", "1x", ""])
            assert.equal(api.vr_text_dispatch(state, 6, put(invalid)), 0);
        for (let i = 0; i < steps.length; i++) {
            state = api.vr_text_dispatch(state, steps[i].event, put(steps[i].payload));
            assert.notEqual(state, 0);
            assert.equal(read(api.vr_text_view(state)), expected[i + 1]);
        }
    """;

    var proc = new Subprocess.newv (
        { node, "-e", wasm_script, payload },
        SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE
    );
    Bytes? out_bytes = null;
    Bytes? err_bytes = null;
    proc.communicate (wasm_resp.raw_body, null, out out_bytes, out err_bytes);
    if (!proc.get_successful ()) {
        string err_msg = "";
        if (err_bytes != null && err_bytes.get_size () > 0) {
            unowned uint8[] raw = err_bytes.get_data ();
            var copy = new uint8[raw.length + 1];
            Memory.copy (copy, raw, raw.length);
            copy[raw.length] = 0;
            err_msg = (string) copy;
        }
        throw new TestError.INVALID_ARGUMENT ("Échec parité WebAssembly (Node) : " + err_msg);
    }
}

private void check_filtered_list_parity (TestClient client, string node) throws Error {
    var page = client.get ("/liste-parite/");
    assert_cmpuint (page.status, CompareOperator.EQ, 200);
    string body = page.body;
    string ticket = extract_match (body, "data-vr-ticket=\"([^\"]+)\"");
    string server_id = extract_match (body, "data-vr-component=\"(\\d+)\" data-vr-mode=\"server\"");
    var wasm_re = new Regex ("data-vr-mode=\"wasm\" data-vr-module=\"([^\"]+)\" data-vr-initial-text=\"([^\"]+)\"");
    MatchInfo info;
    assert_true (wasm_re.match (body, 0, out info));
    string module_url = info.fetch (1);
    string initial_b64 = info.fetch (2);
    assert_true ("data-vr-mode=\"auto\" data-vr-module=\"" in body);

    uint8[] decoded = Base64.decode (initial_b64);
    var init_buf = new uint8[decoded.length + 1];
    if (decoded.length > 0)
        Memory.copy (init_buf, decoded, decoded.length);
    init_buf[decoded.length] = 0;
    string initial_state = (string) init_buf;
    assert_true (initial_state.has_prefix ("valareborn-state:v1:edits=int,only_long=bool,filter=string,category=string:"));

    var wasm_resp = client.get (module_url);
    assert_cmpuint (wasm_resp.status, CompareOperator.EQ, 200);
    assert_true ((wasm_resp.content_type () ?? "").has_prefix ("application/wasm"));

    // Event IDs in FilteredListParity:
    // 1 = @onsubmit="add_item", 2 = @bind:input="filter" + @bind:after="bump",
    // 3 = @bind="only_long", 4 = @onclick="clear_filter", 5 = @onclick="remove_item",
    // 6 = @bind="category" (<select>)
    int[] step_events = { 1, 1, 6, 1, 2, 3, 4, 5, 2 };
    string[] step_payloads = {
        "Court",
        "Carnet <café> & \"notes\"",
        "urgent",
        "Serveur Vala 🌱",
        "café",
        "1",
        "",
        "0",
        "Vala"
    };
    string[] server_views = {};
    var ws = client.connect_websocket ("/_vr/socket?" + ticket);
    try {
        ws.send_text (server_id + ":0");
        string f0 = ws.receive_text ();
        server_views += f0.substring (f0.index_of_char ('\n') + 1);
        for (int i = 0; i < step_events.length; i++) {
            string msg = step_payloads[i] == ""
                ? "%s:%d".printf (server_id, step_events[i])
                : "%s:%d:%s".printf (server_id, step_events[i], step_payloads[i]);
            ws.send_text (msg);
            string fn = ws.receive_text ();
            server_views += fn.substring (fn.index_of_char ('\n') + 1);
        }
    } finally {
        ws.close ();
    }
    assert_true ("<p data-vr-empty>Liste vide</p>" in server_views[0]);
    assert_false ("data-vr-multi" in server_views[0]);
    assert_false ("data-vr-urgent-list" in server_views[0]);
    assert_false ("data-vr-edited" in server_views[0]);
    assert_false ("data-vr-empty" in server_views[1]);
    assert_true ("<p data-vr-multi>Plusieurs éléments</p>" in server_views[2]);
    assert_false ("data-vr-urgent-list" in server_views[2]);
    assert_true ("data-vr-value=\"urgent\"" in server_views[3]);
    assert_true ("<p data-vr-category>urgent</p>" in server_views[3]);
    assert_true ("<p data-vr-urgent-list>Liste urgente active</p>" in server_views[3]);
    assert_true ("Carnet &lt;café&gt; &amp; &quot;notes&quot;" in server_views[5]);
    assert_true ("<p data-vr-edited>Historique modifié</p>" in server_views[5]);
    assert_false ("Court" in server_views[5]);
    assert_true ("<p data-vr-filter>café</p>" in server_views[5]);
    assert_true ("Serveur Vala 🌱" in server_views[9]);
    assert_false ("Carnet &lt;café&gt;" in server_views[9]);

    var builder = new Json.Builder ();
    builder.begin_object ();
    builder.set_member_name ("initial").add_string_value (initial_state);
    builder.set_member_name ("steps").begin_array ();
    for (int i = 0; i < step_events.length; i++) {
        builder.begin_object ();
        builder.set_member_name ("event").add_int_value (step_events[i]);
        builder.set_member_name ("payload").add_string_value (step_payloads[i]);
        builder.end_object ();
    }
    builder.end_array ();
    builder.set_member_name ("expected").begin_array ();
    foreach (string view in server_views)
        builder.add_string_value (view);
    builder.end_array ();
    builder.end_object ();
    var gen = new Json.Generator ();
    gen.set_root (builder.get_root ());
    string payload = gen.to_data (null);

    string wasm_script = """
        const assert = require("node:assert/strict");
        const { initial, steps, expected } = JSON.parse(process.argv[1]);
        const module = new WebAssembly.Module(require("node:fs").readFileSync(0));
        assert.deepEqual(WebAssembly.Module.imports(module), []);
        const api = new WebAssembly.Instance(module).exports;
        function put(text) {
            const bytes = new TextEncoder().encode(text + String.fromCharCode(0));
            const pointer = api.malloc(bytes.length);
            new Uint8Array(api.memory.buffer).set(bytes, pointer);
            return pointer;
        }
        function read(pointer) {
            const bytes = new Uint8Array(api.memory.buffer);
            return new TextDecoder().decode(bytes.subarray(pointer, bytes.indexOf(0, pointer)));
        }
        // Reject corrupted, old-version, or non-canonical combined @state payloads.
        assert.equal(api.vr_text_validate(put("valareborn-list:v1\n")), 0);
        assert.equal(api.vr_text_validate(put("valareborn-state:v2:edits=int,only_long=bool,filter=string,category=string:0,0,0:,4:tous\n")), 0);
        assert.equal(api.vr_text_validate(put("valareborn-state:v1:edits=int,only_long=bool,filter=string,category=string:0,0,0:,4:tous")), 0);
        assert.equal(api.vr_text_validate(put("valareborn-state:v1:edits=int,only_long=bool,filter=string,category=string:00,0,0:,4:tous\n")), 0);

        let state = put(initial);
        assert.equal(api.vr_text_validate(state), 1);
        assert.equal(read(api.vr_text_view(state)), expected[0]);
        for (let i = 0; i < steps.length; i++) {
            state = api.vr_text_dispatch(state, steps[i].event, put(steps[i].payload));
            assert.notEqual(state, 0);
            assert.equal(read(api.vr_text_view(state)), expected[i + 1]);
        }
    """;

    var proc = new Subprocess.newv (
        { node, "-e", wasm_script, payload },
        SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE
    );
    Bytes? out_bytes = null;
    Bytes? err_bytes = null;
    proc.communicate (wasm_resp.raw_body, null, out out_bytes, out err_bytes);
    if (!proc.get_successful ()) {
        string err_msg = "";
        if (err_bytes != null && err_bytes.get_size () > 0) {
            unowned uint8[] raw = err_bytes.get_data ();
            var copy = new uint8[raw.length + 1];
            Memory.copy (copy, raw, raw.length);
            copy[raw.length] = 0;
            err_msg = (string) copy;
        }
        throw new TestError.INVALID_ARGUMENT ("Échec parité @state+scalaires WebAssembly (Node) : " + err_msg);
    }
}

int main (string[] args) {
    if (args.length != 3) {
        stderr.printf ("Usage : %s DEMO NODE\n", args[0]);
        return 2;
    }
    try {
        var demo = new DemoServer (args[1], "vr-keyed-lines");
        demo.start ();
        try {
            var client = new AdminClient (demo.port);
            check_keyed_lines (client.http);
            check_preparation_parity (client.http, args[2]);
            check_filtered_list_parity (client.http, args[2]);
        } finally {
            demo.stop ();
        }
    } catch (Error error) {
        stderr.printf ("Échec keyed-lines : %s\n", error.message);
        return 1;
    }
    print ("Lignes dynamiques à clés stables et parité Server/WebAssembly : OK\n");
    return 0;
}
