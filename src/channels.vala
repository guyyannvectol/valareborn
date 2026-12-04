namespace ValaReborn {
    internal class RedisConnection : Object {
        private SocketConnection socket;
        private DataInputStream input;

        public RedisConnection (SocketConnection socket) {
            this.socket = socket;
            input = new DataInputStream (socket.input_stream);
            input.newline_type = DataStreamNewlineType.CR_LF;
        }

        public async void command (string[] args, Cancellable? cancel) throws Error {
            var request = new StringBuilder ("*%d\r\n".printf (args.length));
            foreach (var arg in args)
                request.append_printf ("$%d\r\n%s\r\n", arg.length, arg);
            size_t written;
            yield socket.output_stream.write_all_async (request.str.data, Priority.DEFAULT, cancel, out written);
        }

        public async string line (Cancellable? cancel) throws Error {
            size_t length;
            string? text = yield input.read_line_async (Priority.DEFAULT, cancel, out length);
            if (text == null)
                throw new IOError.CONNECTION_CLOSED ("Redis a fermé la connexion");
            if (text.has_prefix ("-"))
                throw new IOError.FAILED ("Redis : " + text.substring (1));
            return text;
        }

        public async string? bulk (Cancellable? cancel) throws Error {
            string header = yield line (cancel);
            int length = 0;
            if (!header.has_prefix ("$") || !int.try_parse (header.substring (1), out length)
                || length < -1 || length > RedisClient.MAX_BYTES)
                throw new IOError.INVALID_DATA ("Réponse Redis inattendue");
            if (length == -1)
                return null;
            var bytes = new uint8[length + 2];
            size_t read;
            yield input.read_all_async (bytes, Priority.DEFAULT, cancel, out read);
            if (read != length + 2 || bytes[length] != '\r' || bytes[length + 1] != '\n')
                throw new IOError.INVALID_DATA ("Réponse Redis tronquée");
            bytes[length] = 0;
            var value = (string) bytes;
            if (value.length != length || !value.validate ())
                throw new IOError.INVALID_DATA ("Une chaîne UTF-8 était attendue");
            return value;
        }

        public void keep_subscription_open () {
            socket.socket.timeout = 0;
            socket.socket.keepalive = true;
        }
    }

    /** Redis cache and Pub/Sub for UTF-8 data, on a trusted private network. */
    public class RedisClient : Object {
        internal const int MAX_BYTES = 65536;
        private string host;
        private uint16 port;

        public RedisClient (string host = "127.0.0.1", uint16 port = 6379) {
            this.host = host;
            this.port = port;
        }

        private async RedisConnection connect_redis (uint timeout, Cancellable? cancel) throws Error {
            var client = new SocketClient ();
            client.enable_proxy = false;
            client.timeout = timeout;
            return new RedisConnection (yield client.connect_to_host_async (host, port, cancel));
        }

        public async string? cache_get (string key, Cancellable? cancel = null) throws Error {
            var redis = yield connect_redis (3, cancel);
            yield redis.command ({ "GET", "vr:cache:" + key }, cancel);
            return yield redis.bulk (cancel);
        }

        public async void cache_set (string key, string value, uint ttl_seconds,
                                     Cancellable? cancel = null) throws Error {
            if (value.length > MAX_BYTES || !value.validate () || ttl_seconds == 0)
                throw new IOError.INVALID_ARGUMENT ("Valeur ou expiration Redis invalide");
            var redis = yield connect_redis (3, cancel);
            yield redis.command ({ "SET", "vr:cache:" + key, value, "EX", ttl_seconds.to_string () }, cancel);
            if ((yield redis.line (cancel)) != "+OK")
                throw new IOError.INVALID_DATA ("Confirmation Redis attendue");
        }

        internal async string? circuit_get (string key) throws Error {
            var redis = yield connect_redis (3, null);
            yield redis.command ({ "GET", "vr:circuit:" + key }, null);
            return yield redis.bulk (null);
        }

        internal async bool circuit_create (string key, string value, uint ttl) throws Error {
            var redis = yield connect_redis (3, null);
            yield redis.command ({ "SET", "vr:circuit:" + key, value, "EX", ttl.to_string (), "NX" }, null);
            return (yield redis.line (null)) == "+OK";
        }

        internal async bool circuit_update (string key, string expected, string value, uint ttl) throws Error {
            const string script = "if redis.call('GET',KEYS[1]) ~= ARGV[1] then return 0 end "
                + "redis.call('SET',KEYS[1],ARGV[2],'EX',ARGV[3]); return 1";
            var redis = yield connect_redis (3, null);
            yield redis.command ({ "EVAL", script, "1", "vr:circuit:" + key, expected, value, ttl.to_string () }, null);
            string reply = yield redis.line (null);
            if (reply == ":1")
                return true;
            if (reply == ":0")
                return false;
            throw new IOError.INVALID_DATA ("Confirmation Redis attendue");
        }

        internal async void publish (string channel, string payload, Cancellable? cancel) throws Error {
            var redis = yield connect_redis (3, cancel);
            yield redis.command ({ "PUBLISH", "vr:channels:" + channel, payload }, cancel);
            if (!(yield redis.line (cancel)).has_prefix (":"))
                throw new IOError.INVALID_DATA ("Confirmation de publication attendue");
        }

        internal async void subscribe (string channel, ChannelGroup group, Cancellable cancel) throws Error {
            var redis = yield connect_redis (3, cancel);
            string name = "vr:channels:" + channel;
            yield redis.command ({ "SUBSCRIBE", name }, cancel);
            if ((yield redis.line (cancel)) != "*3" || (yield redis.bulk (cancel)) != "subscribe"
                || (yield redis.bulk (cancel)) != name || (yield redis.line (cancel)) != ":1")
                throw new IOError.INVALID_DATA ("Confirmation d’abonnement attendue");
            // An idle subscription can legitimately have no messages for longer than 3s.
            redis.keep_subscription_open ();
            group.subscribed = true;
            while (!cancel.is_cancelled ()) {
                if ((yield redis.line (cancel)) != "*3" || (yield redis.bulk (cancel)) != "message"
                    || (yield redis.bulk (cancel)) != name)
                    throw new IOError.INVALID_DATA ("Message Pub/Sub attendu");
                string? payload = yield redis.bulk (cancel);
                if (payload != null)
                    group.broadcast (payload);
            }
        }
    }

    /** Ephemeral WebSocket fan-out. Share a Redis endpoint and group name across processes. */
    public class ChannelGroup : Object {
        private string name;
        private RedisClient? redis;
        private Cancellable lifetime = new Cancellable ();
        private GenericSet<Soup.WebsocketConnection> peers =
            new GenericSet<Soup.WebsocketConnection> (direct_hash, direct_equal);
        private uint in_flight;
        private bool listening;
        internal bool subscribed;

        public ChannelGroup (string name, RedisClient? redis = null) {
            this.name = name;
            this.redis = redis;
        }

        public void close () {
            lifetime.cancel ();
            var closing = new GenericArray<Soup.WebsocketConnection> ();
            peers.foreach (peer => closing.add (peer));
            foreach (var peer in closing)
                peer.close (1001, null);
        }

        internal void start () {
            if (redis != null && !listening && !lifetime.is_cancelled ())
                receive.begin ();
        }

        internal void attach (Soup.WebsocketConnection peer) {
            if (lifetime.is_cancelled () || peers.length >= 128 || (redis != null && !subscribed)) {
                peer.close (1013, "Groupe indisponible");
                return;
            }
            peers.add (peer);
            peer.set_max_incoming_payload_size (4096);
            peer.set_keepalive_interval (20);
            peer.closed.connect ((socket) => {
                peers.remove (socket);
                socket.message.disconnect (on_message);
            });
            peer.message.connect (on_message);
        }

        private void on_message (Soup.WebsocketConnection peer, int type, Bytes data) {
            if (type != Soup.WebsocketDataType.TEXT || data.get_size () == 0)
                return;
            string payload = ((string) data.get_data ()).substring (0, (long) data.get_size ());
            if (payload.length != data.get_size ())
                return;
            if (redis == null) {
                broadcast (payload);
                return;
            }
            if (in_flight >= 32) {
                peer.close (1013, "Groupe occupé");
                return;
            }
            in_flight++;
            redis.publish.begin (name, payload, lifetime, (source, result) => {
                in_flight--;
                try {
                    redis.publish.end (result);
                } catch (Error error) {
                    if (peer.state == Soup.WebsocketState.OPEN)
                        peer.close (1011, "Publication indisponible");
                }
            });
        }

        private async void receive () {
            listening = true;
            while (!lifetime.is_cancelled ()) {
                try {
                    yield redis.subscribe (name, this, lifetime);
                } catch (Error error) {
                    subscribed = false;
                    if (lifetime.is_cancelled ())
                        break;
                    warning ("Abonnement Redis %s : %s", name, error.message);
                    Timeout.add_seconds (1, () => { receive.callback (); return Source.REMOVE; });
                    yield;
                }
            }
            listening = false;
        }

        internal void broadcast (string payload) {
            peers.foreach (peer => {
                if (peer.state == Soup.WebsocketState.OPEN)
                    peer.send_text (payload);
            });
        }
    }
}
