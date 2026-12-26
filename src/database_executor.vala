namespace ValaReborn {
    public delegate Object? DatabaseWork (Database connection) throws Error;
    public delegate void DatabaseReply (Soup.ServerMessage message, Object? result, Error? error);
    internal delegate string? DatabaseRejectionPage (int retry_after);
    internal delegate void DatabaseCompletion (Object? result, Error? error);

    internal enum DatabaseAdmission {
        ACCEPTED,
        FULL,
        CLOSED
    }

    internal class DatabaseJob : Object {
        public DatabaseExecutor executor;
        public Database source;
        public DatabaseWork work;
        public DatabaseCompletion? complete;
        public int64 submitted_at;
        public string? correlation_id;

        public DatabaseJob (DatabaseExecutor executor, Database source, owned DatabaseWork work,
                            owned DatabaseCompletion complete, string? correlation_id = null) {
            this.executor = executor;
            this.source = source;
            this.work = (owned) work;
            this.complete = (owned) complete;
            this.correlation_id = correlation_id ?? Observability.current_correlation_id ();
        }
    }

    [CCode (has_target = false)]
    private delegate void* DatabaseThreadFunc (void* data);
    [CCode (cname = "g_thread_try_new", cheader_filename = "glib.h")]
    private extern Thread<void*> start_database_thread (string name, DatabaseThreadFunc run, void* data)
                                                       throws ThreadError;

    internal class DatabaseWorker : Object {
        private Mutex lock;
        private Cond ready;
        private DatabaseJob? pending;
        private bool stopping;
        private Database? source;
        private Database? peer;

        public void start () throws ThreadError {
            // The thread owns the worker independently of the executor until it exits.
            ref ();
            try {
                start_database_thread ("vr-database", run_thread, this);
            } catch (ThreadError error) {
                unref ();
                throw error;
            }
        }

        public void assign (DatabaseJob job) {
            lock.lock ();
            pending = job;
            ready.signal ();
            lock.unlock ();
        }

        public void stop () {
            lock.lock ();
            stopping = true;
            ready.signal ();
            lock.unlock ();
        }

        private static void* run_thread (void* data) {
            unowned DatabaseWorker worker = (DatabaseWorker) data;
            worker.run ();
            worker.unref ();
            return null;
        }

        private void run () {
            while (true) {
                lock.lock ();
                while (pending == null && !stopping)
                    ready.wait (lock);
                var job = (owned) pending;
                lock.unlock ();
                if (job == null)
                    break;
                execute (job);
            }
            peer = null;
            source = null;
        }

        private void execute (DatabaseJob job) {
            int64 started = get_monotonic_time ();
            Object? result = null;
            Error? failure = null;
            Observability.set_current_correlation_id (job.correlation_id);
            try {
                if (source != job.source) {
                    peer = null;
                    source = job.source;
                }
                if (peer == null)
                    peer = source.open_peer ();
                result = job.work (peer);
            } catch (Error error) {
                failure = error;
            } finally {
                Observability.set_current_correlation_id (null);
            }
            if (peer != null && !peer.reset_peer ())
                peer = null;
            job.executor.deliver (job, result, (owned) failure, this, started - job.submitted_at,
                get_monotonic_time () - started);
        }
    }

    internal class DatabaseTimings : Object {
        private const int[] BOUNDS = { 100, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000, 250000, 1000000 };
        private uint64[] buckets = new uint64[BOUNDS.length];
        private uint64 sum;
        private uint64 count;

        public void record (int64 elapsed) {
            if (elapsed < 0)
                elapsed = 0;
            sum += (uint64) elapsed;
            count++;
            for (int i = 0; i < BOUNDS.length; i++) {
                if (elapsed <= BOUNDS[i])
                    buckets[i]++;
            }
        }

        public void append_metrics (StringBuilder output, string name, string? labels = null,
                                    bool include_type = true) {
            if (include_type)
                output.append_printf ("# TYPE %s histogram\n", name);
            string prefix = labels == null ? "" : labels + ",";
            string suffix = labels == null ? "" : "{" + labels + "}";
            for (int i = 0; i < BOUNDS.length; i++)
                output.append_printf ("%s_bucket{%sle=\"%d\"} %" + uint64.FORMAT + "\n",
                    name, prefix, BOUNDS[i], buckets[i]);
            output.append_printf ("%s_bucket{%sle=\"+Inf\"} %" + uint64.FORMAT + "\n", name, prefix, count);
            output.append_printf ("%s_count%s %" + uint64.FORMAT + "\n", name, suffix, count);
            output.append_printf ("%s_sum%s %" + uint64.FORMAT + "\n", name, suffix, sum);
        }
    }

    /**
     * Bounded FIFO for blocking database work. Create and use it on the server's
     * thread-default context. Each worker caches one connection, switched as
     * needed when the executor serves distinct Database objects.
     */
    public class DatabaseExecutor : Object {
        public const int DEFAULT_WORKERS = 4;
        public const int DEFAULT_QUEUE_CAPACITY = 64;

        public StructuredLogger? logger { get; set; }
        internal MainContext context { get; private set; }
        private Queue<DatabaseJob> waiting = new Queue<DatabaseJob> ();
        private Queue<DatabaseWorker> idle = new Queue<DatabaseWorker> ();
        private GenericArray<DatabaseWorker> workers = new GenericArray<DatabaseWorker> ();
        private int active;
        private bool closing;
        private uint queue_capacity;
        private uint queue_peak;
        private uint64 rejected;
        private DatabaseTimings waits = new DatabaseTimings ();
        private DatabaseTimings durations = new DatabaseTimings ();

        public DatabaseExecutor (int workers = DEFAULT_WORKERS, int queue_capacity = DEFAULT_QUEUE_CAPACITY)
                                 throws IOError {
            if (workers < 1 || workers > 64 || queue_capacity < 0 || queue_capacity > 4096)
                throw new IOError.INVALID_ARGUMENT ("Concurrence SQL : 1 à 64 travailleurs, 0 à 4096 places");
            this.queue_capacity = (uint) queue_capacity;
            context = MainContext.ref_thread_default ();
            try {
                for (int i = 0; i < workers; i++) {
                    var worker = new DatabaseWorker ();
                    worker.start ();
                    this.workers.add (worker);
                    idle.push_tail (worker);
                }
            } catch (ThreadError error) {
                stop_workers ();
                throw new IOError.FAILED ("Démarrage des travailleurs SQL : %s", error.message);
            }
        }

        ~DatabaseExecutor () {
            stop_workers ();
        }

        private void stop_workers () {
            foreach (var worker in workers)
                worker.stop ();
        }

        /**
         * Stop accepting work, fail queued jobs and let dispatched jobs finish.
         * The workers close their connections as they exit. Does not block the server.
         * Call on the same context as run_database and keep it running for replies.
         */
        public void close () {
            return_if_fail (context.is_owner ());
            if (closing)
                return;
            closing = true;
            stop_workers ();
            while (!waiting.is_empty ())
                deliver (waiting.pop_head (), null, new IOError.CLOSED ("Exécuteur SQL arrêté"));
        }

        /** Aggregate Prometheus text-format metrics. Call on the server context. */
        public string format_metrics () {
            return_val_if_fail (context.is_owner (), "");
            var output = new StringBuilder ();
            output.append_printf ("vr_db_queue_depth %u\nvr_db_queue_peak %u\nvr_db_workers_active %d\n",
                waiting.length, queue_peak, active);
            output.append_printf ("vr_db_rejected_total %" + uint64.FORMAT + "\n", rejected);
            waits.append_metrics (output, "vr_db_queue_wait_microseconds");
            durations.append_metrics (output, "vr_db_job_duration_microseconds");
            return output.str;
        }

        internal DatabaseAdmission submit (DatabaseJob job) {
            if (closing || (idle.is_empty () && waiting.length >= queue_capacity)) {
                rejected++;
                var status = closing ? DatabaseAdmission.CLOSED : DatabaseAdmission.FULL;
                if (logger != null) {
                    logger.warn ("database_executor", "job_rejected", {
                        "reason", status == DatabaseAdmission.CLOSED ? "closed" : "queue_full",
                        "queue_depth", waiting.length.to_string (),
                        "workers_active", active.to_string ()
                    }, job.correlation_id);
                }
                return status;
            }
            job.submitted_at = get_monotonic_time ();
            waiting.push_tail (job);
            dispatch ();
            queue_peak = uint.max (queue_peak, waiting.length);
            return DatabaseAdmission.ACCEPTED;
        }

        internal void cancel (DatabaseJob job) {
            job.complete = null;
            waiting.remove (job);
        }

        private void dispatch () {
            while (!idle.is_empty () && !waiting.is_empty ()) {
                var worker = idle.pop_head ();
                active++;
                worker.assign (waiting.pop_head ());
            }
        }

        internal void deliver (DatabaseJob job, Object? result, owned Error? error, DatabaseWorker? worker = null,
                               int64 waited = 0, int64 elapsed = 0) {
            // Unlike MainContext.invoke(), attaching a source cannot run the reply on this worker.
            var source = new IdleSource ();
            source.set_priority (Priority.DEFAULT);
            source.set_callback (() => {
                if (worker != null) {
                    waits.record (waited);
                    durations.record (elapsed);
                    if (logger != null) {
                        if (error != null) {
                            logger.warn ("database_executor", "job_failed", {
                                "wait_us", waited.to_string (),
                                "duration_us", elapsed.to_string (),
                                "error", error.message
                            }, job.correlation_id);
                        } else {
                            logger.debug ("database_executor", "job_completed", {
                                "wait_us", waited.to_string (),
                                "duration_us", elapsed.to_string ()
                            }, job.correlation_id);
                        }
                    }
                }
                var complete = (owned) job.complete;
                if (complete != null) {
                    string? prev_cid = Observability.current_correlation_id ();
                    if (job.correlation_id != null)
                        Observability.set_current_correlation_id (job.correlation_id);
                    try {
                        complete (result, error);
                    } finally {
                        Observability.set_current_correlation_id (prev_cid);
                    }
                }
                if (worker != null) {
                    active--;
                    if (!closing) {
                        idle.push_head (worker);
                        dispatch ();
                    }
                }
                return Source.REMOVE;
            });
            source.attach (context);
        }
    }

    [CCode (cheader_filename = "sys/socket.h", cname = "recv")]
    private extern ssize_t peek_socket (int fd, void* buffer, size_t length, int flags);
    [CCode (cheader_filename = "sys/socket.h", cname = "MSG_PEEK")]
    private extern const int PEEK;
    [CCode (cheader_filename = "sys/socket.h", cname = "MSG_DONTWAIT")]
    private extern const int DONTWAIT;

    internal class DatabaseRequest : Object {
        private Soup.Server server;
        private Soup.ServerMessage message;
        private DatabaseExecutor executor;
        private DatabaseReply reply;
        private DatabaseJob? job;
        private Source? watch;
        private ulong disconnected;
        private ulong finished;

        public DatabaseRequest (Soup.Server server, Soup.ServerMessage message, DatabaseExecutor executor,
                                owned DatabaseReply reply) {
            this.server = server;
            this.message = message;
            this.executor = executor;
            this.reply = (owned) reply;
        }

        public DatabaseAdmission start (Database database, owned DatabaseWork work) {
            string? cid = Observability.correlation_id_for (message) ?? Observability.current_correlation_id ();
            job = new DatabaseJob (executor, database, (owned) work, completed, cid);
            var admission = executor.submit (job);
            if (admission != DatabaseAdmission.ACCEPTED) {
                executor.cancel (job);
                job = null;
                return admission;
            }
            server.pause_message (message);
            disconnected = message.disconnected.connect (cancel);
            finished = message.finished.connect (cancel);
            // HTTP/1 message I/O is paused, so libsoup may not report a peer FIN on its own.
            watch = new TimeoutSource (50);
            watch.set_callback (() => peer_closed () ? Source.REMOVE : Source.CONTINUE);
            watch.attach (executor.context);
            return admission;
        }

        private bool peer_closed () {
            var socket = message.get_socket ();
            if (socket == null)
                return false;
            var events = socket.condition_check (IOCondition.IN | IOCondition.HUP | IOCondition.ERR);
            uint8 byte;
            if ((events & (IOCondition.HUP | IOCondition.ERR)) == 0
                && ((events & IOCondition.IN) == 0 || peek_socket (socket.fd, &byte, 1, PEEK | DONTWAIT) != 0))
                return false;

            cancel ();
            var stream = message.steal_connection ();
            if (stream != null)
                stream.close_async.begin ();
            return true;
        }

        private void cancel () {
            executor.cancel (job);
            detach ();
        }

        private void detach () {
            job = null;
            watch.destroy ();
            watch = null;
            message.disconnect (disconnected);
            message.disconnect (finished);
        }

        private void completed (Object? result, Error? error) {
            if (peer_closed ())
                return;
            detach ();
            reply (message, result, error);
            server.unpause_message (message);
        }
    }
}
