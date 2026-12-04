using ValaReborn;

private enum Action {
    REGISTER, LOGIN, LOGOUT, REQUEST_VERIFICATION, VERIFY, REQUEST_RESET, RESET
}

private class Submission : Object {
    public string email;
    public string password;
    public string code;
    public string? session;

    public Submission (FormData form, string? session) {
        email = form.lookup ("email") ?? "";
        password = form.lookup ("password") ?? "";
        code = form.lookup ("code") ?? "";
        this.session = session;
    }
}

private class Reply : Object {
    public string? session;
    public PublicAccountSession? account;
    public string? delivery_address;
    public string? delivery_code;
    public bool accepted;
}

private DatabaseWork account_work (Action action, Submission input) {
    return db => {
        var store = new PublicAccountStore (db);
        var reply = new Reply ();
        switch (action) {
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
        }
        return reply;
    };
}

private class AccountsDemo : Object {
    private ValaReborn.Application app = new ValaReborn.Application ();
    private Database db;
    private DatabaseExecutor executor;
    private PublicAccountMailer? mailer;

    public AccountsDemo (Database db, PublicAccountMailer? mailer) throws Error {
        this.db = db;
        this.mailer = mailer;
        executor = new DatabaseExecutor (2, 8);
        app.enhanced_navigation = false;
        app.add_route ("/", { "GET", "HEAD" }, request => show_portal (request.message, ""));
        app.add_route ("/member/", { "GET", "HEAD" }, request => show_member (request.message));
        add_action ("/register/", Action.REGISTER);
        add_action ("/login/", Action.LOGIN);
        add_action ("/logout/", Action.LOGOUT);
        add_action ("/request-verification/", Action.REQUEST_VERIFICATION);
        add_action ("/verify/", Action.VERIFY);
        add_action ("/request-reset/", Action.REQUEST_RESET);
        add_action ("/reset/", Action.RESET);
    }

    public void listen (uint port) throws Error {
        app.listen (port);
    }

    private void add_action (string path, Action action) throws RouteError {
        app.add_route (path, { "POST" }, request => {
            var message = request.message;
            PublicAccountHttp.private_response (message);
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
        }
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
        app.run_database (message, executor, db, connection => new PublicAccountStore (connection).find_session (token),
            (response, result, error) => {
                if (error != null) {
                    fail (response, error);
                } else if (result == null) {
                    PublicAccountHttp.set_session (app, response, null);
                    redirect (response, "/");
                } else {
                    var account = (PublicAccountSession) result;
                    if (account.email_verified) {
                        try {
                            string csrf = PublicAccountHttp.form_token (app, response);
                            app.respond_page (response, "Espace privé",
                                new ValaReborn.Mount (new AccountMember (account.email, csrf)));
                        } catch (Error failure) {
                            fail (response, failure);
                        }
                    } else {
                        show_verification (response, account.email, "", 200);
                    }
                }
            });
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
        db.migrate ({ PublicAccountStore.migration (1) });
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
