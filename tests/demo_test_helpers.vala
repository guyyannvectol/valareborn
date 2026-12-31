using ValaReborn;
using ValaReborn.Testing;

namespace DemoTest {
    public const string TASKS = "/admin/";
    public const string PROJECTS = "/admin/projects/";
    public const string TAGS = "/admin/tags/";
    public const string LOGIN = "/admin/login/";
    public const string PASSWORD = "ValaReborn test password";

    public uint allocate_port () throws Error {
        var sock = new Socket (SocketFamily.IPV4, SocketType.STREAM, SocketProtocol.TCP);
        var addr = new InetSocketAddress (new InetAddress.from_string ("127.0.0.1"), 0);
        sock.bind (addr, true);
        var bound = (InetSocketAddress) sock.get_local_address ();
        uint port = bound.get_port ();
        sock.close ();
        return port;
    }

    public void remove_tree (string path) {
        if (!FileUtils.test (path, FileTest.EXISTS))
            return;
        if (FileUtils.test (path, FileTest.IS_DIR) && !FileUtils.test (path, FileTest.IS_SYMLINK)) {
            try {
                var dir = Dir.open (path);
                string? name;
                while ((name = dir.read_name ()) != null)
                    remove_tree (Path.build_filename (path, name));
            } catch (FileError error) {
            }
            DirUtils.remove (path);
        } else {
            FileUtils.unlink (path);
        }
    }

    public bool has_any_file (string root) {
        if (!FileUtils.test (root, FileTest.IS_DIR))
            return false;
        try {
            var dir = Dir.open (root);
            string? name;
            while ((name = dir.read_name ()) != null) {
                string child = Path.build_filename (root, name);
                if (FileUtils.test (child, FileTest.IS_DIR)) {
                    if (has_any_file (child))
                        return true;
                } else if (FileUtils.test (child, FileTest.IS_REGULAR)) {
                    return true;
                }
            }
        } catch (FileError error) {
        }
        return false;
    }

    public string extract_csrf (string html) throws Error {
        var re = new Regex ("name=\"csrf\" value=\"([^\"]+)\"");
        MatchInfo info;
        if (!re.match (html, 0, out info))
            throw new TestError.INVALID_ARGUMENT ("Jeton CSRF introuvable dans la page HTML");
        return info.fetch (1);
    }

    public string[] extract_ids (string html) throws Error {
        var re = new Regex ("<legend>#(\\d+)</legend>");
        MatchInfo info;
        string[] found = {};
        if (re.match (html, 0, out info)) {
            while (info.matches ()) {
                found += info.fetch (1);
                info.next ();
            }
        }
        return found;
    }

    public string extract_match (string text, string pattern) throws Error {
        var re = new Regex (pattern);
        MatchInfo info;
        if (!re.match (text, 0, out info))
            throw new TestError.INVALID_ARGUMENT ("Motif introuvable : " + pattern);
        return info.fetch (1);
    }

    public class AdminClient : Object {
        public TestClient http { get; private set; }
        public string token { get; private set; default = ""; }

        public AdminClient (uint port) {
            http = new TestClient ("http://localhost:%u".printf (port));
            http.follow_redirects = false;
            http.send_origin_header = true;
        }

        public void login (string username, string password = PASSWORD) throws Error {
            var login_page = http.get (LOGIN);
            assert_cmpuint (login_page.status, CompareOperator.EQ, 200);
            string login_csrf = extract_csrf (login_page.body);
            var post = http.post_form (LOGIN, {
                "username", username,
                "password", password,
                "csrf", login_csrf
            });
            assert_cmpuint (post.status, CompareOperator.EQ, 303);
            var tasks = http.get (TASKS);
            assert_cmpuint (tasks.status, CompareOperator.EQ, 200);
            token = extract_csrf (tasks.body);
        }

        public string bearer_header_value () throws Error {
            string? session = http.get_cookie ("vr_session");
            if (session == null || session == "")
                throw new TestError.INVALID_ARGUMENT ("Cookie vr_session absent");
            return "Bearer " + session;
        }

