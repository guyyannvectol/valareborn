namespace ValaReborn {
    /** Mounts the login and logout routes under the given admin prefix. */
    public class AdminAuth : Object {
        private const string SESSION_COOKIE = "vr_session";
        private const string LOGIN_COOKIE = "vr_login_csrf";
        private string home;
        private string login;
        private string logout;
        private AuthStore store;
        public RateLimiter? login_limiter { get; set; }
        internal string? sessions_path { get; set; default = null; }
        internal string? groups_path { get; set; }
        internal bool groups_enabled { get { return store.groups_enabled; } }
        internal AdminView view () {
            return new AdminView (home, logout, sessions_path, groups_path, groups_enabled);
        }
        internal DatabaseExecutor? executor { get; private set; }
        internal Database database { get { return store.database; } }

        public AdminAuth (Application app, AuthStore store, string path) throws AuthError {
            this.with_executor (app, store, path, null);
        }

        public AdminAuth.with_executor (Application app, AuthStore store, string path, DatabaseExecutor? executor)
                                        throws AuthError {
            if (!Regex.match_simple ("^/(?:[a-zA-Z0-9_-]+/)+\\z", path))
                throw new AuthError.INVALID_VALUE ("Chemin de l’administration invalide");
            this.store = store;
            this.executor = executor;
            home = path;
            login = path + "login/";
            logout = path + "logout/";
            app.add_handler (login, (server, message, request_path, query) => {
                if (request_path != login) {
                    message.set_status (404, null);
                    return;
                }
                admin_headers (message);
                try {
                    handle_login (app, message);
                } catch (Error error) {
                    admin_error (message, error);
                }
            });
            app.add_handler (logout, (server, message, request_path, query) => {
                if (request_path != logout) {
                    message.set_status (404, null);
                    return;
                }
                admin_headers (message);
                try {
                    handle_logout (app, message);
                } catch (Error error) {
                    admin_error (message, error);
                }
            });
        }

        internal bool covers (string path) {
            return path.has_prefix (home) && !path.has_prefix (login) && !path.has_prefix (logout);
        }

        internal AccountSession? session (Soup.ServerMessage message) throws DatabaseError {
            return store.find_session (session_token (message));
        }

        public static string? session_token (Soup.ServerMessage message) {
            return read_cookie (message, SESSION_COOKIE);
        }

        internal void require_login (Soup.ServerMessage message) { admin_redirect (message, login); }

        internal void clear_session_cookie (Application app, Soup.ServerMessage message) {
            set_cookie (app, message, SESSION_COOKIE, "", home, 0);
        }

        internal void permission_denied (Soup.ServerMessage message, AccountSession session) {
            var html = new StringBuilder ();
            view ().append_navigation (html, session);
            html.append ("<h1>Accès refusé</h1><p>Ce compte ne dispose pas de la permission nécessaire.</p>");
            Application.respond (message, 403, "text/html; charset=utf-8", admin_document (html.str));
        }

        private void handle_login (Application app, Soup.ServerMessage message) throws Error {
            string method = message.get_method ();
            if (method != "GET" && method != "HEAD" && method != "POST") {
                admin_method_not_allowed (message, "GET, HEAD, POST");
                return;
            }
            string? session = session_token (message);
            string? csrf = read_cookie (message, LOGIN_COOKIE);
            var input = new LoginInput ();
            if (method == "POST") {
                if (login_limiter != null) {
                    var decision = login_limiter.check ("admin-login:" + login_limiter.client_key_for_message (message));
                    var resp_headers = message.get_response_headers ();
                    resp_headers.replace ("X-RateLimit-Limit", decision.limit.to_string ());
                    resp_headers.replace ("X-RateLimit-Remaining", decision.remaining.to_string ());
                    resp_headers.replace ("X-RateLimit-Reset", decision.reset_after_seconds.to_string ());
                    if (!decision.allowed) {
                        resp_headers.replace ("Retry-After", decision.retry_after_seconds.to_string ());
                        if (login_limiter.logger != null) {
                            login_limiter.logger.warn ("admin_auth", "login_rate_limited", {
                                "limit", decision.limit.to_string (),
                                "retry_after", decision.retry_after_seconds.to_string ()
                            }, Observability.correlation_id_for (message));
                        }
                        Application.respond (message, 429, "text/html; charset=utf-8",
                            admin_document (
                                "<nav><a href=\"/\">Accueil</a></nav><h1>Trop de tentatives</h1>"
                                + "<p role=\"alert\">Trop de tentatives de connexion. Réessayez dans %u s.</p>"
                                .printf (decision.retry_after_seconds)
                            ));
                        return;
                    }
                }
                var form = read_admin_form (app, message, out input.status);
                if (form != null) {
                    if (!valid_token (csrf) || !secure_equal (form.lookup ("csrf"), csrf)) {
                        input.status = 403;
                    } else {
                        input.username = form.lookup ("username") ?? "";
                        input.password = form.lookup ("password") ?? "";
                    }
                }
            }
            if (executor != null && (valid_token (session) || input.password != null)) {
                app.run_database (message, executor, database, login_work (session, input, groups_enabled),
                    (message, result, error) => {
                        try {
                            if (error != null)
                                throw error;
                            finish_login (app, message, csrf, input, (LoginResult) result);
                        } catch (Error failure) {
                            admin_error (message, failure);
                        }
                    });
                return;
            }
            finish_login (app, message, csrf, input, check_login (store, session, input));
        }

        private class LoginInput : Object {
            public uint status;
            public string? username;
            public string? password;
        }

        private class LoginResult : Object {
            public bool already_signed_in;
            public string? token;
        }

        private static LoginResult check_login (AuthStore store, string? session, LoginInput input) throws Error {
            var result = new LoginResult ();
            result.already_signed_in = store.find_session (session) != null;
            if (!result.already_signed_in && input.password != null)
                result.token = store.sign_in (input.username, input.password);
            return result;
        }

        private static DatabaseWork login_work (string? session, LoginInput input, bool groups) {
            return db => check_login (AuthStore.configured (db, groups), session, input);
        }

        private void finish_login (Application app, Soup.ServerMessage message, string? csrf,
                                   LoginInput input, LoginResult result) throws Error {
            if (result.already_signed_in) {
                admin_redirect (message, home);
                return;
            }
            if (message.get_method () != "POST") {
                string? page_csrf = csrf;
                if (!valid_token (page_csrf)) {
                    page_csrf = random_token ();
                    set_cookie (app, message, LOGIN_COOKIE, page_csrf, login, 600);
                }
                login_page (message, page_csrf, false);
                return;
            }
            if (input.status != 0) {
                message.set_status (input.status, null);
                return;
            }
            var token = result.token;
            if (token == null) {
                login_page (message, csrf, true);
                return;
            }
            set_cookie (app, message, LOGIN_COOKIE, "", login, 0);
            set_cookie (app, message, SESSION_COOKIE, token, home, AuthStore.SESSION_SECONDS);
            admin_redirect (message, home);
        }

        private void handle_logout (Application app, Soup.ServerMessage message) throws Error {
            if (message.get_method () != "POST") {
                admin_method_not_allowed (message, "POST");
                return;
            }
            var form = admin_form (app, message);
            if (form == null)
                return;
            string? token = session_token (message);
            if (!valid_token (token)) {
                require_login (message);
                return;
            }
            string? csrf = form.lookup ("csrf");
            if (executor != null) {
                app.run_database (message, executor, database, logout_work (token, csrf, groups_enabled),
                    (message, result, error) => {
                        if (error != null)
                            admin_error (message, error);
                        else
                            finish_logout (app, message, (LogoutResult) result);
                    });
                return;
            }
            finish_logout (app, message, check_logout (store, token, csrf));
        }

        private class LogoutResult : Object {
            public bool forbidden;
            public bool signed_out;
        }

        private static LogoutResult check_logout (AuthStore store, string token, string? csrf) throws DatabaseError {
            var result = new LogoutResult ();
            var account = store.find_session (token);
            if (account == null)
                return result;
            if (!secure_equal (csrf, account.csrf_token)) {
                result.forbidden = true;
                return result;
            }
            store.sign_out (token);
            result.signed_out = true;
            return result;
        }

        private static DatabaseWork logout_work (string token, string? csrf, bool groups) {
            return db => check_logout (AuthStore.configured (db, groups), token, csrf);
        }

        private void finish_logout (Application app, Soup.ServerMessage message, LogoutResult result) {
            if (result.forbidden) {
                message.set_status (403, null);
                return;
            }
            if (result.signed_out)
                set_cookie (app, message, SESSION_COOKIE, "", home, 0);
            require_login (message);
        }

        private void login_page (Soup.ServerMessage message, string csrf, bool failed) {
            var html = new StringBuilder ("<nav><a href=\"/\">Accueil</a></nav><h1>Connexion à l’administration</h1>");
            if (failed)
                html.append ("<p role=\"alert\">Identifiant ou mot de passe incorrect.</p>");
            html.append_printf ("<form method=\"post\" action=\"%s\">", login);
            append_csrf (html, csrf);
            html.append ("<label>Identifiant <input name=\"username\" autocomplete=\"username\" required></label>"
                + "<label>Mot de passe <input type=\"password\" name=\"password\" autocomplete=\"current-password\" required></label>"
                + "<button>Se connecter</button></form>");
            Application.respond (message, failed ? 401 : 200, "text/html; charset=utf-8", admin_document (html.str));
        }

    }

    // Only immutable rendering inputs cross the worker boundary.
    internal class AdminView : Object {
        private string home;
        private string logout;
        private string? sessions_path;
        private string? groups_path;
        private bool groups;

        internal AdminView (string home, string logout, string? sessions_path, string? groups_path, bool groups) {
            this.home = home;
            this.logout = logout;
            this.sessions_path = sessions_path;
            this.groups_path = groups_path;
            this.groups = groups;
        }

        internal AuthStore store (Database db) {
            return AuthStore.configured (db, groups);
        }

        internal void append_navigation (StringBuilder html, AccountSession session) {
            html.append_printf ("<nav><a href=\"/\">Accueil</a><a href=\"%s\">Administration</a>", home);
            if (sessions_path != null)
                html.append_printf ("<a href=\"%s\">Mes sessions</a>", Markup.escape_text (sessions_path));
            if (groups_path != null && session.is_superuser)
                html.append_printf ("<a href=\"%s\">Groupes</a>", Markup.escape_text (groups_path));
            html.append_printf ("</nav><form method=\"post\" action=\"%s\">", logout);
            append_csrf (html, session.csrf_token);
            html.append_printf ("<button>Se déconnecter</button> <span>%s</span></form>",
                Markup.escape_text (session.username));
        }
    }

    internal static string admin_document (string content) {
        return "<!doctype html><html lang=\"fr\"><head><meta charset=\"utf-8\">"
            + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
            + "<title>Administration ValaReborn</title><link rel=\"stylesheet\" href=\"/_vr/style.css\">"
            + "</head><body><main>" + content + "</main></body></html>";
    }

    internal static void admin_headers (Soup.ServerMessage message) {
        message.get_response_headers ().replace ("Cache-Control", "no-store");
        message.get_response_headers ().replace ("X-Frame-Options", "DENY");
    }

    internal static void append_csrf (StringBuilder html, string token) {
        html.append_printf ("<input type=\"hidden\" name=\"csrf\" value=\"%s\">", Markup.escape_text (token));
    }

    internal static void admin_redirect (Soup.ServerMessage message, string path) {
        message.get_response_headers ().replace ("Location", path);
        message.set_status (303, null);
    }

    internal static void admin_method_not_allowed (Soup.ServerMessage message, string allow) {
        message.get_response_headers ().replace ("Allow", allow);
        message.set_status (405, null);
    }

    internal static FormData? admin_form (Application app, Soup.ServerMessage message) {
        uint status;
        var form = read_admin_form (app, message, out status);
        if (status != 0)
            message.set_status (status, null);
        return form;
    }

    internal static FormData? read_admin_form (Application app, Soup.ServerMessage message, out uint status) {
        if (!app.same_origin (message)) {
            status = 403;
            return null;
        }
        return FormData.read (message, out status);
    }

    internal static void admin_error (Soup.ServerMessage message, Error error) {
        if (error is DatabaseError.INVALID_VALUE) {
            Application.respond (message, 400, "text/plain; charset=utf-8", error.message);
        } else if (error is DatabaseError.CONSTRAINT) {
            Application.respond (message, 409, "text/plain; charset=utf-8",
                "Cette opération n’est pas compatible avec les contraintes ou les relations du modèle.");
        } else {
            warning ("Admin : %s", error.message);
            Application.respond (message, 500, "text/plain; charset=utf-8", "Erreur d’administration");
        }
    }
}
