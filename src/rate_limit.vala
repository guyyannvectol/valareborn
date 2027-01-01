namespace ValaReborn {
    /**
     * Result of a single rate-limit quota evaluation.
     */
    public class RateLimitDecision : Object {
        public bool allowed { get; private set; }
        public uint limit { get; private set; }
        public uint remaining { get; private set; }
        public uint retry_after_seconds { get; private set; }
        public uint reset_after_seconds { get; private set; }

        internal RateLimitDecision (bool allowed, uint limit, uint remaining,
                                    uint retry_after_seconds, uint reset_after_seconds) {
            this.allowed = allowed;
            this.limit = limit;
            this.remaining = remaining;
            this.retry_after_seconds = retry_after_seconds;
            this.reset_after_seconds = reset_after_seconds;
        }
    }

    /** Custom bucket key extractor for RateLimiter.middleware. */
    public delegate string RateLimitKeyFunc (HttpRequest request);

    /**
     * Lightweight fixed-window rate limiter supporting both bounded in-memory
     * storage (mono-instance) and atomic Redis counters (multi-instance).
     */
    public class RateLimiter : Object {
        private class Bucket : Object {
            public uint count;
            public int64 expires_at_us;
        }

        public uint max_requests { get; private set; }
        public uint window_seconds { get; private set; }
        public string key_prefix { get; private set; }
        public uint max_entries { get; set; default = 10000; }
        public bool fail_open { get; set; default = false; }
        public bool trust_forwarded_for { get; set; default = false; }
        public TrustedProxies? trusted_proxies { get; set; }
        public StructuredLogger? logger { get; set; }

        private RedisClient? redis;
        // GLib provides pointer-width atomic addition on both supported 64-bit targets.
        [CCode (cname = "g_atomic_pointer_add", cheader_filename = "glib.h")]
        private static extern ssize_t atomic_add (void** counter, ssize_t delta);
        private void* allowed_count;
        private void* rejected_count;
        public uint64 allowed_total { get { return (uint64) (size_t) AtomicPointer.get (&allowed_count); } }
        public uint64 rejected_total { get { return (uint64) (size_t) AtomicPointer.get (&rejected_count); } }
        private Mutex mutex;
        private HashTable<string, Bucket> buckets =
            new HashTable<string, Bucket> (str_hash, str_equal);

        public RateLimiter (uint max_requests, uint window_seconds,
                            RedisClient? redis = null,
                            string key_prefix = "vr:ratelimit:") {
            this.max_requests = max_requests > 0 ? max_requests : 1;
            this.window_seconds = window_seconds > 0 ? window_seconds : 1;
            this.redis = redis;
            this.key_prefix = key_prefix != "" ? key_prefix : "vr:ratelimit:";
        }

        /** Consume one unit for the given key and return the resulting quota decision. */
        public RateLimitDecision check (string key) {
            string safe_key = sanitize_key (key);
            var decision = redis != null ? check_redis (safe_key) : check_local (safe_key);
            atomic_add (decision.allowed ? &allowed_count : &rejected_count, 1);
            return decision;
        }

        /** Reset the counter for a specific key (local memory or Redis). */
        public void reset (string key) {
            string safe_key = sanitize_key (key);
            if (redis != null) {
                try {
                    redis.rate_limit_reset (key_prefix + safe_key);
                } catch (Error error) {
                }
                return;
            }
            mutex.lock ();
            buckets.remove (safe_key);
            mutex.unlock ();
        }

        /** Clear all in-memory buckets (local mode). */
        public void clear () {
            mutex.lock ();
            buckets.remove_all ();
            mutex.unlock ();
        }

        /**
         * Derive a default client identity key: authenticated principal identifier when
         * present, first X-Forwarded-For hop when trust_forwarded_for is enabled,
         * or the peer remote IP address otherwise.
         */
        public string default_client_key (HttpRequest request) {
            if (request.principal != null && request.principal.identifier != "")
                return "actor:" + request.principal.identifier;
            return client_key_for_message (request.message);
        }

        internal string client_key_for_message (Soup.ServerMessage message) {
            if (trusted_proxies != null)
                return "ip:" + trusted_proxies.resolve_client_ip (message);
            if (trust_forwarded_for) {
                string? forwarded = message.get_request_headers ().get_one ("X-Forwarded-For");
                if (forwarded != null) {
                    string first = forwarded.split (",", 2)[0].strip ();
                    if (first != "" && first.length <= 64)
                        return "ip:" + first;
                }
            }
            string? host = message.get_remote_host ();
            return "ip:" + (host != null && host != "" ? host : "unknown");
        }

        /**
         * Build an HttpMiddleware enforcing this limiter. Sets X-RateLimit-* headers
         * on all requests and responds HTTP 429 + Retry-After when the quota is exceeded.
         */
        public HttpMiddleware middleware (string? scope = null, owned RateLimitKeyFunc? key_func = null) {
            string prefix = (scope != null && scope != "") ? (scope + ":") : "";
            RateLimitKeyFunc? extractor = (owned) key_func;
            return (request) => {
                string identity = extractor != null ? extractor (request) : default_client_key (request);
                string bucket_key = prefix + identity;
                var decision = check (bucket_key);

                var resp_headers = request.message.get_response_headers ();
                resp_headers.replace ("X-RateLimit-Limit", decision.limit.to_string ());
                resp_headers.replace ("X-RateLimit-Remaining", decision.remaining.to_string ());
                resp_headers.replace ("X-RateLimit-Reset", decision.reset_after_seconds.to_string ());

                if (!decision.allowed) {
                    resp_headers.replace ("Retry-After", decision.retry_after_seconds.to_string ());
                    if (logger != null) {
                        logger.warn ("rate_limit", "rejected", {
                            "scope", scope ?? "default",
                            "limit", decision.limit.to_string (),
                            "retry_after", decision.retry_after_seconds.to_string ()
                        }, request.correlation_id);
                    }
                    string? accept = request.message.get_request_headers ().get_one ("Accept");
                    if (accept != null && "application/json" in accept) {
                        request.respond (429, "application/json; charset=utf-8",
                            "{\"error\":\"Trop de requêtes\",\"retry_after\":%u}".printf (decision.retry_after_seconds));
                    } else {
                        request.respond (429, "text/plain; charset=utf-8",
                            "Trop de requêtes. Réessayez dans %u s.".printf (decision.retry_after_seconds));
                    }
                    return false;
                }
                return true;
            };
        }

        private RateLimitDecision check_local (string key) {
            int64 now = get_monotonic_time ();
            int64 window_us = (int64) window_seconds * 1000000;

            mutex.lock ();
            unowned Bucket? bucket = buckets.lookup (key);
            if (bucket == null || bucket.expires_at_us <= now) {
                if (bucket == null && buckets.size () >= max_entries)
                    evict_locked (now);
                var fresh = new Bucket ();
                fresh.count = 1;
                fresh.expires_at_us = now + window_us;
                buckets.insert (key, fresh);
                mutex.unlock ();
                return new RateLimitDecision (
                    true, max_requests,
                    max_requests > 1 ? max_requests - 1 : 0,
                    0, window_seconds
                );
            }

            bucket.count++;
            uint count = bucket.count;
            int64 remaining_us = bucket.expires_at_us - now;
            mutex.unlock ();

            uint reset_s = remaining_us > 0 ? (uint) ((remaining_us + 999999) / 1000000) : 1;
            if (count > max_requests)
                return new RateLimitDecision (false, max_requests, 0, reset_s, reset_s);
            return new RateLimitDecision (true, max_requests, max_requests - count, 0, reset_s);
        }

        private void evict_locked (int64 now) {
            var expired = new GenericArray<string> ();
            string? oldest_key = null;
            int64 oldest_expiry = int64.MAX;
            buckets.foreach ((k, b) => {
                if (b.expires_at_us <= now) {
                    expired.add (k);
                } else if (b.expires_at_us < oldest_expiry) {
                    oldest_expiry = b.expires_at_us;
                    oldest_key = k;
                }
            });
            for (uint i = 0; i < expired.length; i++)
                buckets.remove (expired[i]);
            if (buckets.size () >= max_entries && oldest_key != null)
                buckets.remove (oldest_key);
        }

        private RateLimitDecision check_redis (string key) {
            try {
                int64 ttl = 0;
                int64 count = redis.rate_limit_increment (key_prefix + key, window_seconds, out ttl);
                uint reset_s = ttl > 0 ? (uint) ttl : window_seconds;
                if (count > (int64) max_requests)
                    return new RateLimitDecision (false, max_requests, 0, reset_s, reset_s);
                uint remaining = (uint) ((int64) max_requests - count);
                return new RateLimitDecision (true, max_requests, remaining, 0, reset_s);
            } catch (Error error) {
                if (logger != null) {
                    logger.error ("rate_limit", "redis_error", {
                        "message", error.message,
                        "fail_open", fail_open ? "true" : "false"
                    });
                }
                if (fail_open)
                    return new RateLimitDecision (true, max_requests, max_requests, 0, window_seconds);
                return new RateLimitDecision (false, max_requests, 0, window_seconds, window_seconds);
            }
        }

        private static string sanitize_key (string raw) {
            string cleaned = raw.strip ();
            if (cleaned == "")
                return "anonymous";
            if (cleaned.length > 160)
                cleaned = cleaned.substring (0, 160);
            var sb = new StringBuilder ();
            for (int i = 0; i < cleaned.length; i++) {
                char c = cleaned[i];
                if (c >= 0x21 && c <= 0x7e)
                    sb.append_c (c);
                else
                    sb.append_c ('_');
            }
            return sb.str;
        }
    }
}
