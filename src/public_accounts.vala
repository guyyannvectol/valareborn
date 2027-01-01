namespace ValaReborn {
    public class PublicAccountSession : Object {
        public string email { get; private set; }
        public bool email_verified { get; private set; }

        internal PublicAccountSession (string email, bool email_verified) {
            this.email = email;
            this.email_verified = email_verified;
        }
    }

    /** Public identities, independent of the accounts and permissions of the admin. */
    public class PublicAccountStore : Object {
        public const int SESSION_SECONDS = 8 * 60 * 60;
        public const int VERIFICATION_SECONDS = 24 * 60 * 60;
        public const int RESET_SECONDS = 30 * 60;
        private const int RESEND_SECONDS = 60;
        private Database database;

        public PublicAccountStore (Database database) {
            this.database = database;
        }

        /** Append this migration to the application's history at its next version. */
        public static Migration migration (int version) {
            return new Migration (version, {
                "CREATE TABLE vr_public_accounts (email TEXT NOT NULL PRIMARY KEY, password_hash TEXT NOT NULL, "
                    + "email_verified SMALLINT NOT NULL DEFAULT 0 CHECK (email_verified IN (0, 1)), "
                    + "credential_version BIGINT NOT NULL DEFAULT 0, "
                    + "verification_hash TEXT UNIQUE, verification_expires BIGINT, "
                    + "reset_hash TEXT UNIQUE, reset_expires BIGINT)",
                "CREATE TABLE vr_public_sessions (token_hash TEXT NOT NULL PRIMARY KEY, "
                    + "email TEXT NOT NULL REFERENCES vr_public_accounts (email) ON DELETE CASCADE, "
                    + "credential_version BIGINT NOT NULL, expires_at BIGINT NOT NULL)",
                "CREATE INDEX vr_public_sessions_expiry ON vr_public_sessions (expires_at)"
            });
        }

        /** Returns false if the address is already registered. */
        public bool register (string email, string password) throws DatabaseError, AuthError {
            string? normalized = normalize_email (email);
            if (normalized == null)
                throw new AuthError.INVALID_VALUE ("Adresse e-mail invalide");
            string hash = new_password_hash (password);
            return database.query ("INSERT INTO vr_public_accounts (email, password_hash) VALUES ($1, $2) "
                + "ON CONFLICT DO NOTHING RETURNING email", { normalized, hash }).length != 0;
        }

        /** Creates a fresh session; applications may require a verified address to grant access. */
        public string? sign_in (string email, string password) throws DatabaseError, AuthError {
            string? normalized = normalize_email (email);
            var rows = database.query ("SELECT password_hash, credential_version FROM vr_public_accounts "
                + "WHERE email = $1", { normalized });
            if (!check_password (password, rows.length == 0 ? null : rows[0].get (0)) || rows.length == 0)
                return null;
            string token = random_token ();
            int64 now = now_seconds ();
            database.query ("DELETE FROM vr_public_sessions WHERE expires_at <= $1", { now.to_string () });
            // Retain the version of the checked password. A concurrent reset invalidates this session as well.
            database.query ("INSERT INTO vr_public_sessions (token_hash, email, credential_version, expires_at) "
                + "VALUES ($1, $2, $3, $4)", { token_hash (token), normalized, rows[0].get (1),
                    (now + SESSION_SECONDS).to_string () });
            return token;
        }

        public PublicAccountSession? find_session (string? token) throws DatabaseError {
            return lookup_session (token, false);
        }

        /** Inside a transaction, serialize the operation with logout and password reset. */
        public PublicAccountSession? lock_session (string? token) throws DatabaseError {
            return lookup_session (token, true);
        }

        private PublicAccountSession? lookup_session (string? token, bool locking) throws DatabaseError {
            if (!valid_token (token))
                return null;
            var rows = database.query ("SELECT a.email, a.email_verified FROM vr_public_sessions s "
                + "JOIN vr_public_accounts a ON a.email = s.email AND a.credential_version = s.credential_version "
                + "WHERE s.token_hash = $1 AND s.expires_at > $2"
                + (locking && database.is_postgres ? " FOR UPDATE OF a, s" : ""),
                { token_hash (token), now_seconds ().to_string () });
            return rows.length == 0 ? null : new PublicAccountSession (rows[0].get (0), rows[0].get_boolean (1) == true);
        }

        public void sign_out (string? token) throws DatabaseError {
            if (valid_token (token))
                database.query ("DELETE FROM vr_public_sessions WHERE token_hash = $1", { token_hash (token) });
        }

        /** List non-expired valid sessions for email without exposing bearer tokens or token hashes. */
        public GenericArray<SessionInfo> list_sessions (string email, string? current_token = null)
                                                        throws DatabaseError {
            var result = new GenericArray<SessionInfo> ();
            string? normalized = normalize_email (email);
            if (normalized == null)
                return result;
            string? current_hash = valid_token (current_token) ? token_hash (current_token) : null;
            var rows = database.query (
                "SELECT s.token_hash, s.expires_at FROM vr_public_sessions s "
                + "JOIN vr_public_accounts a ON a.email = s.email AND a.credential_version = s.credential_version "
                + "WHERE s.email = $1 AND s.expires_at > $2 ORDER BY s.expires_at DESC, s.token_hash ASC",
                { normalized, now_seconds ().to_string () });
            for (uint i = 0; i < rows.length; i++) {
                string hash = rows[i].get (0);
                int64 exp = rows[i].get_integer (1) ?? 0;
                int64 created = int64.max (0, exp - SESSION_SECONDS);
                bool is_cur = current_hash != null && secure_equal (hash, current_hash);
                result.add (new SessionInfo (session_id_for_hash (hash), normalized, created, exp, is_cur));
            }
            return result;
        }

        /** Revoke one active session belonging to email using its opaque SessionInfo.id. */
        public bool revoke_session (string email, string session_id) throws DatabaseError {
            string? normalized = normalize_email (email);
            if (normalized == null || !valid_session_id (session_id))
                return false;
            var rows = database.query (
                "SELECT s.token_hash FROM vr_public_sessions s "
                + "JOIN vr_public_accounts a ON a.email = s.email AND a.credential_version = s.credential_version "
                + "WHERE s.email = $1 AND s.expires_at > $2",
                { normalized, now_seconds ().to_string () });
            for (uint i = 0; i < rows.length; i++) {
                string hash = rows[i].get (0);
                if (secure_equal (session_id_for_hash (hash), session_id)) {
                    return database.query (
                        "DELETE FROM vr_public_sessions WHERE token_hash = $1 AND email = $2 RETURNING token_hash",
                        { hash, normalized }).length != 0;
                }
            }
            return false;
        }

        /** Revoke all other active sessions for the account owning current_token, keeping current_token valid. */
        public int revoke_other_sessions (string current_token) throws DatabaseError {
            if (!valid_token (current_token))
                return 0;
            string current_hash = token_hash (current_token);
            string now = now_seconds ().to_string ();
            var owner = database.query (
                "SELECT s.email, s.credential_version FROM vr_public_sessions s "
                + "JOIN vr_public_accounts a ON a.email = s.email AND a.credential_version = s.credential_version "
                + "WHERE s.token_hash = $1 AND s.expires_at > $2",
                { current_hash, now });
            if (owner.length == 0)
                return 0;
            string email = owner[0].get (0);
            string cred_version = owner[0].get (1);
            database.query (
                "DELETE FROM vr_public_sessions WHERE email = $1 AND (expires_at <= $2 OR credential_version <> $3)",
                { email, now, cred_version });
            var deleted = database.query (
                "DELETE FROM vr_public_sessions WHERE email = $1 AND token_hash <> $2 RETURNING token_hash",
                { email, current_hash });
            return (int) deleted.length;
        }

        /** Issue a verification code for the account in this session. Deliver it privately to its email. */
        public string? issue_verification (string? session_token) throws DatabaseError, AuthError {
            if (!valid_token (session_token))
                return null;
            string code = random_token ();
            int64 now = now_seconds ();
            var rows = database.query ("UPDATE vr_public_accounts SET verification_hash = $1, verification_expires = $2 "
                + "WHERE email_verified = 0 AND (verification_expires IS NULL OR verification_expires <= $3) "
                + "AND EXISTS (SELECT 1 FROM vr_public_sessions s WHERE s.token_hash = $4 AND s.expires_at > $5 "
                + "AND s.email = vr_public_accounts.email AND s.credential_version = vr_public_accounts.credential_version) "
                + "RETURNING email", { token_hash (code), (now + VERIFICATION_SECONDS).to_string (),
                    (now + VERIFICATION_SECONDS - RESEND_SECONDS).to_string (), token_hash (session_token),
                    now.to_string () });
            return rows.length == 0 ? null : code;
        }

        /** Confirm the address only from a session of the account that requested the code. */
        public bool verify_email (string? session_token, string code) throws DatabaseError {
            if (!valid_token (session_token) || !valid_token (code))
                return false;
            return database.query ("UPDATE vr_public_accounts "
                + "SET email_verified = 1, verification_hash = NULL, verification_expires = NULL "
                + "WHERE verification_hash = $1 AND verification_expires > $2 "
                + "AND EXISTS (SELECT 1 FROM vr_public_sessions s WHERE s.token_hash = $3 AND s.expires_at > $2 "
                + "AND s.email = vr_public_accounts.email AND s.credential_version = vr_public_accounts.credential_version) "
                + "RETURNING email", { token_hash (code), now_seconds ().to_string (), token_hash (session_token) })
                .length != 0;
        }

        /** Issue a reset code for a verified address. Null also covers the resend cooldown. */
        public string? issue_reset (string email) throws DatabaseError, AuthError {
            string? normalized = normalize_email (email);
            if (normalized == null)
                return null;
            string code = random_token ();
            int64 now = now_seconds ();
            var rows = database.query ("UPDATE vr_public_accounts SET reset_hash = $1, reset_expires = $2 "
                + "WHERE email = $3 AND email_verified = 1 AND (reset_expires IS NULL OR reset_expires <= $4) "
                + "RETURNING email", { token_hash (code), (now + RESET_SECONDS).to_string (), normalized,
                    (now + RESET_SECONDS - RESEND_SECONDS).to_string () });
            return rows.length == 0 ? null : code;
        }

        /** Consume the code and invalidate all previous sessions in a single update. */
        public bool reset_password (string code, string password) throws DatabaseError, AuthError {
            if (!valid_token (code))
                return false;
            string hash = new_password_hash (password);
            return database.query ("UPDATE vr_public_accounts SET password_hash = $1, reset_hash = NULL, "
                + "reset_expires = NULL, credential_version = credential_version + 1 "
                + "WHERE reset_hash = $2 AND reset_expires > $3 RETURNING email",
                { hash, token_hash (code), now_seconds ().to_string () }).length != 0;
        }

        /** The built-in policy accepts ASCII mailbox addresses, case-insensitive in both parts. */
        public static string? normalize_email (string email) {
            string address = email.strip ().ascii_down ();
            var parts = address.split ("@", 2);
            if (address.length > 254 || parts.length != 2 || parts[0].length > 64
                || !Regex.match_simple ("^[a-z0-9_+%-]+(?:\\.[a-z0-9_+%-]+)*\\z", parts[0])
                || !Regex.match_simple ("^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+"
                    + "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\z", parts[1]))
                return null;
            return address;
        }
    }

    /** Cookie and form helpers for applications that render their own account pages. */
    public class PublicAccountHttp : Object {
        private const string SESSION_COOKIE = "vr_public_session";
        private const string CSRF_COOKIE = "vr_public_csrf";

        private PublicAccountHttp () {}

        /** Apply to each form and session-dependent response, including redirects and errors. */
        public static void private_response (Soup.ServerMessage message) {
            var headers = message.get_response_headers ();
            headers.replace ("Cache-Control", "no-store");
            headers.replace ("X-Frame-Options", "DENY");
        }

        /**
         * Check an optional RateLimiter for a sensitive public-account action (login, register, reset).
         * Sets X-RateLimit-* headers; when denied, sets Retry-After, responds HTTP 429 and returns false.
         */
        public static bool check_rate_limit (Soup.ServerMessage message, RateLimiter? limiter,
                                             string action = "public-account") {
            if (limiter == null)
                return true;
            string safe_action = action.strip () != "" ? action.strip () : "public-account";
            var decision = limiter.check (safe_action + ":" + limiter.client_key_for_message (message));
            var resp_headers = message.get_response_headers ();
            resp_headers.replace ("X-RateLimit-Limit", decision.limit.to_string ());
            resp_headers.replace ("X-RateLimit-Remaining", decision.remaining.to_string ());
            resp_headers.replace ("X-RateLimit-Reset", decision.reset_after_seconds.to_string ());
            if (!decision.allowed) {
                resp_headers.replace ("Retry-After", decision.retry_after_seconds.to_string ());
                if (limiter.logger != null) {
                    limiter.logger.warn ("public_accounts", "rate_limited", {
                        "action", safe_action,
                        "limit", decision.limit.to_string (),
                        "retry_after", decision.retry_after_seconds.to_string ()
                    }, Observability.correlation_id_for (message));
                }
                private_response (message);
                Application.respond (message, 429, "text/plain; charset=utf-8",
                    "Trop de tentatives. Réessayez dans %u s.".printf (decision.retry_after_seconds));
                return false;
            }
            return true;
        }

        /** Embed as the value of a hidden input named csrf. */
        public static string form_token (Application app, Soup.ServerMessage message) throws AuthError {
            string? token = read_cookie (message, CSRF_COOKIE);
            if (!valid_token (token)) {
                token = random_token ();
                set_cookie (app, message, CSRF_COOKIE, token, "/", PublicAccountStore.SESSION_SECONDS);
            }
            return token;
        }

        /** Accept only an origin-checked POST with the matching form token. Sets status on failure. */
        public static FormData? read_form (Application app, Soup.ServerMessage message) {
            if (message.get_method () != "POST") {
                message.get_response_headers ().replace ("Allow", "POST");
                message.set_status (405, null);
                return null;
            }
            if (!app.same_origin (message)) {
                message.set_status (403, null);
                return null;
            }
            uint status;
            var form = FormData.read (message, out status);
            if (form == null) {
                message.set_status (status, null);
                return null;
            }
            string? token = read_cookie (message, CSRF_COOKIE);
            if (!valid_token (token) || !secure_equal (form.lookup ("csrf"), token)) {
                message.set_status (403, null);
                return null;
            }
            return form;
        }

        public static string? session_token (Soup.ServerMessage message) {
            return read_cookie (message, SESSION_COOKIE);
        }

        /** Pass a token returned by the store, or null to clear the cookie. */
        public static void set_session (Application app, Soup.ServerMessage message, string? token) {
            return_if_fail (token == null || valid_token (token));
            set_cookie (app, message, SESSION_COOKIE, token ?? "", "/", token == null ? 0
                : PublicAccountStore.SESSION_SECONDS);
            // Forms left open in another tab must not follow a change of identity.
            set_cookie (app, message, CSRF_COOKIE, "", "/", 0);
        }
    }
}
