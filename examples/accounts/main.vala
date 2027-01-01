using ValaReborn;

private enum Action {
    REGISTER, LOGIN, LOGOUT, REQUEST_VERIFICATION, VERIFY, REQUEST_RESET, RESET, SAVE_ORDER,
    REVOKE_SESSION, REVOKE_OTHER_SESSIONS
}

private class Submission : Object {
    public string email;
    public string password;
    public string code;
    public string? session;
    public string revision;
    public string notebooks;
    public string pens;
    public string session_id;

    public Submission (FormData form, string? session) {
        email = form.lookup ("email") ?? "";
        password = form.lookup ("password") ?? "";
        code = form.lookup ("code") ?? "";
        this.session = session;
        revision = form.lookup ("revision") ?? "";
        notebooks = form.lookup ("notebooks") ?? "";
        pens = form.lookup ("pens") ?? "";
        session_id = form.lookup ("session_id") ?? "";
    }
}

private class Reply : Object {
    public string? session;
    public PublicAccountSession? account;
    public GenericArray<SessionInfo>? sessions;
    public string? delivery_address;
    public string? delivery_code;
    public bool accepted;
    public int revoked_count;
    public string revision = "0";
    public string notebooks = "0";
    public string pens = "0";
}

private Reply read_member (Database db, string token) throws DatabaseError {
    var reply = new Reply ();
    reply.account = new PublicAccountStore (db).find_session (token);
    if (reply.account != null && reply.account.email_verified)
        load_order (db, reply);
    return reply;
}

private void load_order (Database db, Reply reply) throws DatabaseError {
    var rows = db.query ("SELECT revision, notebooks, pens FROM packing_orders WHERE owner_email = $1",
        { reply.account.email });
    if (rows.length > 0) {
        reply.revision = rows[0].get (0);
        reply.notebooks = rows[0].get (1);
        reply.pens = rows[0].get (2);
    }
}

private bool write_order (Database connection, string owner, string revision, string notebooks, string pens)
                          throws DatabaseError {
    if (revision == "0")
        return connection.query ("INSERT INTO packing_orders (owner_email, notebooks, pens, revision) "
            + "VALUES ($1, $2, $3, 1) ON CONFLICT (owner_email) DO NOTHING RETURNING revision",
            { owner, notebooks, pens }).length == 1;
    return connection.query ("UPDATE packing_orders SET notebooks = $1, pens = $2, "
        + "revision = revision + 1 WHERE owner_email = $3 AND revision = $4 RETURNING revision",
        { notebooks, pens, owner, revision }).length == 1;
}

private ValaReborn.Mount member_tree (Reply member, string csrf, PackingOrder order) {
    var wrapper = new AccountMember (member.account.email, csrf, "", member.revision, member.notebooks, member.pens);
    return new ValaReborn.Mount (wrapper, RenderMode.STATIC, true, { order.mount_order () });
}

private PackingOrder packing_order (Reply member) {
    return new PackingOrder (int.parse (member.notebooks), int.parse (member.pens), "Préparation de ma commande");
}

private PrivateView load_private_order (Database db, PublicAccountSession account) throws DatabaseError {
    var member = new Reply ();
    member.account = account;
    load_order (db, member);
    var order = packing_order (member);
    return new PrivateView (member_tree (member, "", order), member.revision, () => {
        string notebooks = order.notebooks.packed.to_string ();
        string pens = order.pens.packed.to_string ();
        if (notebooks == member.notebooks && pens == member.pens)
            return;
        if (!write_order (db, account.email, member.revision, notebooks, pens))
            throw new DatabaseError.CONSTRAINT ("Révision obsolète");
    });
}

private void save_order (Database db, Submission input, Reply reply) throws DatabaseError, AuthError {
    if (!Regex.match_simple ("^[0-9]{1,18}\\z", input.revision)
        || !Regex.match_simple ("^[0-3]\\z", input.notebooks) || !Regex.match_simple ("^[0-2]\\z", input.pens))
        throw new AuthError.INVALID_VALUE ("Quantités ou version de commande invalides.");
    db.transaction (connection => {
        reply.account = new PublicAccountStore (connection).lock_session (input.session);
        if (reply.account == null || !reply.account.email_verified)
            return;
        reply.accepted = write_order (connection, reply.account.email, input.revision, input.notebooks, input.pens);
        if (!reply.accepted)
            load_order (connection, reply);
    });
}

