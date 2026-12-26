namespace ValaReborn {
    internal class CircuitStore : Object {
        private RedisClient redis;
        private string scope;
        private uint ttl;

        public CircuitStore (RedisClient redis, string scope, uint ttl) {
            this.redis = redis;
            this.scope = scope;
            this.ttl = ttl;
        }

        public async string? read (string ticket) throws Error {
            return yield redis.circuit_get (scope + ":" + ticket);
        }

        public async bool create (string ticket, string snapshot) throws Error {
            return yield redis.circuit_create (scope + ":" + ticket, snapshot, ttl);
        }

        public async bool update (string ticket, string previous, string snapshot) throws Error {
            return yield redis.circuit_update (scope + ":" + ticket, previous, snapshot, ttl);
        }

        public static string snapshot (string path, RenderedPage page) throws Error {
            var states = new VariantBuilder (new VariantType ("a(iss)"));
            size_t length = 0;
            foreach (int id in page.server_components.get_keys ()) {
                var component = page.server_components.lookup (id);
                var state = component.save_circuit_state ();
                if (state == null || !state.validate () || state.length > RedisClient.MAX_BYTES - length)
                    throw new IOError.INVALID_DATA ("État de circuit absent ou invalide");
                length += state.length;
                states.add_value (new Variant.tuple ({
                    new Variant.int32 (id), new Variant.string (component.get_type ().name ()),
                    new Variant.string (state)
                }));
            }
            // A new revision also fences off an old connection when its state is identical.
            string value = new Variant.tuple ({
                new Variant.string (path), new Variant.string (Uuid.string_random ()), states.end ()
            }).print (true);
            if (value.length > RedisClient.MAX_BYTES)
                throw new IOError.NO_SPACE ("Instantané de circuit trop volumineux");
            return value;
        }

        public static Variant parse (string snapshot) throws Error {
            return Variant.parse (new VariantType ("(ssa(iss))"), snapshot);
        }

        public static bool restore (RenderedPage page, Variant snapshot) {
            var states = snapshot.get_child_value (2);
            if (states.n_children () != page.server_components.size ())
                return false;
            var seen = new GenericSet<int> (direct_hash, direct_equal);
            for (size_t i = 0; i < states.n_children (); i++) {
                var entry = states.get_child_value (i);
                int id = entry.get_child_value (0).get_int32 ();
                var component = page.server_components.lookup (id);
                if (!seen.add (id) || component == null
                    || entry.get_child_value (1).get_string () != component.get_type ().name ()
                    || !component.restore_circuit_state (entry.get_child_value (2).get_string ()))
                    return false;
            }
            return true;
        }
    }

    internal class ResumedCircuit : Object {
        private const uint MAX_QUEUED_EVENTS = 32;
        private CircuitStore store;
        private string ticket;
        private string path;
        private string revision;
        private RenderedPage page;
        private string? socket_correlation_id;
        private StructuredLogger? logger;
        private uint64 event_seq;
        private Queue<Bytes> queued = new Queue<Bytes> ();
        private bool draining;

        public ResumedCircuit (CircuitStore store, string ticket, string path,
                               string revision, RenderedPage page,
                               string? socket_correlation_id = null,
                               StructuredLogger? logger = null) {
            this.store = store;
            this.ticket = ticket;
            this.path = path;
            this.revision = revision;
            this.page = page;
            this.socket_correlation_id = socket_correlation_id;
            this.logger = logger;
        }

        public void attach (Soup.WebsocketConnection socket) {
            socket.message.connect (enqueue);
            socket.closed.connect (peer => {
                peer.message.disconnect (enqueue);
                queued.clear ();
                page.dispose_page ();
            });
            foreach (int id in page.server_components.get_keys ())
                Application.send_view (socket, id, page.server_components.lookup (id));
            socket.send_text ("ready\n");
        }

        private void enqueue (Soup.WebsocketConnection socket, int type, Bytes data) {
            if (type != Soup.WebsocketDataType.TEXT || socket.state != Soup.WebsocketState.OPEN)
                return;
            if (queued.length >= MAX_QUEUED_EVENTS) {
                socket.close (Soup.WebsocketCloseCode.SERVER_ERROR, "Circuit occupé");
                return;
            }
            queued.push_tail (data);
            if (!draining)
                drain.begin (socket);
        }

        private async void drain (Soup.WebsocketConnection socket) {
            draining = true;
            try {
                while (socket.state == Soup.WebsocketState.OPEN && !queued.is_empty ()) {
                    int id, event_id;
                    string payload;
                    if (!Application.parse_event (queued.pop_head (), out id, out event_id, out payload))
                        continue;
                    var component = page.server_components.lookup (id);
                    if (component == null)
                        continue;
                    if (event_id == 0) {
                        if (payload == "")
                            Application.send_view (socket, id, component);
                        continue;
                    }
                    string event_cid = Observability.derive_event_id (socket_correlation_id, ++event_seq);
                    string? prev_cid = Observability.current_correlation_id ();
                    Observability.set_current_correlation_id (event_cid);
                    PageUpdate update;
                    try {
                        update = page.dispatch_update (id, event_id, payload);
                    } finally {
                        Observability.set_current_correlation_id (prev_cid);
                    }
                    if (update.views.length == 0 && update.patches.length == 0)
                        continue;
                    var next = CircuitStore.snapshot (path, page);
                    if (!(yield store.update (ticket, revision, next))) {
                        if (logger != null) {
                            logger.warn ("resumed_circuit", "conflict_or_expired", {
                                "path", path
                            }, event_cid);
                        }
                        socket.close (Soup.WebsocketCloseCode.SERVER_ERROR, "Circuit remplacé ou expiré");
                        break;
                    }
                    revision = next;
                    if (logger != null) {
                        logger.debug ("resumed_circuit", "event", {
                            "path", path,
                            "component_id", id.to_string (),
                            "event_id", event_id.to_string ()
                        }, event_cid);
                    }
                    foreach (int view_id in update.views)
                        if (socket.state == Soup.WebsocketState.OPEN)
                            Application.send_view (socket, view_id, page.server_components.lookup (view_id));
                    foreach (var patch in update.patches)
                        if (socket.state == Soup.WebsocketState.OPEN)
                            socket.send_text (patch.to_frame ());
                }
            } catch (Error error) {
                if (socket.state == Soup.WebsocketState.OPEN)
                    socket.close (Soup.WebsocketCloseCode.SERVER_ERROR, "État du circuit indisponible");
            }
            draining = false;
        }
    }
}
