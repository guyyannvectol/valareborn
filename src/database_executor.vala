namespace ValaReborn {
    public delegate Object? DatabaseWork (Database connection) throws Error;
    public delegate void DatabaseReply (Soup.ServerMessage message, Object? result, Error? error);
    internal delegate void DatabaseCompletion (Object? result, Error? error);

    internal class DatabaseJob : Object {
        public DatabaseExecutor executor;
        public Database source;
        public DatabaseWork work;
        public DatabaseCompletion? complete;

        public DatabaseJob (DatabaseExecutor executor, Database source, owned DatabaseWork work,
                            owned DatabaseCompletion complete) {
            this.executor = executor;
            this.source = source;
            this.work = (owned) work;
            this.complete = (owned) complete;
        }
    }

    [CCode (has_target = false)]
    private delegate void* DatabaseThreadFunc (void* data);
    [CCode (cname = "g_thread_try_new", cheader_filename = "glib.h")]
    private extern Thread<void*> start_database_thread (string name, DatabaseThreadFunc run, void* data)
                                                       throws ThreadError;

    /**
     * Bounded FIFO for blocking database work. Create and use it on the server's
     * thread-default context. Workers receive a fresh connection for each job.
     */
    public class DatabaseExecutor : Object {
        internal MainContext context { get; private set; }
        private Queue<DatabaseJob> waiting = new Queue<DatabaseJob> ();
        private int active;
        private int workers;
        private uint queue_capacity;

        public DatabaseExecutor (int workers = 2, int queue_capacity = 16) throws IOError {
            if (workers < 1 || workers > 64 || queue_capacity < 0 || queue_capacity > 4096)
                throw new IOError.INVALID_ARGUMENT ("Concurrence SQL : 1 à 64 travailleurs, 0 à 4096 places");
            this.workers = workers;
            this.queue_capacity = (uint) queue_capacity;
            context = MainContext.ref_thread_default ();
        }

        internal bool submit (DatabaseJob job) {
            if (active == workers && waiting.length >= queue_capacity)
                return false;
            waiting.push_tail (job);
            dispatch ();
            return true;
        }

        internal void cancel (DatabaseJob job) {
            job.complete = null;
            waiting.remove (job);
        }

        private void dispatch () {
            while (active < workers && !waiting.is_empty ()) {
                var job = waiting.pop_head ();
                active++;
                // The thread owns this reference only if GLib successfully starts it.
                job.ref ();
                try {
                    start_database_thread ("vr-database", run_job, job);
                } catch (Error error) {
                    job.unref ();
                    deliver (job, null, error);
                }
            }
        }

        private static void* run_job (void* data) {
            unowned DatabaseJob job = (DatabaseJob) data;
            job.executor.execute (job);
            job.unref ();
            return null;
        }

        private void execute (DatabaseJob job) {
            try {
                var result = job.work (job.source.open_peer ());
                deliver (job, result, null);
            } catch (Error error) {
                deliver (job, null, error);
            }
        }

        private void deliver (DatabaseJob job, Object? result, Error? error) {
            // Unlike MainContext.invoke(), attaching a source cannot run the reply on this worker.
            var source = new IdleSource ();
            source.set_priority (Priority.DEFAULT);
            source.set_callback (() => {
                var complete = (owned) job.complete;
                if (complete != null)
                    complete (result, error);
                active--;
                dispatch ();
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

        public void start (Database database, owned DatabaseWork work) {
            job = new DatabaseJob (executor, database, (owned) work, completed);
            if (!executor.submit (job)) {
                executor.cancel (job);
                job = null;
                message.get_response_headers ().replace ("Retry-After", "1");
                Application.respond (message, 503, "text/plain; charset=utf-8", "Serveur occupé");
                return;
            }
            server.pause_message (message);
            disconnected = message.disconnected.connect (cancel);
            finished = message.finished.connect (cancel);
            // HTTP/1 message I/O is paused, so libsoup may not report a peer FIN on its own.
            watch = new TimeoutSource (50);
            watch.set_callback (() => peer_closed () ? Source.REMOVE : Source.CONTINUE);
            watch.attach (executor.context);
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