private DatabaseWork account_work (Action action, Submission input) {
    return db => {
        var store = new PublicAccountStore (db);
        var reply = new Reply ();
        switch (action) {
            case Action.SAVE_ORDER:
                save_order (db, input, reply);
                break;
            case Action.REGISTER:
                store.register (input.email, input.password);
                break;
            case Action.LOGIN:
                reply.session = store.sign_in (input.email, input.password);
                if (reply.session != null)
                    store.sign_out (input.session);
                break;
            case Action.LOGOUT:
                store.sign_out (input.session);
                break;
            case Action.REQUEST_VERIFICATION:
            case Action.VERIFY:
                reply.account = store.find_session (input.session);
                if (reply.account == null || reply.account.email_verified)
                    break;
                if (action == Action.VERIFY) {
                    reply.accepted = store.verify_email (input.session, input.code);
                } else {
                    reply.delivery_address = reply.account.email;
                    reply.delivery_code = store.issue_verification (input.session);
                }
                break;
            case Action.REQUEST_RESET:
                reply.delivery_address = PublicAccountStore.normalize_email (input.email);
                reply.delivery_code = store.issue_reset (input.email);
                break;
            case Action.RESET:
                reply.accepted = store.reset_password (input.code, input.password);
                break;
            case Action.REVOKE_SESSION:
                reply.account = store.find_session (input.session);
                if (reply.account != null)
                    reply.accepted = store.revoke_session (reply.account.email, input.session_id);
                break;
            case Action.REVOKE_OTHER_SESSIONS:
                reply.account = store.find_session (input.session);
                if (reply.account != null && input.session != null)
                    reply.revoked_count = store.revoke_other_sessions (input.session);
                break;
        }
        return reply;
    };
}

private class AccountsDemo : Object {
    private ValaReborn.Application app = new ValaReborn.Application ();
    private Database db;
    private DatabaseExecutor executor;
    private PublicAccountMailer? mailer;
    private RateLimiter? auth_limiter;

    public AccountsDemo (Database db, PublicAccountMailer? mailer) throws Error {
        this.db = db;
        this.mailer = mailer;
        int workers = 0, queue_capacity = 0;
        if (!int.try_parse (Environment.get_variable ("VR_DB_WORKERS") ?? "2", out workers)
            || !int.try_parse (Environment.get_variable ("VR_DB_QUEUE") ?? "8", out queue_capacity))
            throw new IOError.INVALID_ARGUMENT ("VR_DB_WORKERS ou VR_DB_QUEUE invalide");
        executor = new DatabaseExecutor (workers, queue_capacity);
        string? rate_limit = Environment.get_variable ("VR_ACCOUNTS_RATE_LIMIT");
        if (rate_limit != null && rate_limit != "") {
            int max_req = 0;
            if (!int.try_parse (rate_limit, out max_req) || max_req < 1)
                throw new IOError.INVALID_ARGUMENT ("VR_ACCOUNTS_RATE_LIMIT invalide");
            auth_limiter = new RateLimiter ((uint) max_req, 60);
        }
        string? log_file = Environment.get_variable ("VR_LOG_FILE");
        if (log_file != null && log_file != "") {
            var logger = new StructuredLogger.to_file (log_file, LogLevel.DEBUG);
            app.enable_observability (logger, true);
            executor.logger = logger;
        }
        app.add_private_circuit ("packing-v1", db, executor, load_private_order);
        if (Environment.get_variable ("VR_ACCOUNTS_METRICS") == "1") {
            app.add_route ("/_demo/metrics", { "GET" }, request => {
                try {
                    request.respond (200, "text/plain; version=0.0.4; charset=utf-8",
                        app.format_metrics (executor));
                } catch (DatabaseError error) {
                    request.respond (500, "text/plain; charset=utf-8", "Erreur SQL");
                }
            });
        }
        app.enhanced_navigation = false;
        app.add_route ("/", { "GET", "HEAD" }, request => show_portal (request.message, ""));
        app.add_route ("/member/", { "GET", "HEAD" }, request => show_member (request.message));
        app.add_route ("/member/sessions/", { "GET", "HEAD" }, request => show_sessions (request.message));
        add_action ("/register/", Action.REGISTER, "register");
        add_action ("/login/", Action.LOGIN, "login");
        add_action ("/logout/", Action.LOGOUT);
        add_action ("/request-verification/", Action.REQUEST_VERIFICATION);
        add_action ("/verify/", Action.VERIFY);
        add_action ("/request-reset/", Action.REQUEST_RESET, "request-reset");
        add_action ("/reset/", Action.RESET, "reset");
        add_action ("/member/order/", Action.SAVE_ORDER);
        add_action ("/member/sessions/revoke/", Action.REVOKE_SESSION);
        add_action ("/member/sessions/revoke-others/", Action.REVOKE_OTHER_SESSIONS);
    }

    public void listen (uint port) throws Error {
        app.listen (port);
    }

