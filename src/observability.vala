namespace ValaReborn {
    public enum LogLevel {
        DEBUG,
        INFO,
        WARN,
        ERROR;

        public string to_string () {
            switch (this) {
                case DEBUG: return "debug";
                case INFO: return "info";
                case WARN: return "warn";
                case ERROR: return "error";
                default: return "info";
            }
        }
    }

    public delegate void LogSink (string json_line);

    /**
     * Thread-safe structured JSON-lines logger automatically attaching the active
     * correlation identifier when present.
     */
    public class StructuredLogger : Object {
        public LogLevel min_level { get; set; default = LogLevel.INFO; }

        private Mutex write_lock;
        private LogSink? sink;
        private FileStream? file_stream;

        public StructuredLogger (LogLevel min_level = LogLevel.INFO, owned LogSink? sink = null) {
            this.min_level = min_level;
            this.sink = (owned) sink;
        }

        public StructuredLogger.to_file (string path, LogLevel min_level = LogLevel.INFO) throws IOError {
            if (path == "")
                throw new IOError.INVALID_ARGUMENT ("Chemin de journal invalide");
            var opened = FileStream.open (path, "a");
            if (opened == null)
                throw new IOError.FAILED ("Impossible d’ouvrir le fichier de journal : " + path);
            this.min_level = min_level;
            this.file_stream = (owned) opened;
        }

        public void log (LogLevel level, string component, string event_name,
                         string[] fields = {}, string? correlation_id = null) {
            if ((int) level < (int) min_level)
                return;
            string? resolved_cid = correlation_id ?? Observability.current_correlation_id ();
            var line = new StringBuilder ("{\"ts\":");
            append_json_string (line, new DateTime.now_utc ().format_iso8601 ());
            line.append (",\"level\":");
            append_json_string (line, level.to_string ());
            line.append (",\"component\":");
            append_json_string (line, component);
            line.append (",\"event\":");
            append_json_string (line, event_name);
            if (resolved_cid != null && resolved_cid != "") {
                line.append (",\"correlation_id\":");
                append_json_string (line, resolved_cid);
            }
            for (int i = 0; i + 1 < fields.length; i += 2) {
                string key = fields[i];
                if (key == "" || key == "ts" || key == "level" || key == "component"
                    || key == "event" || key == "correlation_id")
                    continue;
                line.append_c (',');
                append_json_string (line, key);
                line.append_c (':');
                append_json_string (line, fields[i + 1]);
            }
            line.append_c ('}');
            string record = line.str;

            write_lock.lock ();
            if (sink != null) {
                sink (record);
            } else if (file_stream != null) {
                file_stream.puts (record);
                file_stream.putc ('\n');
                file_stream.flush ();
            } else {
                stderr.puts (record);
                stderr.putc ('\n');
                stderr.flush ();
            }
            write_lock.unlock ();
        }

        public void debug (string component, string event_name, string[] fields = {},
                           string? correlation_id = null) {
            log (LogLevel.DEBUG, component, event_name, fields, correlation_id);
        }

        public void info (string component, string event_name, string[] fields = {},
                          string? correlation_id = null) {
            log (LogLevel.INFO, component, event_name, fields, correlation_id);
        }

        public void warn (string component, string event_name, string[] fields = {},
                          string? correlation_id = null) {
            log (LogLevel.WARN, component, event_name, fields, correlation_id);
        }

        public void error (string component, string event_name, string[] fields = {},
                           string? correlation_id = null) {
            log (LogLevel.ERROR, component, event_name, fields, correlation_id);
        }

        internal static void append_json_string (StringBuilder builder, string raw) {
            string text = raw.validate () ? raw : "";
            builder.append_c ('"');
            for (int i = 0; i < text.length; i++) {
                uint8 c = text[i];
                switch (c) {
                    case '"': builder.append ("\\\""); break;
                    case '\\': builder.append ("\\\\"); break;
                    case '\b': builder.append ("\\b"); break;
                    case '\f': builder.append ("\\f"); break;
                    case '\n': builder.append ("\\n"); break;
                    case '\r': builder.append ("\\r"); break;
                    case '\t': builder.append ("\\t"); break;
                    default:
                        if (c < 0x20)
                            builder.append_printf ("\\u%04x", c);
                        else
                            builder.append_c ((char) c);
                        break;
                }
            }
            builder.append_c ('"');
        }
    }

    /**
     * Correlation identifier propagation across HTTP requests, interactive circuits,
     * DatabaseExecutor workers, AdminAudit entries and JobQueue tasks.
     */
    public class Observability : Object {
        public const string REQUEST_ID_HEADER = "X-Request-ID";
        internal const string MESSAGE_DATA_KEY = "vr-correlation-id";

        private static Mutex tls_lock;
        private static HashTable<void*, string>? tls_ids;

        private Observability () {}

        /** Safe ASCII correlation token (1-128 chars) preventing header/log injection. */
        public static bool is_valid_correlation_id (string? value) {
            if (value == null || value.length == 0 || value.length > 128)
                return false;
            for (int i = 0; i < value.length; i++) {
                char c = value[i];
                if (!c.isalnum () && c != '-' && c != '_' && c != '.' && c != ':')
                    return false;
            }
            return true;
        }

        public static string generate_correlation_id () {
            return Uuid.string_random ();
        }

        /** Return the correlation id already attached to a Soup.ServerMessage, if any. */
        public static string? correlation_id_for (Soup.ServerMessage message) {
            unowned string? existing = message.get_data<string> (MESSAGE_DATA_KEY);
            return existing == null ? null : existing;
        }

        /**
         * Resolve or generate a correlation id for message, attach it to the message
         * and mirror it on the X-Request-ID response header.
         */
        public static string resolve_correlation_id (Soup.ServerMessage message, bool accept_incoming = true) {
            unowned string? existing = message.get_data<string> (MESSAGE_DATA_KEY);
            if (existing != null && existing != "") {
                if (message.get_response_headers ().get_one (REQUEST_ID_HEADER) == null)
                    message.get_response_headers ().replace (REQUEST_ID_HEADER, existing);
                return existing;
            }
            string? incoming = accept_incoming
                ? message.get_request_headers ().get_one (REQUEST_ID_HEADER) : null;
            string resolved = incoming != null && is_valid_correlation_id (incoming)
                ? incoming : generate_correlation_id ();
            message.set_data<string> (MESSAGE_DATA_KEY, resolved);
            message.get_response_headers ().replace (REQUEST_ID_HEADER, resolved);
            return resolved;
        }

        /** Return the active correlation identifier for the current thread, if any. */
        public static string? current_correlation_id () {
            void* self = Thread.self<void*> ();
            tls_lock.lock ();
            string? value = tls_ids == null ? null : tls_ids.lookup (self);
            string? copy = value == null ? null : value;
            tls_lock.unlock ();
            return copy;
        }

        /** Bind or clear (when null) the active correlation identifier for the current thread. */
        public static void set_current_correlation_id (string? correlation_id) {
            void* self = Thread.self<void*> ();
            tls_lock.lock ();
            if (correlation_id == null || !is_valid_correlation_id (correlation_id)) {
                if (tls_ids != null)
                    tls_ids.remove (self);
            } else {
                if (tls_ids == null)
                    tls_ids = new HashTable<void*, string> (direct_hash, direct_equal);
                tls_ids.insert (self, correlation_id);
            }
            tls_lock.unlock ();
        }

        /** Route middleware ensuring X-Request-ID propagation on HttpRequest. */
        public static HttpMiddleware correlation_middleware (bool accept_incoming = true) {
            return request => {
                string cid = resolve_correlation_id (request.message, accept_incoming);
                request.correlation_id = cid;
                return true;
            };
        }

        internal static string derive_event_id (string? base_id, uint64 sequence) {
            if (base_id == null || !is_valid_correlation_id (base_id))
                return generate_correlation_id ();
            string suffix = ":e" + sequence.to_string ();
            if (base_id.length + suffix.length <= 128)
                return base_id + suffix;
            return base_id.substring (0, 128 - suffix.length) + suffix;
        }
    }

    internal class HttpMetrics : Object {
        private Mutex metrics_lock;
        private HashTable<string, uint64?> request_counts =
            new HashTable<string, uint64?> (str_hash, str_equal);
        private DatabaseTimings durations = new DatabaseTimings ();

        public void record (string method, uint status, int64 elapsed_us) {
            string safe_method = sanitize_label (method);
            string key = "%s|%u".printf (safe_method, status);
            metrics_lock.lock ();
            uint64? existing = request_counts.lookup (key);
            request_counts.insert (key, (existing ?? 0) + 1);
            durations.record (elapsed_us);
            metrics_lock.unlock ();
        }

        public void append_metrics (StringBuilder output, uint active_circuits, uint pending_circuits) {
            metrics_lock.lock ();
            output.append ("# TYPE vr_http_requests_total counter\n");
            var keys = request_counts.get_keys ();
            keys.sort (strcmp);
            foreach (unowned string key in keys) {
                string[] parts = key.split ("|", 2);
                uint64? count = request_counts.lookup (key);
                output.append_printf ("vr_http_requests_total{method=\"%s\",status=\"%s\"} %" + uint64.FORMAT + "\n",
                    parts[0], parts.length > 1 ? parts[1] : "0", count ?? 0);
            }
            durations.append_metrics (output, "vr_http_request_duration_microseconds");
            metrics_lock.unlock ();
            output.append ("# TYPE vr_circuits_active gauge\n");
            output.append_printf ("vr_circuits_active %u\n", active_circuits);
            output.append ("# TYPE vr_circuits_pending gauge\n");
            output.append_printf ("vr_circuits_pending %u\n", pending_circuits);
        }

        private static string sanitize_label (string raw) {
            var clean = new StringBuilder ();
            for (int i = 0; i < raw.length && i < 16; i++) {
                char c = raw[i];
                if (c.isalnum () || c == '-' || c == '_')
                    clean.append_c (c);
            }
            return clean.len == 0 ? "UNKNOWN" : clean.str;
        }
    }

    /**
     * Unified Prometheus exporter aggregating HTTP/circuit metrics, private circuit metrics,
     * DatabaseExecutor pool metrics and JobQueue worker/queue metrics in one endpoint.
     */
    public class MetricsRegistry : Object {
        private HashTable<string, RateLimiter> limiters =
            new HashTable<string, RateLimiter> (str_hash, str_equal);

        /** Register before serving requests. Reusing a name replaces the previous limiter. */
        public void add_rate_limiter (string name, RateLimiter limiter) {
            limiters.insert (name, limiter);
        }
        private class QueueEntry : Object {
            public JobQueue queue;
            public Database? db;

            public QueueEntry (JobQueue queue, Database? db) {
                this.queue = queue;
                this.db = db;
            }
        }

        private Application app;
        private DatabaseExecutor? executor;
        private QueueEntry? job_entry;

        public MetricsRegistry (Application app) {
            this.app = app;
        }

        public void set_executor (DatabaseExecutor? executor) {
            this.executor = executor;
        }

        public void set_job_queue (JobQueue? queue, Database? db = null) {
            job_entry = queue == null ? null : new QueueEntry (queue, db);
        }

        /** Export all registered metrics in Prometheus text exposition format (0.0.4). */
        public string format_prometheus () throws DatabaseError {
            var output = new StringBuilder ();
            output.append (app.format_http_metrics ());
            if (limiters.size () > 0) {
                output.append ("# TYPE vr_rate_limit_decisions_total counter\n");
                limiters.foreach ((name, limiter) => {
                    string scope = name.replace ("\\", "\\\\").replace ("\"", "\\\"").replace ("\n", "\\n");
                    output.append_printf ("vr_rate_limit_decisions_total{scope=\"%s\",decision=\"allowed\"} %s\n",
                        scope, limiter.allowed_total.to_string ());
                    output.append_printf ("vr_rate_limit_decisions_total{scope=\"%s\",decision=\"rejected\"} %s\n",
                        scope, limiter.rejected_total.to_string ());
                });
            }
            string private_metrics = app.format_private_circuit_metrics ();
            if (private_metrics != "")
                output.append (private_metrics);
            if (executor != null)
                output.append (executor.format_metrics ());
            if (job_entry != null)
                output.append (job_entry.queue.format_metrics (job_entry.db));
            return output.str;
        }
    }
}
