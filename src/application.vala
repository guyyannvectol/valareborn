namespace ValaReborn {
    public delegate Mount PageFactory ();
    public delegate string DocumentHead (string title);

    [CCode (cheader_filename = "valareborn-runtime.h", cname = "valareborn_runtime_get_resource")]
    private extern unowned Resource runtime_resource ();

    internal class Page : Object {
        public string title;
        public RenderMode? mode;
        public bool exportable;
        public PageFactory factory;

        public Page (string title, owned PageFactory factory, RenderMode? mode, bool exportable) {
            this.title = title;
            this.mode = mode;
            this.exportable = exportable;
            this.factory = (owned) factory;
        }
    }

    public class Application : Object {
        private const uint MAX_CIRCUITS = 256;
        private const string RUNTIME = "/_vr/runtime.js";
        private const string STYLE = "/_vr/style.css";
        private const string SOCKET = "/_vr/socket";
        private const uint MAX_EVENT_PAYLOAD = 4096;
        private HashTable<string, Page> pages = new HashTable<string, Page> (str_hash, str_equal);
        private HttpRouter router = new HttpRouter ();
        private HashTable<string, Asset> assets = new HashTable<string, Asset> (str_hash, str_equal);
        private HashTable<string, RenderedPage> pending =
            new HashTable<string, RenderedPage> (str_hash, str_equal);
        private GenericSet<Soup.WebsocketConnection> active_circuits =
            new GenericSet<Soup.WebsocketConnection> (direct_hash, direct_equal);
        private Soup.Server server;
        private string? origin;
        private string ticket_prefix = "";
        private DocumentHead? document_head;
        private CircuitStore? circuit_store;
        private HashTable<string, PrivatePage> private_pages = new HashTable<string, PrivatePage> (str_hash, str_equal);
        private uint circuit_creations;
        private GenericSet<string> resumable_pages = new GenericSet<string> (str_hash, str_equal);
        private HttpMetrics http_metrics = new HttpMetrics ();
        private uint listening_port = 0;

        public RenderMode render_mode { get; set; default = RenderMode.STATIC; }
        public bool enhanced_navigation { get; set; default = true; }
        public bool pwa { get; set; }
        public string? development_revision { get; set; }
        public bool document_main_landmark { get; set; default = true; }
        public string default_language { get; set; default = "fr"; }
        public StructuredLogger? logger { get; set; }
        public SecurityHeaders? security_headers { get; set; }
        public TrustedProxies? trusted_proxies { get; set; }
        public bool accept_incoming_request_id { get; set; default = true; }
        public uint bound_port { get { return listening_port; } }
        public string? local_url {
            owned get {
                return listening_port == 0 ? null : "http://127.0.0.1:%u".printf (listening_port);
            }
        }

        private class RequestTiming : Object {
            public int64 started_at;
            public RequestTiming (int64 started_at) { this.started_at = started_at; }
        }

        private class EventCounter : Object {
            public uint64 sequence;
        }

        /** Enable structured logging and correlation id handling for this application. */
        public void enable_observability (StructuredLogger? logger = null,
                                          bool accept_incoming_request_id = true) {
            this.logger = logger;
            this.accept_incoming_request_id = accept_incoming_request_id;
        }

        /** Provide trusted additional head markup, for both served and exported pages. */
        public void set_document_head (owned DocumentHead? head) {
            document_head = (owned) head;
        }

        public Application () {
            server = new Soup.Server ("server-header", "ValaReborn", null);
            server.request_read.connect (on_request_read);
            server.request_finished.connect (msg => on_request_done (msg, false));
            server.request_aborted.connect (msg => on_request_done (msg, true));
            server.add_handler (null, handle_request);
            server.add_early_handler (SOCKET, check_upgrade);
            server.add_websocket_handler (SOCKET, null, null, open_circuit);
            try {
                var resource = runtime_resource ();
                add_asset (RUNTIME, "text/javascript; charset=utf-8",
                    resource.lookup_data ("/valareborn-runtime/runtime.js", 0));
                add_asset (STYLE, "text/css; charset=utf-8",
                    resource.lookup_data ("/valareborn-runtime/style.css", 0));
            } catch (Error error) {
                GLib.error ("Ressources ValaReborn : %s", error.message);
            }
        }

        public void add_page (string path, string title, owned PageFactory factory,
                              RenderMode? mode = null, bool exportable = false) {
            return_if_fail (!router.has_exact (path));
            pages.insert (path, new Page (title, (owned) factory, mode, exportable));
            resumable_pages.remove (path);
        }

        /** Enable shared snapshots for public pages explicitly registered as resumable. */
        public void enable_circuit_recovery (RedisClient redis, string deployment, uint ttl_seconds = 1800)
                                             throws IOError {
            if (!Regex.match_simple ("^[a-zA-Z0-9_-]{1,80}\\z", deployment) || ttl_seconds == 0)
                throw new IOError.INVALID_ARGUMENT ("Configuration de reprise de circuit invalide");
            circuit_store = new CircuitStore (redis, deployment, ttl_seconds);
        }

        /**
         * Register a public, reproducible page. Its interactive components must serialize their
         * state and event handlers must not have external side effects.
         */
        public void add_resumable_page (string path, string title, owned PageFactory factory,
                                        RenderMode? mode = null) {
            return_if_fail (!router.has_exact (path) && !pages.contains (path) && !assets.contains (path) && path != SOCKET);
            add_page (path, title, (owned) factory, mode);
            resumable_pages.add (path);
        }

        public HttpRoute add_route (string pattern, string[] methods, owned HttpHandler handler) throws RouteError {
            if (pattern == SOCKET || pages.contains (pattern) || assets.contains (pattern))
                throw new RouteError.CONFLICT ("Chemin réservé ou déjà déclaré : " + pattern);
            return router.add (pattern, methods, (owned) handler);
        }

        public HttpRoute add_page_route (string pattern, string title, owned RoutedPageFactory factory,
                                         RenderMode? mode = null) throws RouteError {
            return add_route (pattern, { "GET", "HEAD" }, page_handler (this, title, (owned) factory, mode));
        }

        private static HttpHandler page_handler (Application app, string title,
                                                 owned RoutedPageFactory factory, RenderMode? mode) {
            // The application's router owns this handler. Avoid retaining the application in turn.
            unowned Application application = app;
            return request => {
                var root = factory (request);
                if (root == null)
                    not_found (request.message);
                else
                    application.respond_page (request.message, title, root, mode);
            };
        }

        public void add_handler (string path, owned Soup.ServerCallback handler) {
            server.add_handler (path, (owned) handler);
        }

        /**
         * Pause a request for one job. The worker must capture only detached, thread-safe inputs.
         * The connection belongs to the worker and must only be used within the callback.
         * The reply sets the response; this method manages pausing, resuming and overload.
         */
        public void run_database (Soup.ServerMessage message, DatabaseExecutor executor, Database database,
                                  owned DatabaseWork work, owned DatabaseReply reply) {
            run_database_with_rejection (message, executor, database, (owned) work, (owned) reply, null);
        }

        internal void run_database_with_rejection (Soup.ServerMessage message, DatabaseExecutor executor,
                                                  Database database, owned DatabaseWork work, owned DatabaseReply reply,
                                                  owned DatabaseRejectionPage? rejection_page) {
            return_if_fail (executor.context.is_owner ());
            var admission = new DatabaseRequest (server, message, executor, (owned) reply).start (database, (owned) work);
            if (admission == DatabaseAdmission.ACCEPTED)
                return;
            const int retry_after = 1;
            message.get_response_headers ().replace ("Retry-After", retry_after.to_string ());
            string? html = admission == DatabaseAdmission.FULL && rejection_page != null
                ? rejection_page (retry_after) : null;
            if (html != null)
                respond (message, 503, "text/html; charset=utf-8", html);
            else
                respond (message, 503, "text/plain; charset=utf-8", "Serveur occupé");
        }

        public void add_channel (string path, ChannelGroup group) {
            return_if_fail (path != SOCKET);
            add_websocket (path, (server, message, request_path, connection) => group.attach (connection));
            group.start ();
        }

        /** Register a WebSocket endpoint restricted to the application's origin. */
        public void add_websocket (string path, owned Soup.ServerWebsocketCallback handler) {
            return_if_fail (path != SOCKET);
            server.add_early_handler (path, (server, message, request_path, query) => {
                if (request_path != path)
                    message.set_status (404, null);
                else if (!same_origin (message))
                    message.set_status (403, null);
            });
            server.add_handler (path, (server, message, request_path, query) => {});
            server.add_websocket_handler (path, null, null, (owned) handler);
        }

        public void add_asset (string path, string content_type, Bytes bytes) {
            // Asset paths are also relative filenames when exporting.
            return_if_fail (Regex.match_simple ("^/[a-zA-Z0-9_/-]+(?:\\.[a-zA-Z0-9_.-]+)?\\z", path)
                && !path.contains ("//") && !path.has_suffix ("/"));
            return_if_fail (!router.has_exact (path));
            assets.insert (path, new Asset (bytes, content_type));
        }

        /** Set an optional, unique routing identifier for new circuit tickets. */
        public void set_circuit_instance (string? instance) throws IOError {
            if (instance == null || instance == "") {
                ticket_prefix = "";
                return;
            }
            if (!Regex.match_simple ("^[a-z0-9][a-z0-9_-]{0,31}\\z", instance))
                throw new IOError.INVALID_ARGUMENT ("Identifiant d’instance de rendu invalide");
            ticket_prefix = instance + ".";
        }

        public void listen (uint port, bool public_bind = false, string? public_origin = null) throws Error {
            origin = public_origin == "" ? null : public_origin;
            if (public_bind)
                server.listen_all (port, 0);
            else
                server.listen_local (port, 0);
            listening_port = resolve_bound_port (port);
        }

        /**
         * Bind exclusively on 127.0.0.1 with an OS-assigned ephemeral port and return the bound port.
         * Ideal for isolated in-process tests without port conflicts.
         */
        public uint listen_ephemeral (string? public_origin = null) throws Error {
            origin = public_origin == "" ? null : public_origin;
            var address = new InetSocketAddress.from_string ("127.0.0.1", 0);
            server.listen (address, 0);
            listening_port = resolve_bound_port (0);
            if (listening_port == 0)
                throw new IOError.FAILED ("Impossible de déterminer le port éphémère attribué");
            return listening_port;
        }

        /** Stop listening and release active circuits and pending tickets. Safe to call repeatedly. */
        public void stop () {
            server.disconnect ();
            listening_port = 0;
            pending.foreach_remove ((key, page) => {
                page.dispose_page ();
                return true;
            });
            var sockets = new GenericArray<Soup.WebsocketConnection> ();
            active_circuits.foreach (socket => sockets.add (socket));
            for (uint i = 0; i < sockets.length; i++) {
                var socket = sockets[i];
                if (socket.get_state () == Soup.WebsocketState.OPEN)
                    socket.close (Soup.WebsocketCloseCode.GOING_AWAY, "Serveur arrêté");
            }
            active_circuits.remove_all ();
        }

        private uint resolve_bound_port (uint requested) {
            var uris = server.get_uris ();
            foreach (unowned Uri uri in uris) {
                int p = uri.get_port ();
                if (p > 0)
                    return (uint) p;
            }
            return requested;
        }

        public void export_static (string directory) throws Error {
            var files = new HashTable<string, Bytes> (str_hash, str_equal);
            foreach (unowned string path in pages.get_keys ()) {
                var route = pages.lookup (path);
                if (!route.exportable)
                    continue;
                if (!Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)*\\z", path))
                    throw new IOError.INVALID_ARGUMENT ("Les routes exportées doivent finir par / : " + path);
                var page = render_page (route.factory (), route.mode, true);
                string html = document (route.title, route.mode, page, null, true, default_language);
                files.insert (path + "index.html", new Bytes (html.data));
            }
            foreach (unowned string path in assets.get_keys ()) {
                if (files.contains (path))
                    throw new IOError.EXISTS ("Un asset et une page occupent le même chemin : " + path);
                files.insert (path, assets.lookup (path).bytes);
            }
            foreach (unowned string path in files.get_keys ()) {
                string target = Path.build_filename (directory, path.substring (1));
                string parent = Path.get_dirname (target);
                if (DirUtils.create_with_parents (parent, 0755) != 0)
                    throw new IOError.FAILED ("Impossible de créer " + parent);
                FileUtils.set_data (target, files.lookup (path).get_data ());
            }
        }

        public static void respond (Soup.ServerMessage message, uint status, string type, string body) {
            message.set_response (type, Soup.MemoryUse.COPY, body.data);
            message.set_status (status, null);
        }

        public static void respond_bytes (Soup.ServerMessage message, uint status, string type, Bytes body) {
            message.set_response (type, Soup.MemoryUse.COPY, body.get_data ());
            message.set_status (status, null);
        }

        private RenderedPage render_page (Mount root, RenderMode? mode, bool exporting) throws RenderError {
            return new Renderer (assets, exporting, !exporting && development_revision != null)
                .render (root, mode ?? render_mode);
        }

        private string document (string title, RenderMode? mode, RenderedPage page, string? ticket,
                                 bool exporting, string? language = null) {
            bool navigate = enhanced_navigation && !exporting && mode != RenderMode.STATIC;
            string lang = I18n.normalize_locale (language) ?? I18n.normalize_locale (default_language) ?? "fr";
            var html = new StringBuilder ("<!doctype html><html lang=\"" + lang + "\"><head>");
            html.append ("<meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">");
            html.append_printf ("<title>%s</title>", Markup.escape_text (title));
            string? revision = exporting || development_revision == null
                ? null : Markup.escape_text (development_revision);
            if (assets.contains (STYLE))
                html.append_printf ("<link rel=\"stylesheet\" href=\"%s%s\">", STYLE,
                    revision == null ? "" : "?dev=" + revision);
            if (pwa)
                html.append ("<link rel=\"manifest\" href=\"/manifest.webmanifest\">");
            if (revision != null) {
                html.append_printf ("<meta name=\"vr-dev\" content=\"%s\">", revision);
                html.append_printf ("<script type=\"module\" src=\"%s?dev=%s\"></script>", RUNTIME, revision);
            } else if (ticket != null || page.has_browser_components || navigate || pwa)
                html.append_printf ("<script type=\"module\" src=\"%s\"></script>", RUNTIME);
            if (document_head != null)
                html.append (document_head (title));
            var container = document_main_landmark ? "main" : "div";
            html.append_printf ("</head><body><%s id=\"vr-page\"", container);
            if (ticket != null)
                html.append_printf (" data-vr-ticket=\"%s\"", ticket);
            if (navigate)
                html.append (" data-vr-navigate");
            if (pwa)
                html.append (" data-vr-pwa");
            html.append_printf (">%s</%s></body></html>", page.html, container);
            return html.str;
        }

        private void on_request_read (Soup.ServerMessage message) {
            message.set_data<RequestTiming> ("vr-request-timing", new RequestTiming (get_monotonic_time ()));
            Observability.resolve_correlation_id (message, accept_incoming_request_id);
            if (security_headers != null)
                security_headers.apply (message);
        }

        private void on_request_done (Soup.ServerMessage message, bool aborted) {
            unowned RequestTiming? timing = message.get_data<RequestTiming> ("vr-request-timing");
            int64 elapsed = timing == null ? 0 : (get_monotonic_time () - timing.started_at);
            uint status = message.get_status ();
            string method = message.get_method () ?? "UNKNOWN";
            http_metrics.record (method, status, elapsed);
            if (logger != null) {
                string path = message.get_uri ()?.get_path () ?? "";
                string? cid = Observability.correlation_id_for (message);
                logger.log (aborted ? LogLevel.WARN : LogLevel.INFO, "http",
                    aborted ? "request_aborted" : "request_completed", {
                        "method", method,
                        "path", path,
                        "status", status.to_string (),
                        "duration_us", elapsed.to_string ()
                    }, cid);
            }
        }

        private static void not_found (Soup.ServerMessage message) {
            respond (message, 404, "text/plain; charset=utf-8", "Page introuvable");
        }

        private void handle_request (Soup.Server _, Soup.ServerMessage message, string path,
                                     HashTable<string, string>? query) {
            if (path == SOCKET)
                return; // Leave the upgrade to libsoup.
            string cid = Observability.resolve_correlation_id (message, accept_incoming_request_id);
            string? prev_cid = Observability.current_correlation_id ();
            Observability.set_current_correlation_id (cid);
            try {
                var asset = assets.lookup (path);
                var page = pages.lookup (path);
                if (asset == null && page == null) {
                    if (!router.dispatch (message, path))
                        not_found (message);
                    return;
                }
                if (message.get_method () != "GET" && message.get_method () != "HEAD") {
                    method_not_allowed (message, "GET, HEAD");
                    return;
                }
                if (asset != null)
                    serve_asset (message, asset, query);
                else if (circuit_store != null && message.get_method () == "GET" && resumable_pages.contains (path))
                    respond_resumable.begin (message, path, page, circuit_store);
                else
                    respond_page (message, page.title, page.factory (), page.mode);
            } finally {
                Observability.set_current_correlation_id (prev_cid);
            }
        }

        private void serve_asset (Soup.ServerMessage message, Asset asset, HashTable<string, string>? query) {
            if (development_revision != null) {
                message.get_response_headers ().replace ("Cache-Control", "no-store");
                var requested = query == null ? null : query.lookup ("dev");
                var version = query == null ? null : query.lookup ("v");
                if ((requested != null && requested != development_revision)
                    || (asset.content_type == "application/wasm" && version != null && version != asset.revision)) {
                    message.set_status (404, null);
                    return;
                }
            }
            message.get_response_headers ().replace ("X-Content-Type-Options", "nosniff");
            message.set_response (asset.content_type, Soup.MemoryUse.COPY, asset.bytes.get_data ());
            message.set_status (200, null);
        }

        /** Render an HTML response from an HTTP handler, including non-200 form responses. */
        public void respond_page (Soup.ServerMessage message, string title, Mount root,
                                  RenderMode? mode = null, uint status = 200, string? language = null) {
            message.get_response_headers ().replace ("Cache-Control", "no-store");
            try {
                var page = render_page (root, mode, false);
                string? ticket = null;
                if (page.server_components.size () > 0 && message.get_method () == "GET") {
                    prune_pending ();
                    if (pending.size () + active_circuits.length >= MAX_CIRCUITS) {
                        // Drop an unused ticket first, so abandoned page loads cannot fill the table.
                        if (pending.size () == 0) {
                            respond (message, 503, "text/plain; charset=utf-8", "Serveur occupé");
                            return;
                        }
                        evict_oldest_ticket ();
                    }
                    ticket = ticket_prefix + make_ticket ();
                    page.expires_at = get_monotonic_time () + 30 * TimeSpan.SECOND;
                    pending.insert (ticket, page);
                }
                respond (message, status, "text/html; charset=utf-8",
                    document (title, mode, page, ticket, false, language));
            } catch (Error error) {
                warning ("%s : %s", message.get_uri ().get_path (), error.message);
                respond (message, 500, "text/plain; charset=utf-8", "Impossible de rendre la page");
            }
        }

        /** Register a versioned tree rebuilt from SQL for verified public accounts. */
        public void add_private_circuit (string scope, Database db, DatabaseExecutor executor,
                                         owned PrivateLoader load) throws IOError {
            if (!Regex.match_simple ("^[a-zA-Z0-9_-]{1,80}\\z", scope) || private_pages.contains (scope))
                throw new IOError.INVALID_ARGUMENT ("Nom de circuit privé invalide ou déjà inscrit");
            private_pages.insert (scope, new PrivatePage (scope, db, executor, (owned) load));
        }

        /** Register a private circuit guarded on both connect and event dispatch by a shared AccessPolicy. */
        public void add_authorized_private_circuit (string scope, Database db, DatabaseExecutor executor,
                                                    AccessPolicy policy, string resource,
                                                    string view_action, string event_action,
                                                    owned PrivateLoader load) throws IOError {
            if (!Regex.match_simple ("^[a-zA-Z0-9_-]{1,80}\\z", scope) || private_pages.contains (scope)
                || resource == "" || view_action == "" || event_action == "")
                throw new IOError.INVALID_ARGUMENT ("Configuration de circuit privé autorisé invalide");
            private_pages.insert (scope, new PrivatePage (scope, db, executor, (owned) load,
                policy, resource, view_action, event_action));
        }

        /** Aggregate Prometheus text-format metrics for HTTP requests and active/pending circuits. */
        public string format_http_metrics () {
            var output = new StringBuilder ();
            http_metrics.append_metrics (output, active_circuits.length, pending.size ());
            return output.str;
        }

        /** Aggregate Prometheus text-format metrics for registered private circuits. */
        public string format_private_circuit_metrics () {
            var output = new StringBuilder ();
            var scopes = private_pages.get_keys ();
            scopes.sort (strcmp);
            var pages = new GenericArray<PrivatePage> ();
            foreach (unowned string scope in scopes)
                pages.add (private_pages.lookup (scope));
            PrivatePage.append_all_metrics (output, pages);
            return output.str;
        }

        /** Unified Prometheus text-format export combining HTTP, circuits, executor and JobQueue. */
        public string format_metrics (DatabaseExecutor? executor = null, JobQueue? queue = null,
                                      Database? db = null) throws DatabaseError {
            var registry = new MetricsRegistry (this);
            registry.set_executor (executor);
            registry.set_job_queue (queue, db);
            return registry.format_prometheus ();
        }

        /** Respond after authorizing the HTTP request. The server mounts must match the loader. */
        public void respond_private_page (Soup.ServerMessage message, string title, Mount root, string scope)
                                          throws Error {
            PublicAccountHttp.private_response (message);
            var token = PublicAccountHttp.session_token (message);
            var route = private_pages.lookup (scope);
            if (!valid_token (token) || route == null)
                throw new IOError.INVALID_ARGUMENT ("Circuit privé ou session absent");
            var page = PrivateReply.render (root);
            string html = document (title, RenderMode.STATIC, page,
                message.get_method () == "GET" ? route.ticket (token, make_ticket ()) : null, false);
            page.dispose_page ();
            respond (message, 200, "text/html; charset=utf-8", html);
        }

        private PrivatePage? private_route (string? ticket) {
            if (ticket == null || !Regex.match_simple ("^p\\.v1\\.[a-zA-Z0-9_-]{1,80}\\.[0-9a-f]{64}\\.[0-9a-f]{64}\\z", ticket))
                return null;
            return private_pages.lookup (ticket.split (".")[2]);
        }

        private static string make_ticket () throws Error {
            var file = File.new_for_path ("/dev/urandom").read ();
            uint8[] random = new uint8[32];
            size_t read;
            if (!file.read_all (random, out read) || read != random.length)
                throw new IOError.FAILED ("Impossible de créer un identifiant de circuit");
            return Checksum.compute_for_data (ChecksumType.SHA256, random);
        }

        private async void respond_resumable (Soup.ServerMessage message, string path, Page route,
                                              CircuitStore store) {
            message.get_response_headers ().replace ("Cache-Control", "no-store");
            if (circuit_creations >= MAX_CIRCUITS) {
                respond (message, 503, "text/plain; charset=utf-8", "Serveur occupé");
                return;
            }
            RenderedPage page;
            string ticket, snapshot;
            try {
                page = render_page (route.factory (), route.mode, false);
                if (page.server_components.size () == 0) {
                    respond (message, 200, "text/html; charset=utf-8", document (route.title, route.mode, page, null, false));
                    return;
                }
                ticket = "r.v1." + make_ticket ();
                snapshot = CircuitStore.snapshot (path, page);
            } catch (Error error) {
                warning ("%s : %s", path, error.message);
                respond (message, 500, "text/plain; charset=utf-8", "Impossible de préparer le circuit");
                return;
            }
            message.pause ();
            bool disconnected = false;
            ulong handler = message.disconnected.connect (() => { disconnected = true; });
            circuit_creations++;
            bool created = false;
            try {
                created = yield store.create (ticket, snapshot);
            } catch (Error error) {
                debug ("Création de circuit : %s", error.message);
            }
            circuit_creations--;
            message.disconnect (handler);
            if (disconnected)
                return;
            if (created)
                respond (message, 200, "text/html; charset=utf-8", document (route.title, route.mode, page, ticket, false));
            else
                respond (message, 503, "text/plain; charset=utf-8", "État du circuit indisponible");
            message.unpause ();
        }

        private static bool is_resumable_ticket (string? ticket) {
            return ticket != null && Regex.match_simple ("^r\\.v1\\.[0-9a-f]{64}\\z", ticket);
        }

        private void prune_pending () {
            int64 now = get_monotonic_time ();
            pending.foreach_remove ((key, page) => {
                if (page.expires_at > now)
                    return false;
                page.dispose_page ();
                return true;
            });
        }

        private void evict_oldest_ticket () {
            unowned string? oldest = null;
            int64 expiry = int64.MAX;
            var iterator = HashTableIter<string, RenderedPage> (pending);
            unowned string key;
            unowned RenderedPage page;
            while (iterator.next (out key, out page)) {
                if (page.expires_at < expiry) {
                    expiry = page.expires_at;
                    oldest = key;
                }
            }
            if (oldest != null) {
                var evicted = pending.lookup (oldest);
                pending.remove (oldest);
                if (evicted != null)
                    evicted.dispose_page ();
            }
        }

        private void check_upgrade (Soup.Server _, Soup.ServerMessage message, string path,
                                    HashTable<string, string>? query) {
            Observability.resolve_correlation_id (message, accept_incoming_request_id);
            if (!same_origin (message)) {
                message.set_status (403, null);
                return;
            }
            prune_pending ();
            var ticket = message.get_uri ().get_query ();
            if ((is_resumable_ticket (ticket) && circuit_store != null) || private_route (ticket) != null) {
                if (active_circuits.length + pending.size () >= MAX_CIRCUITS)
                    message.set_status (503, null);
                return;
            }
            if (ticket == null || !pending.contains (ticket))
                message.set_status (403, null);
        }

        internal bool uses_https (Soup.ServerMessage message) {
            if (message.get_uri ().get_scheme () == "https" || (origin != null && origin.has_prefix ("https://")))
                return true;
            return trusted_proxies != null && trusted_proxies.is_https (message);
        }

        internal bool same_origin (Soup.ServerMessage message) {
            string? request_origin = message.get_request_headers ().get_one ("Origin");
            var uri = message.get_uri ();
            var scheme = uri.get_scheme ();
            int port = uri.get_port ();
            if ((scheme == "http" && port == 80) || (scheme == "https" && port == 443))
                port = -1;
            string expected = origin ?? Uri.join (UriFlags.NONE, scheme, null, uri.get_host (), port, "", null, null);
            return request_origin == expected;
        }

        private void open_circuit (Soup.Server _, Soup.ServerMessage message, string path,
                                   Soup.WebsocketConnection connection) {
            string socket_cid = Observability.resolve_correlation_id (message, accept_incoming_request_id);
            var ticket = message.get_uri ().get_query () ?? "";
            var route = private_route (ticket);
            if (route != null) {
                var token = PublicAccountHttp.session_token (message);
                if (!valid_token (token) || !secure_equal (ticket, route.ticket (token, ticket.split (".")[3]))) {
                    connection.close (1008, "Session invalide");
                    return;
                }
                if (active_circuits.length + pending.size () >= MAX_CIRCUITS) {
                    route.record_rejection ();
                    connection.close (1011, "Serveur occupé");
                    return;
                }
                prepare_socket (connection);
                connection.set_max_incoming_payload_size (MAX_EVENT_PAYLOAD + 129);
                var circuit = new PrivateCircuit (route, token, socket_cid, logger);
                connection.set_data<PrivateCircuit> ("vr-private-circuit", circuit);
                circuit.attach (connection);
                return;
            }
            if (circuit_store != null && is_resumable_ticket (ticket)) {
                if (active_circuits.length + pending.size () >= MAX_CIRCUITS) {
                    connection.close (Soup.WebsocketCloseCode.SERVER_ERROR, "Serveur occupé");
                    return;
                }
                prepare_socket (connection);
                open_resumable.begin (connection, circuit_store, ticket, socket_cid);
                return;
            }
            var page = pending.lookup (ticket);
            if (page == null) {
                connection.close (1008, "Circuit indisponible");
                return;
            }
            pending.remove (ticket);
            prepare_socket (connection);
            var counter = new EventCounter ();
            connection.closed.connect (() => { page.dispose_page (); });
            connection.message.connect ((socket, type, data) => {
                string event_cid = Observability.derive_event_id (socket_cid, ++counter.sequence);
                string? prev_cid = Observability.current_correlation_id ();
                Observability.set_current_correlation_id (event_cid);
                try {
                    handle_event (socket, page, type, data, logger, event_cid);
                } finally {
                    Observability.set_current_correlation_id (prev_cid);
                }
            });
            page.activate_live ((views, patches) => {
                if (connection.get_state () != Soup.WebsocketState.OPEN)
                    return;
                foreach (int view_id in views) {
                    var component = page.server_components.lookup (view_id);
                    if (component != null)
                        send_view (connection, view_id, component);
                }
                foreach (var patch in patches)
                    connection.send_text (patch.to_frame ());
            });
        }

        private void prepare_socket (Soup.WebsocketConnection connection) {
            active_circuits.add (connection);
            connection.set_max_incoming_payload_size (MAX_EVENT_PAYLOAD + 64);
            connection.set_keepalive_interval (20);
            connection.closed.connect (socket => { active_circuits.remove (socket); });
        }

        private async void open_resumable (Soup.WebsocketConnection socket, CircuitStore store, string ticket,
                                           string? socket_cid = null) {
            try {
                string? previous = yield store.read (ticket);
                if (socket.state != Soup.WebsocketState.OPEN)
                    return;
                if (previous != null) {
                    var snapshot = CircuitStore.parse (previous);
                    string path = snapshot.get_child_value (0).get_string ();
                    var route = resumable_pages.contains (path) ? pages.lookup (path) : null;
                    if (route != null) {
                        var page = render_page (route.factory (), route.mode, false);
                        if (CircuitStore.restore (page, snapshot)) {
                            string revision = CircuitStore.snapshot (path, page);
                            bool claimed = yield store.update (ticket, previous, revision);
                            if (socket.state != Soup.WebsocketState.OPEN)
                                return;
                            if (claimed) {
                                var circuit = new ResumedCircuit (store, ticket, path, revision, page,
                                    socket_cid, logger);
                                socket.set_data<ResumedCircuit> ("vr-resumed-circuit", circuit);
                                circuit.attach (socket);
                            } else
                                socket.close (Soup.WebsocketCloseCode.SERVER_ERROR, "Circuit modifié pendant la reprise");
                            return;
                        }
                    }
                }
                socket.close (1008, "Circuit indisponible");
            } catch (Error error) {
                if (socket.state == Soup.WebsocketState.OPEN)
                    socket.close (Soup.WebsocketCloseCode.SERVER_ERROR, "État du circuit indisponible");
            }
        }

        private static void handle_event (Soup.WebsocketConnection socket, RenderedPage page,
                                          Soup.WebsocketDataType type, Bytes data,
                                          StructuredLogger? logger = null, string? event_cid = null) {
            int id, event_id;
            string payload;
            if (type != Soup.WebsocketDataType.TEXT)
                return;
            if (!parse_event (data, out id, out event_id, out payload))
                return;
            if (event_id == 0) {
                var component = page.server_components.lookup (id);
                if (component != null && payload == "")
                    send_view (socket, id, component);
                return;
            }
            var update = page.dispatch_update (id, event_id, payload);
            foreach (int view_id in update.views)
                send_view (socket, view_id, page.server_components.lookup (view_id));
            foreach (var patch in update.patches)
                socket.send_text (patch.to_frame ());
            if (logger != null) {
                logger.debug ("circuit", "event", {
                    "component_id", id.to_string (),
                    "event_id", event_id.to_string (),
                    "views", update.views.length.to_string (),
                    "patches", update.patches.length.to_string ()
                }, event_cid);
            }
        }

        internal static bool parse_event (Bytes data, out int id, out int event_id, out string payload) {
            id = event_id = 0;
            payload = "";
            if (data.get_size () == 0)
                return false;
            string event = ((string) data.get_data ()).substring (0, (long) data.get_size ());
            if (event.length != data.get_size ())
                return false;
            var parts = event.split (":", 3);
            if (parts.length < 2 || !int.try_parse (parts[0], out id)
                || !int.try_parse (parts[1], out event_id))
                return false;
            payload = parts.length == 3 ? parts[2] : "";
            return payload.length <= MAX_EVENT_PAYLOAD && payload.validate ();
        }

        internal static void send_view (Soup.WebsocketConnection socket, int id, Component component) {
            socket.send_text ("%d\n%s".printf (id, component.render ()));
        }
    }
}