    private void add_action (string path, Action action, string? rate_limit_action = null) throws RouteError {
        app.add_route (path, { "POST" }, request => {
            var message = request.message;
            PublicAccountHttp.private_response (message);
            if (rate_limit_action != null && !PublicAccountHttp.check_rate_limit (message, auth_limiter, rate_limit_action))
                return;
            var form = PublicAccountHttp.read_form (app, message);
            if (form == null)
                return;
            var input = new Submission (form, PublicAccountHttp.session_token (message));
            app.run_database (message, executor, db, account_work (action, input),
                (response, result, error) => {
                    if (error is AuthError.INVALID_VALUE)
                        show_portal (response, error.message, 400);
                    else if (error != null)
                        fail (response, error);
                    else
                        finish_action (response, action, (Reply) result);
                });
        });
    }

    private void finish_action (Soup.ServerMessage message, Action action, Reply result) {
        if (result.delivery_code != null && result.delivery_address != null)
            deliver.begin (action == Action.REQUEST_RESET, result.delivery_address, result.delivery_code);
        switch (action) {
            case Action.SAVE_ORDER:
                if (result.account == null || !result.account.email_verified)
                    show_portal (message, "Connectez-vous avec une adresse vérifiée.", 403);
                else if (!result.accepted)
                    render_member (message, result, "Commande déjà modifiée. Vérifiez les quantités avant de réessayer.", 409);
                else
                    redirect (message, "/member/");
                break;
            case Action.REGISTER:
                show_portal (message, "Vous pouvez maintenant essayer de vous connecter.");
                break;
            case Action.LOGIN:
                if (result.session == null) {
                    show_portal (message, "Adresse ou mot de passe incorrect.", 401);
                } else {
                    PublicAccountHttp.set_session (app, message, result.session);
                    redirect (message, "/member/");
                }
                break;
            case Action.LOGOUT:
                PublicAccountHttp.set_session (app, message, null);
                redirect (message, "/");
                break;
            case Action.REQUEST_VERIFICATION:
            case Action.VERIFY:
                if (result.account == null) {
                    redirect (message, "/");
                } else if (result.account.email_verified || result.accepted) {
                    redirect (message, "/member/");
                } else {
                    show_verification (message, result.account.email, action == Action.VERIFY
                        ? "Code invalide ou expiré." : "Consultez votre boîte de réception.",
                        action == Action.VERIFY ? 400 : 200);
                }
                break;
            case Action.REQUEST_RESET:
                show_portal (message, "Si l’adresse vérifiée est éligible, vous recevrez un code.");
                break;
            case Action.RESET:
                show_portal (message, result.accepted ? "Mot de passe changé. Reconnectez-vous."
                    : "Code invalide ou expiré.", result.accepted ? 200 : 400);
                break;
            case Action.REVOKE_SESSION:
                if (result.account == null)
                    redirect (message, "/");
                else
                    ValaReborn.Application.respond (message, result.accepted ? 200 : 404,
                        "application/json; charset=utf-8",
                        result.accepted ? "{\"revoked\":true}" : "{\"revoked\":false}");
                break;
            case Action.REVOKE_OTHER_SESSIONS:
                if (result.account == null)
                    redirect (message, "/");
                else
                    ValaReborn.Application.respond (message, 200, "application/json; charset=utf-8",
                        "{\"revoked\":%d}".printf (result.revoked_count));
                break;
        }
    }

    private void show_sessions (Soup.ServerMessage message) {
        PublicAccountHttp.private_response (message);
        string? token = PublicAccountHttp.session_token (message);
        if (token == null) {
            redirect (message, "/");
            return;
        }
        app.run_database (message, executor, db, connection => {
            var store = new PublicAccountStore (connection);
            var reply = new Reply ();
            reply.account = store.find_session (token);
            if (reply.account != null)
                reply.sessions = store.list_sessions (reply.account.email, token);
            return reply;
        }, (response, result, error) => {
            if (error != null) {
                fail (response, error);
            } else {
                var reply = (Reply) result;
                if (reply.account == null || reply.sessions == null) {
                    redirect (response, "/");
                    return;
                }
                var json = new StringBuilder ("[");
                for (uint i = 0; i < reply.sessions.length; i++) {
                    var info = reply.sessions[i];
                    if (i != 0)
                        json.append_c (',');
                    json.append_printf (
                        "{\"id\":\"%s\",\"created_at\":%" + int64.FORMAT + ",\"expires_at\":%" + int64.FORMAT + ",\"is_current\":%s}",
                        info.id, info.created_at, info.expires_at, info.is_current ? "true" : "false");
                }
                json.append_c (']');
                ValaReborn.Application.respond (response, 200, "application/json; charset=utf-8", json.str);
            }
        });
    }

