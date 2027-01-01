namespace ValaReborn.Testing {
    public errordomain TestError {
        INVALID_ARGUMENT,
        UNSAFE_DATABASE,
        TIMEOUT,
        INVALID_JSON,
        WEBSOCKET_CLOSED
    }

    /**
     * Snapshot of an HTTP response returned by TestClient.
     */
    public class TestResponse : Object {
        private class HeaderEntry : Object {
            public string name;
            public string value;

            public HeaderEntry (string name, string value) {
                this.name = name;
                this.value = value;
            }
        }

        public uint status { get; private set; }
        public string reason { get; private set; }
        public Bytes raw_body { get; private set; }
        private GenericArray<HeaderEntry> headers_list = new GenericArray<HeaderEntry> ();

        public string body {
            owned get {
                unowned uint8[] data = raw_body.get_data ();
                if (data.length == 0)
                    return "";
                var copy = new uint8[data.length + 1];
                Memory.copy (copy, data, data.length);
                copy[data.length] = 0;
                return (string) copy;
            }
        }

        internal TestResponse (uint status, string? reason, Soup.MessageHeaders response_headers, Bytes raw_body) {
            this.status = status;
            this.reason = reason ?? "";
            this.raw_body = raw_body;
            response_headers.foreach ((name, value) => {
                headers_list.add (new HeaderEntry (name, value));
            });
        }

        /** Return the first header value matching name (case-insensitive), or null if absent. */
        public string? header (string name) {
            for (uint i = 0; i < headers_list.length; i++) {
                if (headers_list[i].name.ascii_casecmp (name) == 0)
                    return headers_list[i].value;
            }
            return null;
        }

        /** Return all header values matching name (case-insensitive), e.g. Set-Cookie. */
        public string[] header_values (string name) {
            string[] values = {};
            for (uint i = 0; i < headers_list.length; i++) {
                if (headers_list[i].name.ascii_casecmp (name) == 0)
                    values += headers_list[i].value;
            }
            return values;
        }

        public string? content_type () {
            return header ("Content-Type");
        }

        public string? location () {
            return header ("Location");
        }

        /** Extract the value of a cookie from Set-Cookie response headers, or null if absent. */
        public string? cookie (string name) {
            string prefix = name + "=";
            foreach (string raw in header_values ("Set-Cookie")) {
                string first = raw.split (";", 2)[0].strip ();
                if (first.has_prefix (prefix))
                    return first.substring (prefix.length);
            }
            return null;
        }

        public bool is_success () {
            return status >= 200 && status < 300;
        }

        public bool is_redirect () {
            return status >= 300 && status < 400;
        }

        public bool contains (string text) {
            return text in body;
        }

        /** Return true when the response body parses as valid JSON. */
        public bool is_valid_json () {
            return parse_json_root () != null;
        }

        /** Read a string member from a JSON object response body, or null if absent/not a string. */
        public string? json_string (string member) {
            var obj = json_root_object ();
            if (obj == null || !obj.has_member (member))
                return null;
            unowned Json.Node? node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE)
                return null;
            return node.get_value_type () == typeof (string) ? node.get_string () : null;
        }

        /** Read an integer member from a JSON object response body, or null if absent/not an int. */
        public int64? json_int (string member) {
            var obj = json_root_object ();
            if (obj == null || !obj.has_member (member))
                return null;
            unowned Json.Node? node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE)
                return null;
            var value_type = node.get_value_type ();
            if (value_type == typeof (int64) || value_type == typeof (int))
                return node.get_int ();
            return null;
        }

        /** Read a boolean member from a JSON object response body, or null if absent/not a bool. */
        public bool? json_bool (string member) {
            var obj = json_root_object ();
            if (obj == null || !obj.has_member (member))
                return null;
            unowned Json.Node? node = obj.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE)
                return null;
            if (node.get_value_type () == typeof (bool))
                return node.get_boolean ();
            return null;
        }

        /**
         * Return the length of a JSON array (root array when member is null, or object[member]),
         * or -1 if the JSON body is invalid or the target is not an array.
         */
        public int json_array_length (string? member = null) {
            var root = parse_json_root ();
            if (root == null)
                return -1;
            if (member == null) {
                if (root.get_node_type () != Json.NodeType.ARRAY)
                    return -1;
                return (int) root.get_array ().get_length ();
            }
            if (root.get_node_type () != Json.NodeType.OBJECT)
                return -1;
            var obj = root.get_object ();
            if (!obj.has_member (member))
                return -1;
            unowned Json.Node? child = obj.get_member (member);
            if (child == null || child.get_node_type () != Json.NodeType.ARRAY)
                return -1;
            return (int) child.get_array ().get_length ();
        }

        /** Return true when member exists on the root JSON object and has a JSON null value. */
        public bool json_is_null (string member) {
            var obj = json_root_object ();
            if (obj == null || !obj.has_member (member))
                return false;
            unowned Json.Node? node = obj.get_member (member);
            return node != null && node.get_node_type () == Json.NodeType.NULL;
        }

        /** Read a string from a root JSON array (element at index, or object[member] when member != null). */
        public string? json_array_string (int index, string? member = null) {
            var root = parse_json_root ();
            unowned Json.Node? node = lookup_array_member (root, index, member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE)
                return null;
            return node.get_value_type () == typeof (string) ? node.get_string () : null;
        }

        /** Read an integer from a root JSON array (element at index, or object[member] when member != null). */
        public int64? json_array_int (int index, string? member = null) {
            var root = parse_json_root ();
            unowned Json.Node? node = lookup_array_member (root, index, member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE)
                return null;
            var value_type = node.get_value_type ();
            if (value_type == typeof (int64) || value_type == typeof (int))
                return node.get_int ();
            return null;
        }

        /** Read a boolean from a root JSON array (element at index, or object[member] when member != null). */
        public bool? json_array_bool (int index, string? member = null) {
            var root = parse_json_root ();
            unowned Json.Node? node = lookup_array_member (root, index, member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE)
                return null;
            if (node.get_value_type () == typeof (bool))
                return node.get_boolean ();
            return null;
        }

        private static unowned Json.Node? lookup_array_member (Json.Node? root, int index, string? member) {
            if (index < 0 || root == null || root.get_node_type () != Json.NodeType.ARRAY)
                return null;
            var array = root.get_array ();
            if ((uint) index >= array.get_length ())
                return null;
            unowned Json.Node? elem = array.get_element ((uint) index);
            if (member == null)
                return elem;
            if (elem == null || elem.get_node_type () != Json.NodeType.OBJECT)
                return null;
            var obj = elem.get_object ();
            if (!obj.has_member (member))
                return null;
            return obj.get_member (member);
        }

        private Json.Node? parse_json_root () {
            string text = body;
            if (text == "")
                return null;
            var parser = new Json.Parser ();
            try {
                if (!parser.load_from_data (text, (ssize_t) text.length))
                    return null;
                return parser.get_root ();
            } catch (Error error) {
                return null;
            }
        }

        private Json.Object? json_root_object () {
            var root = parse_json_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return null;
            return root.get_object ();
        }
    }

    /**
     * File attachment part for multipart/form-data test uploads.
     */
    public class TestMultipartFile : Object {
        public string field_name { get; private set; }
        public string filename { get; private set; }
        public string content_type { get; private set; }
        public Bytes data { get; private set; }

        public TestMultipartFile (string field_name, string filename, string content_type, Bytes data) {
            this.field_name = field_name;
            this.filename = filename;
            this.content_type = content_type;
            this.data = data;
        }

        public TestMultipartFile.from_string (string field_name, string filename,
                                              string content_type, string text) {
            this (field_name, filename, content_type, new Bytes (text.data));
        }
    }

    /**
     * Lightweight synchronous-style WebSocket client for ValaReborn tests.
     * Drives the thread-default GLib.MainContext so it works seamlessly with both
     * in-process TestServer instances (interactive circuits, ChannelGroup) and external servers.
     */
    public class TestWebSocket : Object {
        public bool closed { get; private set; }
        public uint timeout_seconds { get; set; default = 10; }

        private Soup.WebsocketConnection connection;
        private Soup.Session? owner_session;
        private GenericArray<string> incoming = new GenericArray<string> ();
        private Error? pending_error = null;

        internal TestWebSocket (Soup.WebsocketConnection connection, uint timeout_seconds,
                                Soup.Session? owner_session = null) {
            this.connection = connection;
            this.owner_session = owner_session;
            this.timeout_seconds = timeout_seconds;
            this.connection.message.connect ((type, message) => {
                if (type != Soup.WebsocketDataType.TEXT)
                    return;
                unowned uint8[] data = message.get_data ();
                var copy = new uint8[data.length + 1];
                if (data.length > 0)
                    Memory.copy (copy, data, data.length);
                copy[data.length] = 0;
                incoming.add ((string) copy);
            });
            this.connection.error.connect (err => {
                pending_error = err;
            });
            this.connection.closed.connect (() => {
                closed = true;
            });
        }

        public void send_text (string text) throws Error {
            if (closed || connection.get_state () != Soup.WebsocketState.OPEN)
                throw new TestError.WEBSOCKET_CLOSED ("La connexion WebSocket est fermée");
            connection.send_text (text);
            var context = MainContext.ref_thread_default ();
            for (int i = 0; i < 8 && context.pending (); i++)
                context.iteration (false);
        }

        public string receive_text (uint timeout_override = 0) throws Error {
            uint limit = timeout_override > 0 ? timeout_override : timeout_seconds;
            if (incoming.length > 0) {
                string first = incoming[0];
                incoming.remove_index (0);
                return first;
            }
            if (pending_error != null) {
                var err = pending_error;
                pending_error = null;
                throw err;
            }
            if (closed)
                throw new TestError.WEBSOCKET_CLOSED ("La connexion WebSocket a été fermée avant la réception d’un message");

            var context = MainContext.ref_thread_default ();
            bool timed_out = false;
            uint timeout_id = 0;
            if (limit > 0) {
                var timeout_source = new TimeoutSource.seconds (limit);
                timeout_source.set_callback (() => {
                    timed_out = true;
                    return Source.REMOVE;
                });
                timeout_id = timeout_source.attach (context);
            }

            while (incoming.length == 0 && !closed && pending_error == null && !timed_out)
                context.iteration (true);

            if (timeout_id != 0) {
                unowned Source? src = context.find_source_by_id (timeout_id);
                if (src != null)
                    src.destroy ();
            }

            if (incoming.length > 0) {
                string first = incoming[0];
                incoming.remove_index (0);
                return first;
            }
            if (pending_error != null) {
                var err = pending_error;
                pending_error = null;
                throw err;
            }
            if (timed_out)
                throw new TestError.TIMEOUT ("Délai WebSocket dépassé (%u s)".printf (limit));
            throw new TestError.WEBSOCKET_CLOSED ("La connexion WebSocket a été fermée avant la réception d’un message");
        }

        public void close (uint16 code = 1000, string? reason = null) {
            if (!closed && connection.get_state () == Soup.WebsocketState.OPEN)
                connection.close (code, reason);
            var context = MainContext.ref_thread_default ();
            int64 deadline = get_monotonic_time () + 200 * 1000;
            while (!closed && get_monotonic_time () < deadline) {
                if (!context.iteration (false))
                    Thread.usleep (1000);
            }
            closed = true;
            if (owner_session != null) {
                owner_session.abort ();
                owner_session = null;
            }
            for (int i = 0; i < 32 && context.pending (); i++)
                context.iteration (false);
        }

        ~TestWebSocket () {
            if (!closed && connection != null && connection.get_state () == Soup.WebsocketState.OPEN)
                connection.close (1000, null);
            if (owner_session != null) {
                owner_session.abort ();
                owner_session = null;
            }
        }
    }

    /**
     * In-process HTTP test client for ValaReborn applications.
     * Drives the thread-default GLib.MainContext cleanly so requests never deadlock
     * a Soup.Server running on the same thread (including async DatabaseExecutor handlers).
     */
    public class TestClient : Object {
        public string base_url { get; private set; }
        public bool follow_redirects { get; set; default = false; }
        public uint timeout_seconds { get; set; default = 10; }
        public bool send_origin_header { get; set; default = true; }

        private Soup.Session session;
        private Soup.CookieJar cookie_jar;
        private HashTable<string, string> default_headers =
            new HashTable<string, string> (str_hash, str_equal);

        public TestClient (string base_url) {
            this.base_url = base_url.has_suffix ("/")
                ? base_url.substring (0, base_url.length - 1) : base_url;
            session = new Soup.Session ();
            cookie_jar = new Soup.CookieJar ();
            session.add_feature (cookie_jar);
        }

        public TestClient.for_server (TestServer server) {
            this (server.url);
        }

        public void set_header (string name, string value) {
            default_headers.insert (name, value);
        }

        public void remove_header (string name) {
            default_headers.remove (name);
        }

        public void set_bearer_token (string token) {
            set_header ("Authorization", "Bearer " + token);
        }

        public void clear_headers () {
            default_headers.remove_all ();
        }

        public void set_cookie (string name, string value, string path = "/") {
            string host = "127.0.0.1";
            try {
                var uri = Uri.parse (base_url, UriFlags.NONE);
                if (uri.get_host () != null && uri.get_host () != "")
                    host = uri.get_host ();
            } catch (UriError error) {
            }
            var cookie = new Soup.Cookie (name, value, host, path, -1);
            cookie_jar.add_cookie ((owned) cookie);
        }

        public string? get_cookie (string name) {
            var cookies = cookie_jar.all_cookies ();
            string? found = null;
            foreach (unowned Soup.Cookie cookie in cookies) {
                if (cookie.get_name () == name) {
                    found = cookie.get_value ();
                    break;
                }
            }
            return found;
        }

        public void clear_cookies () {
            var cookies = cookie_jar.all_cookies ();
            foreach (unowned Soup.Cookie cookie in cookies)
                cookie_jar.delete_cookie (cookie);
        }

        /** Encode alternating {"key", "value", ...} pairs as application/x-www-form-urlencoded. */
        public static string encode_form (string[] fields) throws TestError {
            if (fields.length % 2 != 0)
                throw new TestError.INVALID_ARGUMENT ("Les champs de formulaire doivent être fournis par paires clé/valeur");
            var encoded = new StringBuilder ();
            for (int i = 0; i < fields.length; i += 2) {
                if (i > 0)
                    encoded.append_c ('&');
                encoded.append (Uri.escape_string (fields[i], null, false));
                encoded.append_c ('=');
                encoded.append (Uri.escape_string (fields[i + 1], null, false));
            }
            return encoded.str;
        }

        public TestResponse request (string method, string path, string? content_type = null,
                                     Bytes? body = null, string[] headers = {}) throws Error {
            if (headers.length % 2 != 0)
                throw new TestError.INVALID_ARGUMENT ("Les en-têtes doivent être fournis par paires nom/valeur");
            string full_url = path.has_prefix ("http://") || path.has_prefix ("https://")
                ? path : base_url + (path.has_prefix ("/") ? path : "/" + path);

            var message = new Soup.Message (method, full_url);
            if (!follow_redirects)
                message.add_flags (Soup.MessageFlags.NO_REDIRECT);

            var req_headers = message.get_request_headers ();
            if (send_origin_header && is_state_changing (method))
                req_headers.replace ("Origin", base_url);

            default_headers.foreach ((k, v) => {
                req_headers.replace (k, v);
            });
            for (int i = 0; i < headers.length; i += 2)
                req_headers.replace (headers[i], headers[i + 1]);

            if (body != null)
                message.set_request_body_from_bytes (content_type ?? "application/octet-stream", body);
            else if (content_type != null)
                message.set_request_body_from_bytes (content_type, new Bytes ({}));

            session.timeout = timeout_seconds;
            var context = MainContext.ref_thread_default ();
            var cancellable = new Cancellable ();
            bool done = false;
            bool timed_out = false;
            Bytes? response_bytes = null;
            Error? failure = null;

            uint timeout_id = 0;
            if (timeout_seconds > 0) {
                var timeout_source = new TimeoutSource.seconds (timeout_seconds);
                timeout_source.set_callback (() => {
                    timed_out = true;
                    cancellable.cancel ();
                    return Source.REMOVE;
                });
                timeout_id = timeout_source.attach (context);
            }

            session.send_and_read_async.begin (message, Priority.DEFAULT, cancellable, (obj, res) => {
                try {
                    response_bytes = session.send_and_read_async.end (res);
                } catch (Error error) {
                    failure = error;
                }
                done = true;
                context.wakeup ();
            });

            while (!done)
                context.iteration (true);

            if (timeout_id != 0) {
                unowned Source? src = context.find_source_by_id (timeout_id);
                if (src != null)
                    src.destroy ();
            }

            if (timed_out)
                throw new TestError.TIMEOUT ("Délai dépassé (%u s) pour %s %s".printf (timeout_seconds, method, path));
            if (failure != null)
                throw failure;

            return new TestResponse (
                message.get_status (),
                message.get_reason_phrase (),
                message.get_response_headers (),
                response_bytes ?? new Bytes ({})
            );
        }

        public new TestResponse get (string path, string[] headers = {}) throws Error {
            return request ("GET", path, null, null, headers);
        }

        public TestResponse head (string path, string[] headers = {}) throws Error {
            return request ("HEAD", path, null, null, headers);
        }

        public TestResponse delete (string path, string[] headers = {}) throws Error {
            return request ("DELETE", path, null, null, headers);
        }

        public TestResponse post_raw (string path, string content_type, Bytes body,
                                      string[] headers = {}) throws Error {
            return request ("POST", path, content_type, body, headers);
        }

        public TestResponse post_text (string path, string body,
                                       string content_type = "text/plain; charset=utf-8",
                                       string[] headers = {}) throws Error {
            return request ("POST", path, content_type, new Bytes (body.data), headers);
        }

        public TestResponse post_json (string path, string json_body,
                                       string[] headers = {}) throws Error {
            return request ("POST", path, "application/json; charset=utf-8",
                new Bytes (json_body.data), headers);
        }

        public TestResponse post_form (string path, string[] fields,
                                       string[] headers = {}) throws Error {
            string encoded = encode_form (fields);
            return request ("POST", path, "application/x-www-form-urlencoded",
                new Bytes (encoded.data), headers);
        }

        public TestResponse put_json (string path, string json_body,
                                      string[] headers = {}) throws Error {
            return request ("PUT", path, "application/json; charset=utf-8",
                new Bytes (json_body.data), headers);
        }

        public TestResponse patch_json (string path, string json_body,
                                        string[] headers = {}) throws Error {
            return request ("PATCH", path, "application/json; charset=utf-8",
                new Bytes (json_body.data), headers);
        }

        /** Encode alternating {"key", "value", ...} pairs and file parts as multipart/form-data. */
        public static Bytes build_multipart (string[] fields, TestMultipartFile[] files,
                                             string boundary, out string content_type) throws TestError {
            if (fields.length % 2 != 0)
                throw new TestError.INVALID_ARGUMENT ("Les champs de formulaire doivent être fournis par paires clé/valeur");
            if (boundary.strip () == "")
                throw new TestError.INVALID_ARGUMENT ("La frontière multipart ne peut pas être vide");
            var buffer = new ByteArray ();
            for (int i = 0; i < fields.length; i += 2) {
                string part = "--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n%s\r\n"
                    .printf (boundary, escape_multipart_param (fields[i]), fields[i + 1]);
                buffer.append (part.data);
            }
            foreach (unowned TestMultipartFile file in files) {
                string header = ("--%s\r\nContent-Disposition: form-data; name=\"%s\"; filename=\"%s\"\r\n"
                    + "Content-Type: %s\r\n\r\n")
                    .printf (boundary, escape_multipart_param (file.field_name),
                             escape_multipart_param (file.filename), file.content_type);
                buffer.append (header.data);
                unowned uint8[] raw = file.data.get_data ();
                if (raw.length > 0)
                    buffer.append (raw);
                buffer.append ("\r\n".data);
            }
            string closing = "--%s--\r\n".printf (boundary);
            buffer.append (closing.data);
            content_type = "multipart/form-data; boundary=" + boundary;
            return ByteArray.free_to_bytes ((owned) buffer);
        }

        public TestResponse post_multipart (string path, string[] fields = {},
                                            TestMultipartFile[] files = {},
                                            string[] headers = {}) throws Error {
            string boundary = "----ValaRebornTestBoundary" + Uuid.string_random ().replace ("-", "").substring (0, 12);
            string content_type;
            var body = build_multipart (fields, files, boundary, out content_type);
            return request ("POST", path, content_type, body, headers);
        }

        public TestWebSocket connect_websocket (string path, string[] headers = {}) throws Error {
            if (headers.length % 2 != 0)
                throw new TestError.INVALID_ARGUMENT ("Les en-têtes doivent être fournis par paires nom/valeur");
            string http_url;
            string full_url;
            if (path.has_prefix ("ws://")) {
                full_url = path;
                http_url = "http://" + path.substring (5);
            } else if (path.has_prefix ("wss://")) {
                full_url = path;
                http_url = "https://" + path.substring (6);
            } else {
                http_url = path.has_prefix ("http://") || path.has_prefix ("https://")
                    ? path : base_url + (path.has_prefix ("/") ? path : "/" + path);
                full_url = http_to_ws_url (http_url);
            }

            var message = new Soup.Message ("GET", full_url);
            var req_headers = message.get_request_headers ();
            try {
                var cookie_uri = Uri.parse (http_url, UriFlags.NONE);
                string? cookies = cookie_jar.get_cookies (cookie_uri, true);
                if (cookies != null && cookies != "")
                    req_headers.replace ("Cookie", cookies);
            } catch (UriError error) {
            }
            string? origin = send_origin_header ? base_url : null;
            default_headers.foreach ((k, v) => {
                if (k.ascii_casecmp ("Origin") == 0)
                    origin = v;
                else
                    req_headers.replace (k, v);
            });
            for (int i = 0; i < headers.length; i += 2) {
                if (headers[i].ascii_casecmp ("Origin") == 0)
                    origin = headers[i + 1];
                else
                    req_headers.replace (headers[i], headers[i + 1]);
            }

            var context = MainContext.ref_thread_default ();
            for (int i = 0; i < 32 && context.pending (); i++)
                context.iteration (false);

            var ws_session = new Soup.Session ();
            ws_session.timeout = timeout_seconds;
            var cancellable = new Cancellable ();
            bool done = false;
            bool timed_out = false;
            Soup.WebsocketConnection? conn = null;
            Error? failure = null;

            uint timeout_id = 0;
            if (timeout_seconds > 0) {
                var timeout_source = new TimeoutSource.seconds (timeout_seconds);
                timeout_source.set_callback (() => {
                    timed_out = true;
                    cancellable.cancel ();
                    return Source.REMOVE;
                });
                timeout_id = timeout_source.attach (context);
            }

            ws_session.websocket_connect_async.begin (message, origin, null, Priority.DEFAULT, cancellable, (obj, res) => {
                try {
                    conn = ws_session.websocket_connect_async.end (res);
                } catch (Error error) {
                    failure = error;
                }
                done = true;
                context.wakeup ();
            });

            while (!done)
                context.iteration (true);

            if (timeout_id != 0) {
                unowned Source? src = context.find_source_by_id (timeout_id);
                if (src != null)
                    src.destroy ();
            }

            if (timed_out) {
                ws_session.abort ();
                for (int i = 0; i < 32 && context.pending (); i++)
                    context.iteration (false);
                throw new TestError.TIMEOUT ("Délai WebSocket dépassé (%u s) pour %s".printf (timeout_seconds, path));
            }
            if (failure != null) {
                uint status = message.get_status ();
                string reason = message.get_reason_phrase () ?? "";
                string status_detail = reason != ""
                    ? "HTTP %u %s".printf (status, reason)
                    : "HTTP %u".printf (status);
                ws_session.abort ();
                for (int i = 0; i < 32 && context.pending (); i++)
                    context.iteration (false);
                throw new IOError.FAILED ("%s (%s)".printf (failure.message, status_detail));
            }
            return new TestWebSocket (conn, timeout_seconds, ws_session);
        }

        private static string escape_multipart_param (string raw) {
            return raw.replace ("\"", "%22").replace ("\r", "").replace ("\n", "");
        }

        private static string http_to_ws_url (string url) {
            if (url.has_prefix ("https://"))
                return "wss://" + url.substring (8);
            if (url.has_prefix ("http://"))
                return "ws://" + url.substring (7);
            return url;
        }

        private static bool is_state_changing (string method) {
            return method != "GET" && method != "HEAD" && method != "OPTIONS";
        }
    }

    /**
     * Manages an Application listening on 127.0.0.1 with an ephemeral port for tests.
     */
    public class TestServer : Object {
        public ValaReborn.Application app { get; private set; }
        public uint port { get; private set; }
        public string url { get; private set; }
        public bool running { get; private set; }

        public TestServer (ValaReborn.Application app, string? public_origin = null) throws Error {
            this.app = app;
            this.port = app.listen_ephemeral (public_origin);
            this.url = app.local_url ?? "http://127.0.0.1:%u".printf (this.port);
            this.running = true;
        }

        public TestClient client () {
            return new TestClient (url);
        }

        public void stop () {
            if (!running)
                return;
            running = false;
            app.stop ();
            // Drain any pending disconnect/close callbacks on the current context.
            var context = MainContext.ref_thread_default ();
            for (int i = 0; i < 16 && context.pending (); i++)
                context.iteration (false);
        }

        ~TestServer () {
            stop ();
        }
    }

    /**
     * Isolated temporary SQLite database that removes its files and temp directory on cleanup.
     */
    public class TempSqliteDatabase : Object {
        public Database database { get; private set; }
        public string path { get; private set; }
        public string directory { get; private set; }
        private bool cleaned;

        public TempSqliteDatabase (string prefix = "vr-test-db") throws Error {
            directory = DirUtils.make_tmp (prefix + "-XXXXXX");
            path = Path.build_filename (directory, "test.sqlite");
            database = new Database.sqlite (path);
        }

        public void migrate (Migration[] changes) throws DatabaseError {
            database.migrate (changes);
        }

        public void cleanup () {
            if (cleaned)
                return;
            cleaned = true;
            database = null;
            if (path != null) {
                string[] suffixes = { "", "-wal", "-shm", "-journal" };
                foreach (string suffix in suffixes) {
                    string candidate = path + suffix;
                    if (FileUtils.test (candidate, FileTest.EXISTS))
                        FileUtils.unlink (candidate);
                }
            }
            if (directory != null && FileUtils.test (directory, FileTest.IS_DIR))
                DirUtils.remove (directory);
        }

        ~TempSqliteDatabase () {
            cleanup ();
        }
    }

    /**
     * Safe PostgreSQL test database fixture backed by an isolated per-test schema.
     * Refuses remote or non-test database names unless explicitly allowed, and drops only
     * its own generated schema on cleanup so production tables can never be touched.
     */
    public class TestPostgresDatabase : Object {
        public Database database { get; private set; }
        public string schema_name { get; private set; }
        public string connection_string { get; private set; }
        private string base_dsn;
        private bool cleaned;

        public static bool is_configured (string env_var = "VR_TEST_POSTGRES") {
            string? dsn = Environment.get_variable (env_var);
            return dsn != null && dsn.strip () != "";
        }

        public static TestPostgresDatabase? from_environment (string env_var = "VR_TEST_POSTGRES",
                                                              bool allow_remote = false) throws Error {
            string? dsn = Environment.get_variable (env_var);
            if (dsn == null || dsn.strip () == "")
                return null;
            return new TestPostgresDatabase (dsn.strip (), allow_remote);
        }

        public TestPostgresDatabase (string dsn, bool allow_remote = false) throws Error {
            validate_safe_dsn (dsn, allow_remote);
            base_dsn = dsn;
            schema_name = "vr_test_" + Uuid.string_random ().replace ("-", "").substring (0, 16);
            var admin_conn = new Database.postgres (base_dsn);
            admin_conn.query ("CREATE SCHEMA \"" + schema_name + "\"");
            connection_string = append_search_path (base_dsn, schema_name);
            database = new Database.postgres (connection_string);
        }

        public void migrate (Migration[] changes) throws DatabaseError {
            database.migrate (changes);
        }

        public void cleanup () {
            if (cleaned)
                return;
            cleaned = true;
            database = null;
            if (base_dsn == null || schema_name == null)
                return;
            try {
                var admin_conn = new Database.postgres (base_dsn);
                admin_conn.query ("DROP SCHEMA IF EXISTS \"" + schema_name + "\" CASCADE");
            } catch (DatabaseError error) {
                warning ("Nettoyage du schéma de test PostgreSQL %s : %s", schema_name, error.message);
            }
        }

        ~TestPostgresDatabase () {
            cleanup ();
        }

        internal static void validate_safe_dsn (string dsn, bool allow_remote) throws TestError {
            if (dsn.strip () == "")
                throw new TestError.INVALID_ARGUMENT ("Chaîne de connexion PostgreSQL vide");

            string? host = null;
            string? dbname = null;
            if (dsn.has_prefix ("postgresql://") || dsn.has_prefix ("postgres://")) {
                try {
                    var uri = Uri.parse (dsn, UriFlags.NONE);
                    host = uri.get_host ();
                    string path = uri.get_path ();
                    if (path.has_prefix ("/"))
                        dbname = path.substring (1);
                    string? query = uri.get_query ();
                    if (query != null && query != "") {
                        var params = Uri.parse_params (query, -1, "&", UriParamsFlags.NONE);
                        if (params.contains ("host"))
                            host = params.lookup ("host");
                        if (params.contains ("dbname"))
                            dbname = params.lookup ("dbname");
                    }
                } catch (UriError error) {
                    throw new TestError.INVALID_ARGUMENT ("URI PostgreSQL invalide : " + error.message);
                }
            } else {
                foreach (string token in dsn.split (" ")) {
                    if (token.has_prefix ("host="))
                        host = token.substring (5).replace ("'", "");
                    else if (token.has_prefix ("dbname="))
                        dbname = token.substring (7).replace ("'", "");
                }
            }

            if (!allow_remote && host != null && host != ""
                && host != "localhost" && host != "127.0.0.1" && host != "::1"
                && !host.has_prefix ("/")) {
                throw new TestError.UNSAFE_DATABASE (
                    "Refus de connexion PostgreSQL distante en test (%s). Définissez allow_remote=true si souhaité."
                    .printf (host)
                );
            }

            bool allow_unsafe = Environment.get_variable ("VR_ALLOW_UNSAFE_TEST_DB") == "1";
            if (!allow_unsafe && dbname != null && dbname != "") {
                string lower = dbname.ascii_down ();
                bool looks_safe = lower == "postgres"
                    || ("test" in lower) || ("tmp" in lower) || ("bench" in lower)
                    || ("ci" in lower) || ("dev" in lower) || ("local" in lower)
                    || ("core" in lower) || ("hardening" in lower) || ("admin" in lower)
                    || ("accounts" in lower) || ("pilot" in lower) || ("authz" in lower)
                    || ("jobs" in lower) || ("observability" in lower);
                if (!looks_safe) {
                    throw new TestError.UNSAFE_DATABASE (
                        ("Refus de cible PostgreSQL potentiellement de production (dbname=%s). " +
                         "Utilisez une base contenant 'test' ou définissez VR_ALLOW_UNSAFE_TEST_DB=1.")
                        .printf (dbname)
                    );
                }
            }
        }

        private static string append_search_path (string dsn, string schema) {
            if (dsn.has_prefix ("postgresql://") || dsn.has_prefix ("postgres://")) {
                string sep = ("?" in dsn) ? "&" : "?";
                return dsn + sep + "options=-csearch_path%3D" + schema;
            }
            return dsn + " options='-csearch_path=" + schema + "'";
        }
    }
}
