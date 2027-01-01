namespace ValaReborn {
    public delegate PrivateView PrivateLoader (Database db, PublicAccountSession account) throws DatabaseError;
    public delegate void PrivateSave () throws DatabaseError;

    /** A fresh server tree and its SQL revision. Both callbacks run on a database worker.
     * Save must check the revision, advance it on mutation and throw on failure. */
    public class PrivateView : Object {
        internal Mount root;
        internal string revision;
        internal PrivateSave save;

        public PrivateView (Mount root, string revision, owned PrivateSave save) {
            this.root = root;
            this.revision = revision;
            this.save = (owned) save;
        }
    }

    internal class PrivatePage : Object {
        public Database db;
        public DatabaseExecutor executor;
        public PrivateLoader load;
        public string scope;
        public AccessPolicy? policy;
        public string resource;
        public string view_action;
        public string event_action;
        public uint64 connects { get; private set; }
        public uint64 events { get; private set; }
        public uint64 conflicts { get; private set; }
        public uint64 rejected { get; private set; }
        public DatabaseTimings transactions = new DatabaseTimings ();
        public DatabaseTimings renders = new DatabaseTimings ();
        public DatabaseTimings durations = new DatabaseTimings ();

        public PrivatePage (string scope, Database db, DatabaseExecutor executor, owned PrivateLoader load,
                            AccessPolicy? policy = null, string resource = "",
                            string view_action = "", string event_action = "") {
            this.scope = scope;
            this.db = db;
            this.executor = executor;
            this.load = (owned) load;
            this.policy = policy;
            this.resource = resource;
            this.view_action = view_action;
            this.event_action = event_action;
        }

        public string ticket (string token, string nonce) {
            string prefix = "p.v1." + scope + "." + nonce;
            return prefix + "." + Hmac.compute_for_string (ChecksumType.SHA256, token.data, prefix);
        }

        public void record_rejection () {
            rejected++;
        }

        public void record_completion (bool is_event, bool conflict, int64 tx_us, int64 render_us, int64 total_us) {
            if (is_event)
                events++;
            else
                connects++;
            if (conflict)
                conflicts++;
            transactions.record (tx_us);
            renders.record (render_us);
            durations.record (total_us);
        }

        public static void append_all_metrics (StringBuilder output, GenericArray<PrivatePage> pages) {
            if (pages.length == 0)
                return;
            output.append ("# TYPE vr_private_connects_total counter\n");
            foreach (var page in pages)
                output.append_printf ("vr_private_connects_total{scope=\"%s\"} %" + uint64.FORMAT + "\n",
                    page.scope, page.connects);
            output.append ("# TYPE vr_private_events_total counter\n");
            foreach (var page in pages)
                output.append_printf ("vr_private_events_total{scope=\"%s\"} %" + uint64.FORMAT + "\n",
                    page.scope, page.events);
            output.append ("# TYPE vr_private_conflicts_total counter\n");
            foreach (var page in pages)
                output.append_printf ("vr_private_conflicts_total{scope=\"%s\"} %" + uint64.FORMAT + "\n",
                    page.scope, page.conflicts);
            output.append ("# TYPE vr_private_rejected_total counter\n");
            foreach (var page in pages)
                output.append_printf ("vr_private_rejected_total{scope=\"%s\"} %" + uint64.FORMAT + "\n",
                    page.scope, page.rejected);
            output.append ("# TYPE vr_private_transaction_microseconds histogram\n");
            foreach (var page in pages)
                page.transactions.append_metrics (output, "vr_private_transaction_microseconds",
                    "scope=\"%s\"".printf (page.scope), false);
            output.append ("# TYPE vr_private_render_microseconds histogram\n");
            foreach (var page in pages)
                page.renders.append_metrics (output, "vr_private_render_microseconds",
                    "scope=\"%s\"".printf (page.scope), false);
            output.append ("# TYPE vr_private_event_duration_microseconds histogram\n");
            foreach (var page in pages)
                page.durations.append_metrics (output, "vr_private_event_duration_microseconds",
                    "scope=\"%s\"".printf (page.scope), false);
        }
    }

    internal class PrivateReply : Object {
        public string revision;
        public string[] frames = {};
        public bool conflict;
        public int64 transaction_us;
        public int64 render_us;

        public static RenderedPage render (Mount root) throws DatabaseError {
            try {
                var renderer = new Renderer (new HashTable<string, Asset> (str_hash, str_equal), false);
                return renderer.render (root, RenderMode.STATIC);
            } catch (RenderError error) {
                throw new DatabaseError.INVALID_VALUE (error.message);
            }
        }
    }

    /** No persisted socket state. A one-use challenge binds each event to the
     * revision last sent on this connection, including after a reconnect. */
    internal class PrivateCircuit : Object {
        private PrivatePage page;
        private string token;
        private string? socket_correlation_id;
        private StructuredLogger? logger;
        private uint64 event_seq;
        private string? challenge;
        private string? revision;
        private DatabaseJob? pending;

        public PrivateCircuit (PrivatePage page, string token,
                               string? socket_correlation_id = null,
                               StructuredLogger? logger = null) {
            this.page = page;
            this.token = token;
            this.socket_correlation_id = socket_correlation_id;
            this.logger = logger;
        }

        public void attach (Soup.WebsocketConnection socket) {
            socket.message.connect (receive);
            socket.closed.connect (() => {
                if (pending != null) {
                    page.executor.cancel (pending);
                    pending = null;
                }
            });
            submit (socket, 0, 0, "");
        }

        private void receive (Soup.WebsocketConnection socket, int type, Bytes data) {
            int id = 0, event_id = 0;
            string payload = "";
            unowned uint8[] raw = data.get_data ();
            bool valid_prefix = false;
            if (challenge != null && type == Soup.WebsocketDataType.TEXT && raw.length > 65 && raw[64] == ':') {
                var candidate = new uint8[65];
                Memory.copy (candidate, raw, 64);
                candidate[64] = 0;
                valid_prefix = secure_equal ((string) candidate, challenge);
            }
            if (!valid_prefix
                || !Application.parse_event (new Bytes.from_bytes (data, 65, raw.length - 65),
                    out id, out event_id, out payload) || id <= 0 || event_id <= 0) {
                if (logger != null) {
                    logger.warn ("private_circuit", "stale_or_invalid", {
                        "scope", page.scope
                    }, socket_correlation_id);
                }
                socket.close (1008, "Événement périmé");
                return;
            }
            challenge = null;
            submit (socket, id, event_id, payload);
        }

        private PrivateReply? execute (Database db, int id, int event_id, string payload) throws DatabaseError {
            bool save_constraint = false;
            PrivateReply? reply = null;
            int64 render_us = 0;
            int64 tx_started = get_monotonic_time ();
            try {
                db.transaction (connection => {
                    var account = new PublicAccountStore (connection).lock_session (token);
                    if (account == null || !account.email_verified)
                        return;
                    if (page.policy != null) {
                        var principal = new AccessPrincipal.from_public (account);
                        string action = id == 0 ? page.view_action : page.event_action;
                        if (!page.policy.can (principal, page.resource, action))
                            return;
                    }
                    var view = page.load (connection, account);
                    int64 render_start = get_monotonic_time ();
                    var tree = PrivateReply.render (view.root);
                    render_us += get_monotonic_time () - render_start;
                    try {
                        reply = new PrivateReply ();
                        if (id != 0) {
                            if (revision != view.revision) {
                                reply.conflict = true;
                            } else {
                                if (tree.dispatch_event (id, event_id, payload).length == 0) {
                                    reply = null;
                                    return;
                                }
                                try {
                                    view.save ();
                                } catch (DatabaseError.CONSTRAINT err) {
                                    save_constraint = true;
                                    throw err;
                                }
                                tree.dispose_page ();
                                // Only return values read back from the database.
                                view = page.load (connection, account);
                                render_start = get_monotonic_time ();
                                tree = PrivateReply.render (view.root);
                                render_us += get_monotonic_time () - render_start;
                            }
                        }
                        reply.revision = view.revision;
                        render_start = get_monotonic_time ();
                        foreach (int key in tree.server_components.get_keys ()) {
                            string? rendered = tree.initial_views.lookup (key);
                            reply.frames += "%d\n%s".printf (key,
                                rendered ?? tree.server_components.lookup (key).render ());
                        }
                        render_us += get_monotonic_time () - render_start;
                    } finally {
                        tree.dispose_page ();
                    }
                });
            } catch (DatabaseError.CONSTRAINT err) {
                if (save_constraint && id != 0) {
                    bool same_revision = false;
                    var conflict_reply = execute_conflict_reload (db, out same_revision);
                    if (!same_revision)
                        return conflict_reply;
                }
                throw err;
            }
            if (reply != null) {
                reply.transaction_us = get_monotonic_time () - tx_started;
                reply.render_us = render_us;
            }
            return reply;
        }

        private PrivateReply? execute_conflict_reload (Database db, out bool same_revision) throws DatabaseError {
            bool unchanged = false;
            PrivateReply? reply = null;
            int64 render_us = 0;
            int64 tx_started = get_monotonic_time ();
            db.transaction (connection => {
                var account = new PublicAccountStore (connection).lock_session (token);
                if (account == null || !account.email_verified)
                    return;
                if (page.policy != null) {
                    var principal = new AccessPrincipal.from_public (account);
                    if (!page.policy.can (principal, page.resource, page.event_action))
                        return;
                }
                var view = page.load (connection, account);
                if (revision == view.revision) {
                    unchanged = true;
                    return;
                }
                int64 render_start = get_monotonic_time ();
                var tree = PrivateReply.render (view.root);
                render_us += get_monotonic_time () - render_start;
                try {
                    reply = new PrivateReply ();
                    reply.conflict = true;
                    reply.revision = view.revision;
                    render_start = get_monotonic_time ();
                    foreach (int key in tree.server_components.get_keys ()) {
                        string? rendered = tree.initial_views.lookup (key);
                        reply.frames += "%d\n%s".printf (key,
                            rendered ?? tree.server_components.lookup (key).render ());
                    }
                    render_us += get_monotonic_time () - render_start;
                } finally {
                    tree.dispose_page ();
                }
            });
            same_revision = unchanged;
            if (reply != null) {
                reply.transaction_us = get_monotonic_time () - tx_started;
                reply.render_us = render_us;
            }
            return reply;
        }

        private void submit (Soup.WebsocketConnection socket, int id, int event_id, string payload) {
            int64 received_at = get_monotonic_time ();
            bool is_event = id != 0;
            string cid = is_event
                ? Observability.derive_event_id (socket_correlation_id, ++event_seq)
                : (socket_correlation_id ?? Observability.generate_correlation_id ());
            pending = new DatabaseJob (page.executor, page.db, db => execute (db, id, event_id, payload),
                (result, error) => {
                    pending = null;
                    if (socket.get_state () != Soup.WebsocketState.OPEN)
                        return;
                    try {
                        if (error != null)
                            throw new IOError.FAILED (error.message);
                        var reply = (PrivateReply?) result;
                        if (reply == null) {
                            if (logger != null) {
                                logger.warn ("private_circuit", "denied", {
                                    "scope", page.scope,
                                    "kind", is_event ? "event" : "connect"
                                }, cid);
                            }
                            socket.close (1008, "Accès refusé");
                            return;
                        }
                        revision = reply.revision;
                        challenge = random_token ();
                        foreach (string frame in reply.frames)
                            socket.send_text (frame);
                        socket.send_text ("ready\n" + challenge + (reply.conflict ? "\nconflict" : ""));
                        int64 total_us = get_monotonic_time () - received_at;
                        page.record_completion (is_event, reply.conflict, reply.transaction_us,
                            reply.render_us, total_us);
                        if (logger != null) {
                            logger.info ("private_circuit", is_event ? "event" : "connect", {
                                "scope", page.scope,
                                "revision", reply.revision,
                                "conflict", reply.conflict ? "true" : "false",
                                "tx_us", reply.transaction_us.to_string (),
                                "render_us", reply.render_us.to_string (),
                                "duration_us", total_us.to_string ()
                            }, cid);
                        }
                    } catch (Error failure) {
                        if (logger != null) {
                            logger.error ("private_circuit", "failed", {
                                "scope", page.scope,
                                "error", failure.message
                            }, cid);
                        }
                        socket.close (1011, "État indisponible");
                    }
                }, cid);
            if (page.executor.submit (pending) != DatabaseAdmission.ACCEPTED) {
                pending = null;
                page.record_rejection ();
                if (logger != null) {
                    logger.warn ("private_circuit", "rejected", {
                        "scope", page.scope,
                        "kind", is_event ? "event" : "connect"
                    }, cid);
                }
                socket.close (1011, "Serveur occupé");
            }
        }
    }
}