    private async void deliver (bool reset, string address, string code) {
        if (mailer == null) {
            stdout.printf ("%s %s %s\n", reset ? "reset" : "verification", address, code);
            stdout.flush ();
            return;
        }
        try {
            if (reset)
                yield mailer.send_reset (address, code);
            else
                yield mailer.send_verification (address, code);
        } catch (Error error) {
            warning ("Comptes : remise du code impossible");
        }
    }

    private void show_member (Soup.ServerMessage message) {
        PublicAccountHttp.private_response (message);
        string? token = PublicAccountHttp.session_token (message);
        if (token == null) {
            redirect (message, "/");
            return;
        }
        app.run_database (message, executor, db, connection => read_member (connection, token),
            (response, result, error) => {
                if (error != null) {
                    fail (response, error);
                } else if (((Reply) result).account == null) {
                    PublicAccountHttp.set_session (app, response, null);
                    redirect (response, "/");
                } else {
                    var member = (Reply) result;
                    var account = member.account;
                    if (account.email_verified)
                        render_member (response, member);
                    else
                        show_verification (response, account.email, "", 200);
                }
            });
    }

    private void render_member (Soup.ServerMessage message, Reply member, string notice = "", uint status = 200) {
        try {
            string csrf = PublicAccountHttp.form_token (app, message);
            if (status == 200) {
                app.respond_private_page (message, "Espace privé", member_tree (member, csrf, packing_order (member)),
                    "packing-v1");
                return;
            }
            app.respond_page (message, "Espace privé",
                new ValaReborn.Mount (new AccountMember (member.account.email, csrf, notice,
                    member.revision, member.notebooks, member.pens)), null, status);
        } catch (Error failure) {
            fail (message, failure);
        }
    }

    private void show_portal (Soup.ServerMessage message, string notice, uint status = 200) {
        PublicAccountHttp.private_response (message);
        try {
            string csrf = PublicAccountHttp.form_token (app, message);
            app.respond_page (message, "Comptes utilisateurs",
                new ValaReborn.Mount (new AccountPortal (csrf, notice)), null, status);
        } catch (Error error) {
            fail (message, error);
        }
    }

    private void show_verification (Soup.ServerMessage message, string email, string notice, uint status) {
        try {
            string csrf = PublicAccountHttp.form_token (app, message);
            app.respond_page (message, "Vérifier votre adresse",
                new ValaReborn.Mount (new AccountVerification (email, csrf, notice)), null, status);
        } catch (Error error) {
            fail (message, error);
        }
    }

    private static void redirect (Soup.ServerMessage message, string location) {
        message.get_response_headers ().replace ("Location", location);
        message.set_status (303, null);
    }

    private static void fail (Soup.ServerMessage message, Error error) {
        warning ("Comptes : %s", error.message);
        ValaReborn.Application.respond (message, 500, "text/plain; charset=utf-8", "Erreur des comptes");
    }
}

int main () {
    try {
        string? postgres = Environment.get_variable ("VR_ACCOUNTS_POSTGRES");
        var db = postgres == null ? new Database.sqlite ("accounts.sqlite3") : new Database.postgres (postgres);
        db.migrate ({ PublicAccountStore.migration (1), new Migration (2, {
            "CREATE TABLE packing_orders (owner_email TEXT PRIMARY KEY NOT NULL "
                + "REFERENCES vr_public_accounts (email) ON DELETE CASCADE, "
                + "notebooks INTEGER NOT NULL CHECK (notebooks BETWEEN 0 AND 3), "
                + "pens INTEGER NOT NULL CHECK (pens BETWEEN 0 AND 2), revision BIGINT NOT NULL CHECK (revision > 0))"
        }) });
        string? sendmail = Environment.get_variable ("VR_ACCOUNTS_SENDMAIL");
        string? sender = Environment.get_variable ("VR_ACCOUNTS_MAIL_FROM");
        if ((sendmail == null) != (sender == null))
            throw new IOError.INVALID_ARGUMENT ("Configurer VR_ACCOUNTS_SENDMAIL et VR_ACCOUNTS_MAIL_FROM ensemble");
        var mailer = sendmail == null ? null : new PublicAccountMailer (sendmail, sender);
        var demo = new AccountsDemo (db, mailer);
        uint port = (uint) int.parse (Environment.get_variable ("PORT") ?? "8080");
        demo.listen (port);
        stdout.printf ("Comptes : http://127.0.0.1:%u/\n", port);
        stdout.flush ();
        new MainLoop ().run ();
        return 0;
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
}
