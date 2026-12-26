namespace ValaReborn {
    public errordomain JobError {
        INVALID_VALUE,
        UNKNOWN_KIND,
        EXECUTION
    }

    public enum JobStatus {
        PENDING,
        RUNNING,
        SUCCEEDED,
        DEAD;

        public string to_sql () {
            switch (this) {
                case PENDING: return "pending";
                case RUNNING: return "running";
                case SUCCEEDED: return "succeeded";
                case DEAD: return "dead";
                default: return "pending";
            }
        }

        public static JobStatus from_sql (string value) throws JobError {
            switch (value) {
                case "pending": return PENDING;
                case "running": return RUNNING;
                case "succeeded": return SUCCEEDED;
                case "dead": return DEAD;
                default: throw new JobError.INVALID_VALUE ("Statut de tâche inconnu : " + value);
            }
        }
    }

    /** Immutable snapshot of a durable SQL job row. */
    public class JobRecord : Object {
        public int64 id { get; private set; }
        public string kind { get; private set; }
        public string? idempotency_key { get; private set; }
        public string payload { get; private set; }
        public JobStatus status { get; private set; }
        public int attempts { get; private set; }
        public int max_attempts { get; private set; }
        public int64 run_after { get; private set; }
        public string? locked_by { get; private set; }
        public int64? locked_until;
        public string? last_error { get; private set; }
        public int64 created_at { get; private set; }
        public int64 updated_at { get; private set; }
        public int64? completed_at;
        public string? correlation_id { get; private set; }

        internal JobRecord (int64 id, string kind, string? idempotency_key, string payload,
                            JobStatus status, int attempts, int max_attempts, int64 run_after,
                            string? locked_by, int64? locked_until, string? last_error,
                            int64 created_at, int64 updated_at, int64? completed_at,
                            string? correlation_id = null) {
            this.id = id;
            this.kind = kind;
            this.idempotency_key = idempotency_key;
            this.payload = payload;
            this.status = status;
            this.attempts = attempts;
            this.max_attempts = max_attempts;
            this.run_after = run_after;
            this.locked_by = locked_by;
            this.locked_until = locked_until;
            this.last_error = last_error;
            this.created_at = created_at;
            this.updated_at = updated_at;
            this.completed_at = completed_at;
            this.correlation_id = correlation_id;
        }

        internal static JobRecord from_row (Row row) throws DatabaseError {
            JobStatus status;
            try {
                status = JobStatus.from_sql (row.get (4) ?? "");
            } catch (JobError error) {
                throw new DatabaseError.QUERY (error.message);
            }
            return new JobRecord (
                row.get_integer (0) ?? 0,
                row.get (1) ?? "",
                row.get (2),
                row.get (3) ?? "",
                status,
                (int) (row.get_integer (5) ?? 0),
                (int) (row.get_integer (6) ?? 1),
                row.get_integer (7) ?? 0,
                row.get (8),
                row.get_integer (9),
                row.get (10),
                row.get_integer (11) ?? 0,
                row.get_integer (12) ?? 0,
                row.get_integer (13),
                row.get (14)
            );
        }
    }

    /** Scheduling and deduplication options for JobQueue.enqueue(). */
    public class JobOptions : Object {
        public string? idempotency_key { get; set; }
        public int max_attempts { get; set; default = 5; }
        public int64 delay_seconds { get; set; default = 0; }
        public int64? run_after;
        public string? correlation_id { get; set; }

        public JobOptions (string? idempotency_key = null, int max_attempts = 5,
                           int64 delay_seconds = 0, int64? run_after = null,
                           string? correlation_id = null) {
            this.idempotency_key = idempotency_key;
            this.max_attempts = max_attempts;
            this.delay_seconds = delay_seconds;
            this.run_after = run_after;
            this.correlation_id = correlation_id;
        }
    }

    public delegate void JobHandler (Database db, JobRecord job) throws Error;

    /**
     * Durable SQL-backed job queue supporting transactional after-commit enqueue,
     * idempotency keys, atomic multi-worker locking (FOR UPDATE SKIP LOCKED on
     * PostgreSQL, BEGIN IMMEDIATE on SQLite), bounded exponential backoff,
     * dead-letter tracking and Prometheus metrics.
     */
    public class JobQueue : Object {
        public const int MAX_PAYLOAD_BYTES = 65536;
        public const int MAX_ERROR_BYTES = 1024;
        private const string SELECT_COLUMNS =
            "id, kind, idempotency_key, payload, status, attempts, max_attempts, run_after, "
            + "locked_by, locked_until, last_error, created_at, updated_at, completed_at, correlation_id";

        private class HandlerEntry : Object {
            public JobHandler callback;

            public HandlerEntry (owned JobHandler callback) {
                this.callback = (owned) callback;
            }
        }

        public string worker_id { get; private set; }
        public int64 base_backoff_seconds { get; private set; }
        public int64 max_backoff_seconds { get; private set; }
        public int64 lease_seconds { get; private set; }
        public StructuredLogger? logger { get; set; }

        private HashTable<string, HandlerEntry> handlers =
            new HashTable<string, HandlerEntry> (str_hash, str_equal);
        private Mutex stats_lock;
        private uint64 claimed_total;
        private uint64 succeeded_total;
        private uint64 retried_total;
        private uint64 dead_total;
        private DatabaseTimings durations = new DatabaseTimings ();

        private Source? poll_source;
        private bool polling_busy;
        private bool polling_stopped;
        private Database? poll_database;
        private DatabaseExecutor? poll_executor;

        public JobQueue (string worker_id = "", int64 base_backoff_seconds = 5,
                         int64 max_backoff_seconds = 300, int64 lease_seconds = 60) throws JobError {
            if (base_backoff_seconds < 1 || base_backoff_seconds > 3600
                || max_backoff_seconds < base_backoff_seconds || max_backoff_seconds > 86400
                || lease_seconds < 5 || lease_seconds > 86400)
                throw new JobError.INVALID_VALUE ("Configuration de file de tâches invalide");
            string resolved_worker = worker_id == "" ? "worker-" + Uuid.string_random ().substring (0, 8) : worker_id;
            if (!Regex.match_simple ("^[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}\\z", resolved_worker))
                throw new JobError.INVALID_VALUE ("Identifiant de travailleur invalide : " + resolved_worker);
            this.worker_id = resolved_worker;
            this.base_backoff_seconds = base_backoff_seconds;
            this.max_backoff_seconds = max_backoff_seconds;
            this.lease_seconds = lease_seconds;
        }

        ~JobQueue () {
            stop ();
        }

        /** Durable jobs schema; keep its SQL stable once published. */
        public static Migration migration (int version) {
            string columns =
                "kind TEXT NOT NULL CHECK (length(kind) BETWEEN 1 AND 128), "
                + "idempotency_key TEXT, "
                + "payload TEXT NOT NULL, "
                + "status TEXT NOT NULL CHECK (status IN ('pending', 'running', 'succeeded', 'dead')), "
                + "attempts INTEGER NOT NULL DEFAULT 0 CHECK (attempts >= 0), "
                + "max_attempts INTEGER NOT NULL CHECK (max_attempts BETWEEN 1 AND 100), "
                + "run_after BIGINT NOT NULL, "
                + "locked_by TEXT, "
                + "locked_until BIGINT, "
                + "last_error TEXT, "
                + "created_at BIGINT NOT NULL, "
                + "updated_at BIGINT NOT NULL, "
                + "completed_at BIGINT, "
                + "correlation_id TEXT)";
            string idx_idempotency =
                "CREATE UNIQUE INDEX vr_jobs_idempotency_idx ON vr_jobs (kind, idempotency_key) "
                + "WHERE idempotency_key IS NOT NULL";
            string idx_ready = "CREATE INDEX vr_jobs_ready_idx ON vr_jobs (status, run_after, id)";
            string idx_kind = "CREATE INDEX vr_jobs_kind_status_idx ON vr_jobs (kind, status)";
            string idx_correlation =
                "CREATE INDEX vr_jobs_correlation_idx ON vr_jobs (correlation_id) "
                + "WHERE correlation_id IS NOT NULL";
            return new Migration (version,
                {
                    "CREATE TABLE vr_jobs (id INTEGER PRIMARY KEY, " + columns,
                    idx_idempotency, idx_ready, idx_kind, idx_correlation
                },
                {
                    "CREATE TABLE vr_jobs (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, " + columns,
                    idx_idempotency, idx_ready, idx_kind, idx_correlation
                });
        }

        /** Upgrade migration adding correlation_id to a vr_jobs table created in 0.19.0. */
        public static Migration correlation_migration (int version) {
            string alter = "ALTER TABLE vr_jobs ADD COLUMN correlation_id TEXT";
            string idx = "CREATE INDEX vr_jobs_correlation_idx ON vr_jobs (correlation_id) "
                + "WHERE correlation_id IS NOT NULL";
            return new Migration (version, { alter, idx }, { alter, idx });
        }

        /** Bounded exponential backoff in seconds: base * 2^(attempt - 1), capped at max_seconds. */
        public static int64 compute_backoff (int attempt, int64 base_seconds = 5, int64 max_seconds = 300) {
            int64 base_clamped = base_seconds < 1 ? 1 : base_seconds;
            int64 max_clamped = max_seconds < base_clamped ? base_clamped : max_seconds;
            int shift = attempt <= 1 ? 0 : (attempt - 1);
            int64 delay = base_clamped;
            for (int i = 0; i < shift; i++) {
                if (delay >= max_clamped / 2)
                    return max_clamped;
                delay *= 2;
            }
            return delay > max_clamped ? max_clamped : delay;
        }

        private static bool valid_kind (string kind) {
            return Regex.match_simple ("^[a-z][a-z0-9_.:-]{0,127}\\z", kind);
        }

        /**
         * Enqueue a durable job on the provided Database connection.
         * Call inside db.transaction(...) alongside business mutations for after-commit durability.
         * Returns the new job id, or null when deduplicated by (kind, idempotency_key).
         */
        public static int64? enqueue (Database db, string kind, string payload,
                                      JobOptions? options = null, int64? now = null)
                                      throws DatabaseError, JobError {
            if (!valid_kind (kind))
                throw new JobError.INVALID_VALUE ("Type de tâche invalide : " + kind);
            if (!payload.validate () || payload.length > MAX_PAYLOAD_BYTES)
                throw new JobError.INVALID_VALUE ("Charge utile de tâche invalide ou trop volumineuse");
            var opts = options ?? new JobOptions ();
            if (opts.max_attempts < 1 || opts.max_attempts > 100 || opts.delay_seconds < 0)
                throw new JobError.INVALID_VALUE ("Options de tentative ou délai invalides");
            string? key = opts.idempotency_key;
            if (key != null && (key == "" || key.length > 255 || !key.validate ()))
                throw new JobError.INVALID_VALUE ("Clé d’idempotence invalide");
            if (opts.correlation_id != null && !Observability.is_valid_correlation_id (opts.correlation_id))
                throw new JobError.INVALID_VALUE ("Identifiant de corrélation invalide");
            string? cid = opts.correlation_id ?? Observability.current_correlation_id ();

            int64 ts = now ?? now_seconds ();
            int64 run_at = opts.run_after ?? (ts + opts.delay_seconds);
            string sql =
                "INSERT INTO vr_jobs (kind, idempotency_key, payload, status, attempts, max_attempts, "
                + "run_after, created_at, updated_at, correlation_id) "
                + "VALUES ($1, $2, $3, 'pending', 0, $4, $5, $6, $6, $7) "
                + "ON CONFLICT (kind, idempotency_key) WHERE idempotency_key IS NOT NULL DO NOTHING "
                + "RETURNING id";
            var rows = db.query (sql, {
                kind, key, payload, opts.max_attempts.to_string (), run_at.to_string (), ts.to_string (), cid
            });
            if (rows.length == 0)
                return null;
            return rows[0].get_integer (0);
        }

        /** Register a handler for a job kind before processing jobs. */
        public void register (string kind, owned JobHandler handler) throws JobError {
            if (!valid_kind (kind))
                throw new JobError.INVALID_VALUE ("Type de tâche invalide : " + kind);
            handlers.insert (kind, new HandlerEntry ((owned) handler));
        }

        /** Transition expired running leases that already reached max_attempts into dead-letter state. */
        public int64 reap_expired (Database db, int64? now = null) throws DatabaseError {
            int64 ts = now ?? now_seconds ();
            string ts_param = db.is_postgres ? "CAST($1 AS BIGINT)" : "CAST($1 AS INTEGER)";
            var rows = db.query (
                "UPDATE vr_jobs SET status = 'dead', locked_by = NULL, locked_until = NULL, "
                + "last_error = COALESCE(last_error, 'Bail expiré après le nombre maximal de tentatives'), "
                + "updated_at = " + ts_param + ", completed_at = " + ts_param
                + " WHERE status = 'running' AND locked_until IS NOT NULL AND locked_until <= " + ts_param
                + " AND attempts >= max_attempts RETURNING id",
                { ts.to_string () });
            if (rows.length > 0) {
                stats_lock.lock ();
                dead_total += rows.length;
                stats_lock.unlock ();
            }
            return rows.length;
        }

        /** Atomically claim the next due job (or reclaim an expired lease) for this worker. */
        public JobRecord? claim_next (Database db, int64? now = null) throws DatabaseError {
            int64 ts = now ?? now_seconds ();
            int64 lease_until = ts + lease_seconds;
            reap_expired (db, ts);

            JobRecord? claimed = null;
            if (db.is_postgres) {
                var rows = db.query (
                    "WITH next_job AS ("
                    + "SELECT id FROM vr_jobs "
                    + "WHERE (status = 'pending' AND run_after <= CAST($1 AS BIGINT)) "
                    + "OR (status = 'running' AND locked_until IS NOT NULL AND locked_until <= CAST($1 AS BIGINT) "
                    + "AND attempts < max_attempts) "
                    + "ORDER BY run_after ASC, id ASC LIMIT 1 FOR UPDATE SKIP LOCKED"
                    + ") UPDATE vr_jobs AS j SET status = 'running', attempts = j.attempts + 1, "
                    + "locked_by = $2, locked_until = CAST($3 AS BIGINT), updated_at = CAST($1 AS BIGINT) "
                    + "FROM next_job WHERE j.id = next_job.id "
                    + "RETURNING j.id, j.kind, j.idempotency_key, j.payload, j.status, j.attempts, "
                    + "j.max_attempts, j.run_after, j.locked_by, j.locked_until, j.last_error, "
                    + "j.created_at, j.updated_at, j.completed_at, j.correlation_id",
                    { ts.to_string (), worker_id, lease_until.to_string () });
                if (rows.length != 0)
                    claimed = JobRecord.from_row (rows[0]);
            } else {
                db.transaction (conn => {
                    var selected = conn.query (
                        "SELECT id FROM vr_jobs "
                        + "WHERE (status = 'pending' AND run_after <= CAST($1 AS INTEGER)) "
                        + "OR (status = 'running' AND locked_until IS NOT NULL AND locked_until <= CAST($1 AS INTEGER) "
                        + "AND attempts < max_attempts) "
                        + "ORDER BY run_after ASC, id ASC LIMIT 1",
                        { ts.to_string () });
                    if (selected.length == 0)
                        return;
                    string id_text = selected[0].get (0);
                    var updated = conn.query (
                        "UPDATE vr_jobs SET status = 'running', attempts = attempts + 1, "
                        + "locked_by = $2, locked_until = CAST($3 AS INTEGER), updated_at = CAST($1 AS INTEGER) "
                        + "WHERE id = CAST($4 AS INTEGER) "
                        + "RETURNING " + SELECT_COLUMNS,
                        { ts.to_string (), worker_id, lease_until.to_string (), id_text });
                    if (updated.length != 0)
                        claimed = JobRecord.from_row (updated[0]);
                });
            }
            if (claimed != null) {
                stats_lock.lock ();
                claimed_total++;
                stats_lock.unlock ();
            }
            return claimed;
        }

        /** Claim and execute at most one due job, updating retry backoff or dead-letter status. */
        public bool process_next (Database db, int64? now = null) throws DatabaseError {
            var job = claim_next (db, now);
            if (job == null)
                return false;

            if (logger != null) {
                logger.debug ("job_queue", "claimed", {
                    "worker", worker_id,
                    "job_id", job.id.to_string (),
                    "kind", job.kind,
                    "attempts", job.attempts.to_string ()
                }, job.correlation_id);
            }

            int64 started = get_monotonic_time ();
            string? failure_message = null;
            var entry = handlers.lookup (job.kind);
            if (entry == null) {
                failure_message = "Type de tâche inconnu : " + job.kind;
            } else {
                string? prev_cid = Observability.current_correlation_id ();
                if (job.correlation_id != null)
                    Observability.set_current_correlation_id (job.correlation_id);
                try {
                    entry.callback (db, job);
                } catch (Error error) {
                    failure_message = error.message;
                } finally {
                    Observability.set_current_correlation_id (prev_cid);
                }
            }
            int64 elapsed = get_monotonic_time () - started;
            int64 finished_at = now ?? now_seconds ();
            string ts_cast = db.is_postgres ? "CAST($1 AS BIGINT)" : "CAST($1 AS INTEGER)";
            string id_cast = db.is_postgres ? "CAST($2 AS BIGINT)" : "CAST($2 AS INTEGER)";

            if (failure_message == null) {
                db.query (
                    "UPDATE vr_jobs SET status = 'succeeded', locked_by = NULL, locked_until = NULL, "
                    + "last_error = NULL, updated_at = " + ts_cast + ", completed_at = " + ts_cast
                    + " WHERE id = " + id_cast + " AND locked_by = $3",
                    { finished_at.to_string (), job.id.to_string (), worker_id });
                stats_lock.lock ();
                succeeded_total++;
                durations.record (elapsed);
                stats_lock.unlock ();
                if (logger != null) {
                    logger.info ("job_queue", "succeeded", {
                        "worker", worker_id,
                        "job_id", job.id.to_string (),
                        "kind", job.kind,
                        "attempts", job.attempts.to_string (),
                        "duration_us", elapsed.to_string ()
                    }, job.correlation_id);
                }
            } else {
                string safe_error = truncate_utf8 (failure_message, MAX_ERROR_BYTES);
                if (job.attempts < job.max_attempts) {
                    int64 backoff = compute_backoff (job.attempts, base_backoff_seconds, max_backoff_seconds);
                    int64 next_run = finished_at + backoff;
                    string next_cast = db.is_postgres ? "CAST($4 AS BIGINT)" : "CAST($4 AS INTEGER)";
                    db.query (
                        "UPDATE vr_jobs SET status = 'pending', run_after = " + next_cast + ", "
                        + "locked_by = NULL, locked_until = NULL, last_error = $5, updated_at = " + ts_cast
                        + " WHERE id = " + id_cast + " AND locked_by = $3",
                        { finished_at.to_string (), job.id.to_string (), worker_id,
                          next_run.to_string (), safe_error });
                    stats_lock.lock ();
                    retried_total++;
                    durations.record (elapsed);
                    stats_lock.unlock ();
                    if (logger != null) {
                        logger.warn ("job_queue", "retried", {
                            "worker", worker_id,
                            "job_id", job.id.to_string (),
                            "kind", job.kind,
                            "attempts", job.attempts.to_string (),
                            "backoff_s", backoff.to_string (),
                            "duration_us", elapsed.to_string (),
                            "error", safe_error
                        }, job.correlation_id);
                    }
                } else {
                    db.query (
                        "UPDATE vr_jobs SET status = 'dead', locked_by = NULL, locked_until = NULL, "
                        + "last_error = $4, updated_at = " + ts_cast + ", completed_at = " + ts_cast
                        + " WHERE id = " + id_cast + " AND locked_by = $3",
                        { finished_at.to_string (), job.id.to_string (), worker_id, safe_error });
                    stats_lock.lock ();
                    dead_total++;
                    durations.record (elapsed);
                    stats_lock.unlock ();
                    if (logger != null) {
                        logger.error ("job_queue", "dead", {
                            "worker", worker_id,
                            "job_id", job.id.to_string (),
                            "kind", job.kind,
                            "attempts", job.attempts.to_string (),
                            "duration_us", elapsed.to_string (),
                            "error", safe_error
                        }, job.correlation_id);
                    }
                }
            }
            return true;
        }

        /** Drain up to max_jobs currently due jobs synchronously. Returns the number processed. */
        public int drain (Database db, int max_jobs = 100, int64? now = null) throws DatabaseError {
            int processed = 0;
            while (processed < max_jobs && process_next (db, now))
                processed++;
            return processed;
        }

        /**
         * Start periodic non-blocking background polling on the server's MainContext via DatabaseExecutor.
         * Handlers executed by this worker must be thread-safe.
         */
        public void start (Database db, DatabaseExecutor executor, uint poll_interval_ms = 250) {
            return_if_fail (poll_interval_ms >= 10);
            stop ();
            poll_database = db;
            poll_executor = executor;
            polling_stopped = false;
            polling_busy = false;
            poll_source = new TimeoutSource (poll_interval_ms);
            poll_source.set_callback (() => {
                dispatch_poll ();
                return polling_stopped ? Source.REMOVE : Source.CONTINUE;
            });
            poll_source.attach (executor.context);
        }

        /** Stop background polling started with start(). */
        public void stop () {
            polling_stopped = true;
            if (poll_source != null) {
                poll_source.destroy ();
                poll_source = null;
            }
            poll_database = null;
            poll_executor = null;
        }

        private void dispatch_poll () {
            if (polling_stopped || polling_busy || poll_database == null || poll_executor == null)
                return;
            polling_busy = true;
            var job = new DatabaseJob (poll_executor, poll_database, conn => {
                bool ran = process_next (conn);
                return new PollResult (ran);
            }, (result, error) => {
                polling_busy = false;
                if (error != null) {
                    warning ("File de tâches : %s", error.message);
                    return;
                }
                var poll = result as PollResult;
                if (!polling_stopped && poll != null && poll.processed)
                    dispatch_poll ();
            });
            if (poll_executor.submit (job) != DatabaseAdmission.ACCEPTED)
                polling_busy = false;
        }

        private class PollResult : Object {
            public bool processed;
            public PollResult (bool processed) { this.processed = processed; }
        }

        public static JobRecord? find (Database db, int64 id) throws DatabaseError {
            if (id <= 0)
                return null;
            var rows = db.query ("SELECT " + SELECT_COLUMNS + " FROM vr_jobs WHERE id = $1", { id.to_string () });
            return rows.length == 0 ? null : JobRecord.from_row (rows[0]);
        }

        public static JobRecord? find_by_key (Database db, string kind, string idempotency_key)
                                              throws DatabaseError {
            var rows = db.query (
                "SELECT " + SELECT_COLUMNS + " FROM vr_jobs WHERE kind = $1 AND idempotency_key = $2",
                { kind, idempotency_key });
            return rows.length == 0 ? null : JobRecord.from_row (rows[0]);
        }

        /** Find durable jobs associated with a propagated correlation identifier. */
        public static GenericArray<JobRecord> find_by_correlation (Database db, string correlation_id,
                                                                   int limit = 100) throws DatabaseError {
            if (limit < 1 || limit > 1000)
                throw new DatabaseError.INVALID_VALUE ("Pagination invalide");
            var rows = db.query (
                "SELECT " + SELECT_COLUMNS + " FROM vr_jobs WHERE correlation_id = $1 "
                + "ORDER BY id ASC LIMIT $2",
                { correlation_id, limit.to_string () });
            var result = new GenericArray<JobRecord> ();
            for (uint i = 0; i < rows.length; i++)
                result.add (JobRecord.from_row (rows[i]));
            return result;
        }

        public static GenericArray<JobRecord> list (Database db, JobStatus? status = null,
                                                    string? kind = null, int limit = 100, int offset = 0)
                                                    throws DatabaseError {
            if (limit < 1 || limit > 1000 || offset < 0)
                throw new DatabaseError.INVALID_VALUE ("Pagination invalide");
            var where = new StringBuilder ();
            string?[] params = {};
            if (status != null) {
                params += status.to_sql ();
                where.append (" WHERE status = $%d".printf (params.length));
            }
            if (kind != null) {
                params += kind;
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append ("kind = $%d".printf (params.length));
            }
            params += limit.to_string ();
            int lim_idx = params.length;
            params += offset.to_string ();
            int off_idx = params.length;
            var rows = db.query ("SELECT " + SELECT_COLUMNS + " FROM vr_jobs" + where.str
                + " ORDER BY id ASC LIMIT $%d OFFSET $%d".printf (lim_idx, off_idx), params);
            var result = new GenericArray<JobRecord> ();
            for (uint i = 0; i < rows.length; i++)
                result.add (JobRecord.from_row (rows[i]));
            return result;
        }

        /** Requeue a dead-letter job for fresh execution. Returns true if the job existed and was dead. */
        public static bool retry_dead (Database db, int64 id, int64? now = null) throws DatabaseError {
            if (id <= 0)
                return false;
            int64 ts = now ?? now_seconds ();
            string ts_cast = db.is_postgres ? "CAST($1 AS BIGINT)" : "CAST($1 AS INTEGER)";
            string id_cast = db.is_postgres ? "CAST($2 AS BIGINT)" : "CAST($2 AS INTEGER)";
            return db.query (
                "UPDATE vr_jobs SET status = 'pending', attempts = 0, run_after = " + ts_cast + ", "
                + "locked_by = NULL, locked_until = NULL, last_error = NULL, completed_at = NULL, "
                + "updated_at = " + ts_cast + " WHERE id = " + id_cast + " AND status = 'dead' RETURNING id",
                { ts.to_string (), id.to_string () }).length == 1;
        }

        /** Remove succeeded jobs completed at or before (now - older_than_seconds). */
        public static int64 purge_completed (Database db, int64 older_than_seconds, int64? now = null)
                                             throws DatabaseError {
            if (older_than_seconds < 0)
                throw new DatabaseError.INVALID_VALUE ("Durée de rétention invalide");
            int64 cutoff = (now ?? now_seconds ()) - older_than_seconds;
            string cutoff_cast = db.is_postgres ? "CAST($1 AS BIGINT)" : "CAST($1 AS INTEGER)";
            return db.query (
                "DELETE FROM vr_jobs WHERE status = 'succeeded' AND completed_at IS NOT NULL "
                + "AND completed_at <= " + cutoff_cast + " RETURNING id",
                { cutoff.to_string () }).length;
        }

        /** Prometheus text-format gauges for current SQL queue counts by status. */
        public static string format_queue_metrics (Database db) throws DatabaseError {
            var output = new StringBuilder ();
            append_queue_metrics (output, db);
            return output.str;
        }

        /** Prometheus text-format metrics for this worker, optionally including live SQL queue gauges. */
        public string format_metrics (Database? db = null) throws DatabaseError {
            var output = new StringBuilder ();
            stats_lock.lock ();
            output.append ("# TYPE vr_jobs_claimed_total counter\n");
            output.append_printf ("vr_jobs_claimed_total{worker=\"%s\"} %" + uint64.FORMAT + "\n",
                worker_id, claimed_total);
            output.append ("# TYPE vr_jobs_succeeded_total counter\n");
            output.append_printf ("vr_jobs_succeeded_total{worker=\"%s\"} %" + uint64.FORMAT + "\n",
                worker_id, succeeded_total);
            output.append ("# TYPE vr_jobs_retried_total counter\n");
            output.append_printf ("vr_jobs_retried_total{worker=\"%s\"} %" + uint64.FORMAT + "\n",
                worker_id, retried_total);
            output.append ("# TYPE vr_jobs_dead_total counter\n");
            output.append_printf ("vr_jobs_dead_total{worker=\"%s\"} %" + uint64.FORMAT + "\n",
                worker_id, dead_total);
            durations.append_metrics (output, "vr_jobs_duration_microseconds",
                "worker=\"%s\"".printf (worker_id));
            stats_lock.unlock ();
            if (db != null)
                append_queue_metrics (output, db);
            return output.str;
        }

        private static void append_queue_metrics (StringBuilder output, Database db) throws DatabaseError {
            var counts = new HashTable<string, int64?> (str_hash, str_equal);
            var rows = db.query ("SELECT status, COUNT(*) FROM vr_jobs GROUP BY status");
            for (uint i = 0; i < rows.length; i++) {
                string? st = rows[i].get (0);
                if (st != null)
                    counts.insert (st, rows[i].get_integer (1) ?? 0);
            }
            output.append ("# TYPE vr_jobs_queue_size gauge\n");
            string[] statuses = { "pending", "running", "succeeded", "dead" };
            foreach (string st in statuses) {
                int64? count = counts.lookup (st);
                int64 value = count ?? 0;
                output.append_printf ("vr_jobs_queue_size{status=\"%s\"} %" + int64.FORMAT + "\n",
                    st, value);
            }
        }

        private static string truncate_utf8 (string text, int max_bytes) {
            string valid = text.validate () ? text : "Erreur d’exécution";
            if (valid.length <= max_bytes)
                return valid;
            int end = max_bytes;
            while (end > 0 && (valid[end] & 0xc0) == 0x80)
                end--;
            return valid.substring (0, end);
        }
    }
}
