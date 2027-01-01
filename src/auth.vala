namespace ValaReborn {
    public errordomain AuthError {
        INVALID_VALUE,
        CONFLICT,
        CRYPTO
    }

    /** Safe metadata describing an active session; never exposes the bearer token or its hash. */
    public class SessionInfo : Object {
        public string id { get; private set; }
        public string account { get; private set; }
        public int64 created_at { get; private set; }
        public int64 expires_at { get; private set; }
        public bool is_current { get; private set; }

        internal SessionInfo (string id, string account, int64 created_at, int64 expires_at, bool is_current) {
            this.id = id;
            this.account = account;
            this.created_at = created_at;
            this.expires_at = expires_at;
            this.is_current = is_current;
        }
    }

    public class AccountSession : Object {
        public string username { get; private set; }
        public string csrf_token { get; private set; }
        private bool superuser;
        internal bool is_superuser { get { return superuser; } }
        private GenericSet<string> permissions = new GenericSet<string> (str_hash, str_equal);

        internal AccountSession (string username, string csrf_token, bool superuser, GenericArray<Row> grants) {
            this.username = username;
            this.csrf_token = csrf_token;
            this.superuser = superuser;
            foreach (var grant in grants)
                permissions.add (grant.get (0));
        }

        public bool allows (string permission) {
            return superuser || permissions.contains (permission);
        }
    }

    public class AuthStore : Object {
        public const int SESSION_SECONDS = 8 * 60 * 60;
        internal Database database { get; private set; }
        internal bool groups_enabled { get; private set; }

        public AuthStore (Database database) {
            this.database = database;
        }

        public AuthStore.with_groups (Database database) {
            this (database);
            groups_enabled = true;
        }

        internal static AuthStore configured (Database db, bool groups) {
            return groups ? new AuthStore.with_groups (db) : new AuthStore (db);
        }

        /** Initial auth schema; keep its SQL stable once published. */
        public static Migration migration (int version) {
            return new Migration (version, {
                "CREATE TABLE vr_accounts (username TEXT NOT NULL PRIMARY KEY, password_hash TEXT NOT NULL, "
                    + "superuser SMALLINT NOT NULL CHECK (superuser IN (0, 1)))",
                // Allow exactly one successful bootstrap, including across concurrent CLI invocations.
                "CREATE UNIQUE INDEX vr_accounts_bootstrap ON vr_accounts (superuser) WHERE superuser = 1",
                "CREATE TABLE vr_permissions (username TEXT NOT NULL REFERENCES vr_accounts (username) ON DELETE CASCADE, "
                    + "permission TEXT NOT NULL, PRIMARY KEY (username, permission))",
                "CREATE TABLE vr_sessions (token_hash TEXT NOT NULL PRIMARY KEY, "
                    + "username TEXT NOT NULL REFERENCES vr_accounts (username) ON DELETE CASCADE, "
                    + "csrf_token TEXT NOT NULL, expires_at BIGINT NOT NULL)",
                "CREATE INDEX vr_sessions_expiry ON vr_sessions (expires_at)",
                "CREATE INDEX vr_sessions_username ON vr_sessions (username)"
            });
        }

        public void bootstrap_admin (string username, string password) throws DatabaseError, AuthError {
            insert_account (username, password, true);
        }

        public void create_account (string username, string password) throws DatabaseError, AuthError {
            insert_account (username, password, false);
        }

        private void insert_account (string username, string password, bool superuser)
                                     throws DatabaseError, AuthError {
            if (!valid_username (username))
                throw new AuthError.INVALID_VALUE ("Identifiant invalide (1 à 64 caractères ; commencer par une lettre ASCII ou un chiffre, puis utiliser aussi . _ -)");
            var hash = new_password_hash (password);
            var rows = database.query ("INSERT INTO vr_accounts (username, password_hash, superuser) "
                + "VALUES ($1, $2, $3) ON CONFLICT DO NOTHING RETURNING username",
                { username, hash, superuser ? "1" : "0" });
            if (rows.length == 0)
                throw new AuthError.CONFLICT (superuser
                    ? "Le compte existe déjà ou l’administrateur initial a déjà été créé"
                    : "Ce compte existe déjà");
        }

        public void set_permission (string username, string permission, bool granted)
                                    throws DatabaseError, AuthError {
            if (!valid_username (username) || !valid_permission (permission))
                throw new AuthError.INVALID_VALUE ("Compte ou permission invalide");
            database.query (granted
                ? "INSERT INTO vr_permissions (username, permission) VALUES ($1, $2) ON CONFLICT DO NOTHING"
                : "DELETE FROM vr_permissions WHERE username = $1 AND permission = $2",
                { username, permission });
        }

        /** Returns a fresh bearer token or null if the credentials are invalid. */
        public string? sign_in (string username, string password) throws DatabaseError, AuthError {
            if (password.length > 1024 || !password.validate ())
                return null;
            // Perform the same password derivation for missing accounts.
            string? stored = null;
            if (valid_username (username)) {
                var rows = database.query ("SELECT password_hash FROM vr_accounts WHERE username = $1", { username });
                if (rows.length != 0)
                    stored = rows[0].get (0);
            }
            if (!check_password (password, stored))
                return null;

            string token = random_token ();
            int64 now = now_seconds ();
            database.query ("DELETE FROM vr_sessions WHERE expires_at <= $1", { now.to_string () });
            database.query ("INSERT INTO vr_sessions (token_hash, username, csrf_token, expires_at) "
                + "VALUES ($1, $2, $3, $4)",
                { token_hash (token), username, random_token (), (now + SESSION_SECONDS).to_string () });
            return token;
        }

        public AccountSession? find_session (string? token) throws DatabaseError {
            if (!valid_token (token))
                return null;
            var rows = database.query ("SELECT a.username, s.csrf_token, a.superuser FROM vr_sessions s "
                + "JOIN vr_accounts a ON a.username = s.username WHERE s.token_hash = $1 AND s.expires_at > $2",
                { token_hash (token), now_seconds ().to_string () });
            if (rows.length == 0)
                return null;
            var account = rows[0];
            // allows() already accepts every permission for a superuser.
            if (account.get_boolean (2) == true)
                return new AccountSession (account.get (0), account.get (1), true, new GenericArray<Row> ());
            const string direct = "SELECT permission FROM vr_permissions WHERE username = $1";
            const string effective = "SELECT permission FROM vr_permissions WHERE username = $1"
                + " UNION SELECT p.permission FROM vr_admin_group_members m "
                + "JOIN vr_admin_group_permissions p ON p.group_key=m.group_key WHERE m.username=$1";
            var grants = database.query (groups_enabled ? effective : direct, { account.get (0) });
            return new AccountSession (account.get (0), account.get (1), false, grants);
        }

        public void sign_out (string? token) throws DatabaseError {
            if (valid_token (token))
                database.query ("DELETE FROM vr_sessions WHERE token_hash = $1", { token_hash (token) });
        }

        /** List non-expired sessions for username without exposing bearer tokens or token hashes. */
        public GenericArray<SessionInfo> list_sessions (string username, string? current_token = null)
                                                        throws DatabaseError {
            var result = new GenericArray<SessionInfo> ();
            if (!valid_username (username))
                return result;
            string? current_hash = valid_token (current_token) ? token_hash (current_token) : null;
            var rows = database.query (
                "SELECT token_hash, expires_at FROM vr_sessions "
                + "WHERE username = $1 AND expires_at > $2 ORDER BY expires_at DESC, token_hash ASC",
                { username, now_seconds ().to_string () });
            for (uint i = 0; i < rows.length; i++) {
                string hash = rows[i].get (0);
                int64 exp = rows[i].get_integer (1) ?? 0;
                int64 created = int64.max (0, exp - SESSION_SECONDS);
                bool is_cur = current_hash != null && secure_equal (hash, current_hash);
                result.add (new SessionInfo (session_id_for_hash (hash), username, created, exp, is_cur));
            }
            return result;
        }

        /** Revoke one active session belonging to username using its opaque SessionInfo.id. */
        public bool revoke_session (string username, string session_id) throws DatabaseError {
            if (!valid_username (username) || !valid_session_id (session_id))
                return false;
            var rows = database.query (
                "SELECT token_hash FROM vr_sessions WHERE username = $1 AND expires_at > $2",
                { username, now_seconds ().to_string () });
            for (uint i = 0; i < rows.length; i++) {
                string hash = rows[i].get (0);
                if (secure_equal (session_id_for_hash (hash), session_id)) {
                    return database.query (
                        "DELETE FROM vr_sessions WHERE token_hash = $1 AND username = $2 RETURNING token_hash",
                        { hash, username }).length != 0;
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
                "SELECT username FROM vr_sessions WHERE token_hash = $1 AND expires_at > $2",
                { current_hash, now });
            if (owner.length == 0)
                return 0;
            string username = owner[0].get (0);
            database.query ("DELETE FROM vr_sessions WHERE username = $1 AND expires_at <= $2",
                { username, now });
            var deleted = database.query (
                "DELETE FROM vr_sessions WHERE username = $1 AND token_hash <> $2 RETURNING token_hash",
                { username, current_hash });
            return (int) deleted.length;
        }

        internal static bool valid_permission (string permission) {
            return permission.length <= 128 &&
                Regex.match_simple ("^[a-z][a-z0-9_]*(?:\\.[a-z][a-z0-9_]*)+\\z", permission);
        }

        internal static bool valid_username (string username) {
            return Regex.match_simple ("^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}\\z", username);
        }

    }

    private const int PASSWORD_ITERATIONS = 600000;
    private const string HASH_PREFIX = "pbkdf2-sha256:600000";

    internal static int64 now_seconds () { return get_real_time () / TimeSpan.SECOND; }

    internal static string token_hash (string token) {
        return Checksum.compute_for_string (ChecksumType.SHA256, token);
    }

    internal static string session_id_for_hash (string hash) {
        return Checksum.compute_for_string (ChecksumType.SHA256, "vr-session-id:" + hash).substring (0, 24);
    }

    internal static bool valid_session_id (string? value) {
        return value != null && value.length == 24 && Regex.match_simple ("^[0-9a-f]+\\z", value);
    }

    internal static string new_password_hash (string password) throws AuthError {
        if (password.length > 1024 || !password.validate () || password.char_count () < 12)
            throw new AuthError.INVALID_VALUE ("Mot de passe UTF-8 : au moins 12 caractères et au plus 1024 octets");
        return password_hash (password, random_token ());
    }

    internal static bool check_password (string password, string? stored) throws AuthError {
        if (password.length > 1024 || !password.validate ())
            return false;
        // Derive a password even if the account does not exist.
        string[] parts = (stored ?? (HASH_PREFIX + "$" + string.nfill (64, '0') + "$")).split ("$", 3);
        if (parts.length != 3 || parts[0] != HASH_PREFIX || !valid_token (parts[1]))
            return false;
        return secure_equal (password_hash (password, parts[1]), stored ?? "");
    }

    private static string password_hash (string password, string salt) throws AuthError {
        var key = new uint8[32];
        if (OpenSsl.pbkdf2 (password, password.length, salt.data, PASSWORD_ITERATIONS, OpenSsl.sha256 (), key) != 1)
            throw new AuthError.CRYPTO ("Échec de la dérivation du mot de passe");
        return "%s$%s$%s".printf (HASH_PREFIX, salt, Base64.encode (key));
    }

    internal static string random_token () throws AuthError {
        var bytes = new uint8[32];
        if (OpenSsl.random_bytes (bytes) != 1)
            throw new AuthError.CRYPTO ("Impossible de générer un jeton aléatoire");
        var hex = new StringBuilder ();
        foreach (uint8 value in bytes)
            hex.append_printf ("%02x", (uint) value);
        return hex.str;
    }

    internal static bool valid_token (string? value) {
        return value != null && value.length == 64 && Regex.match_simple ("^[0-9a-f]+\\z", value);
    }

    internal static bool secure_equal (string? left, string right) {
        return left != null && left.length == right.length && OpenSsl.memcmp (left, right, right.length) == 0;
    }

    internal static string? read_cookie (Soup.ServerMessage message, string name) {
        var header = message.get_request_headers ().get_list ("Cookie");
        if (header == null)
            return null;
        string? value = null;
        string prefix = name + "=";
        foreach (string entry in header.split (";")) {
            string cookie = entry.strip ();
            if (cookie.has_prefix (prefix)) {
                if (value != null)
                    return null;
                value = cookie.substring (prefix.length);
            }
        }
        return value;
    }

    internal static void set_cookie (Application app, Soup.ServerMessage message, string name, string value,
                                     string path, int max_age) {
        message.get_response_headers ().append ("Set-Cookie",
            "%s=%s; Path=%s; Max-Age=%d; HttpOnly; SameSite=Lax%s".printf (
                name, value, path, max_age, app.uses_https (message) ? "; Secure" : ""));
    }
}