        public TestResponse submit (string path, string action, string[] extra_fields = {},
                                    uint expected_status = 303, string[] headers = {}) throws Error {
            bool has_csrf = false;
            for (int i = 0; i < extra_fields.length; i += 2) {
                if (extra_fields[i] == "csrf") {
                    has_csrf = true;
                    break;
                }
            }
            string[] fields = {};
            if (!has_csrf) {
                fields += "csrf";
                fields += token;
            }
            fields += "action";
            fields += action;
            foreach (string item in extra_fields)
                fields += item;
            var resp = http.post_form (path, fields, headers);
            assert_cmpuint (resp.status, CompareOperator.EQ, expected_status);
            return resp;
        }
    }

    public class DemoServer : Object {
        public string binary { get; private set; }
        public string work_dir { get; private set; }
        public string sqlite_path { get; private set; }
        public string database_url { get; private set; }
        public string media_dir { get; private set; }
        public string log_path { get; private set; }
        public uint port { get; private set; }
        private string[] env;
        private Subprocess? proc = null;

        public DemoServer (string binary, string prefix, string postgres_env_var = "",
                           bool enable_metrics = false, bool enable_logs = false) throws Error {
            this.binary = binary;
            this.work_dir = DirUtils.make_tmp (prefix + "-XXXXXX");
            this.sqlite_path = Path.build_filename (work_dir, "demo.sqlite");
            this.media_dir = Path.build_filename (work_dir, "media");
            this.log_path = Path.build_filename (work_dir, "app.jsonl");
            this.port = allocate_port ();
            string? pg = postgres_env_var != "" ? Environment.get_variable (postgres_env_var) : null;
            this.database_url = (pg != null && pg.strip () != "") ? pg.strip () : "";

            env = Environ.get ();
            string[] cleared = {
                "VR_ORIGIN", "VR_BIND_ALL", "VR_DATABASE_URL", "VR_REDIS_HOST",
                "VR_DB_WORKERS", "VR_DB_QUEUE", "VR_DB_METRICS", "VR_LOG_FILE", "VR_LOG_LEVEL"
            };
            foreach (string key in cleared)
                env = Environ.unset_variable (env, key);
            env = Environ.set_variable (env, "PORT", port.to_string (), true);
            env = Environ.set_variable (env, "VR_SQLITE", sqlite_path, true);
            env = Environ.set_variable (env, "VR_DATABASE_URL", database_url, true);
            env = Environ.set_variable (env, "VR_MEDIA_DIR", media_dir, true);
            if (enable_metrics)
                env = Environ.set_variable (env, "VR_DB_METRICS", "1", true);
            if (enable_logs) {
                env = Environ.set_variable (env, "VR_LOG_FILE", log_path, true);
                env = Environ.set_variable (env, "VR_LOG_LEVEL", "debug", true);
            }
        }

        public void account (string[] subargs, bool send_password = false) throws Error {
            string[] argv = { binary, "account" };
            foreach (string arg in subargs)
                argv += arg;
            var launcher = new SubprocessLauncher (SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_SILENCE);
            launcher.set_environ (env);
            var child = launcher.spawnv (argv);
            string stdin_text = send_password ? (PASSWORD + "\n") : "";
            string? out_buf = null;
            string? err_buf = null;
            child.communicate_utf8 (stdin_text, null, out out_buf, out err_buf);
            if (!child.get_successful ())
                throw new TestError.INVALID_ARGUMENT ("Échec de la commande account (code %d)".printf (child.get_exit_status ()));
        }

        public void start () throws Error {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_SILENCE);
            launcher.set_environ (env);
            proc = launcher.spawnv ({ binary, "serve" });

            var probe = new TestClient ("http://localhost:%u".printf (port));
            probe.timeout_seconds = 2;
            int64 deadline = get_monotonic_time () + 10 * 1000 * 1000;
            while (true) {
                try {
                    var resp = probe.get ("/");
                    if (resp.status == 200)
                        return;
                } catch (Error error) {
                }
                if (get_monotonic_time () >= deadline)
                    throw new TestError.TIMEOUT ("Le serveur de démonstration n’a pas démarré sur le port %u".printf (port));
                Thread.usleep (50 * 1000);
            }
        }

        public Database open_database () throws DatabaseError {
            if (database_url != "")
                return new Database.postgres (database_url);
            return new Database.sqlite (sqlite_path);
        }

        public void stop () {
            if (proc != null) {
                proc.send_signal (ProcessSignal.TERM);
                try {
                    proc.wait ();
                } catch (Error error) {
                    proc.force_exit ();
                }
                proc = null;
            }
            remove_tree (work_dir);
        }

        ~DemoServer () {
            stop ();
        }
    }
}
