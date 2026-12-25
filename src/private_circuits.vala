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
        private string scope;

        public PrivatePage (string scope, Database db, DatabaseExecutor executor, owned PrivateLoader load) {
            this.scope = scope;
            this.db = db;
            this.executor = executor;
            this.load = (owned) load;
        }

        public string ticket (string token, string nonce) {
            string prefix = "p.v1." + scope + "." + nonce;
            return prefix + "." + Hmac.compute_for_string (ChecksumType.SHA256, token.data, prefix);
        }
    }

    internal class PrivateReply : Object {
        public string revision;
        public string[] frames = {};
        public bool conflict;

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
        private string? challenge;
        private string? revision;
        private DatabaseJob? pending;

        public PrivateCircuit (PrivatePage page, string token) {
            this.page = page;
            this.token = token;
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
            if (challenge == null || type != Soup.WebsocketDataType.TEXT || data.get_size () <= 65
                || !((string) data.get_data ()).has_prefix (challenge + ":")
                || !Application.parse_event (new Bytes.from_bytes (data, 65, data.get_size () - 65),
                    out id, out event_id, out payload) || id <= 0 || event_id <= 0) {
                socket.close (1008, "Événement périmé");
                return;
            }
            challenge = null;
            submit (socket, id, event_id, payload);
        }

        private PrivateReply? execute (Database db, int id, int event_id, string payload) throws DatabaseError {
            PrivateReply? reply = null;
            db.transaction (connection => {
                var account = new PublicAccountStore (connection).lock_session (token);
                if (account == null || !account.email_verified)
                    return;
                var view = page.load (connection, account);
                var tree = PrivateReply.render (view.root);
                reply = new PrivateReply ();
                if (id != 0) {
                    if (revision != view.revision) {
                        reply.conflict = true;
                    } else {
                        if (tree.dispatch_event (id, event_id, payload).length == 0) {
                            reply = null;
                            return;
                        }
                        view.save ();
                        // Only return values read back from the database.
                        view = page.load (connection, account);
                        tree = PrivateReply.render (view.root);
                    }
                }
                reply.revision = view.revision;
                foreach (int key in tree.server_components.get_keys ())
                    reply.frames += "%d\n%s".printf (key, tree.server_components.lookup (key).render ());
            });
            return reply;
        }

        private void submit (Soup.WebsocketConnection socket, int id, int event_id, string payload) {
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
                            socket.close (1008, "Accès refusé");
                            return;
                        }
                        revision = reply.revision;
                        challenge = random_token ();
                        foreach (string frame in reply.frames)
                            socket.send_text (frame);
                        socket.send_text ("ready\n" + challenge + (reply.conflict ? "\nconflict" : ""));
                    } catch (Error failure) {
                        socket.close (1011, "État indisponible");
                    }
                });
            if (page.executor.submit (pending) != DatabaseAdmission.ACCEPTED) {
                pending = null;
                socket.close (1011, "Serveur occupé");
            }
        }
    }
}
