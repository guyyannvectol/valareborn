namespace ValaReborn {
    /** Development worker handshake and browser notifications shared by the demo and starter. */
    public class Development : Object {
        private string directory;
        private File status_file;
        private FileMonitor monitor;
        private GenericSet<Soup.WebsocketConnection> clients =
            new GenericSet<Soup.WebsocketConnection> (direct_hash, direct_equal);
        private string? status;

        public Development (Application app, string directory, string revision) throws Error {
            this.directory = Path.build_filename (directory, revision);
            app.development_revision = revision;
            app.pwa = false;
            var session = File.new_for_path (directory);
            status_file = session.get_child ("status.json");
            // Watch the directory because the supervisor replaces status.json by rename.
            monitor = session.monitor_directory (FileMonitorFlags.WATCH_MOVES);
            monitor.changed.connect ((file, other) => {
                if (file.equal (status_file) || (other != null && other.equal (status_file)))
                    publish ();
            });
            app.add_websocket ("/_vr/dev-updates", (server, message, path, connection) => {
                publish ();
                connection.set_max_incoming_payload_size (64);
                if (status != null)
                    connection.send_text (status);
                clients.add (connection);
                connection.closed.connect (socket => { clients.remove (socket); });
            });
        }

        public static Development? from_environment (Application app) throws Error {
            string? session = Environment.get_variable ("VR_DEV_SESSION");
            string? revision = Environment.get_variable ("VR_DEV_REVISION");
            if (session == null || revision == null)
                return null;
            return new Development (app, session, revision);
        }

        /** Call after listening and before running the GLib main loop. */
        public void await_publication () throws Error {
            string published = Path.build_filename (directory, "published");
            FileUtils.set_contents (Path.build_filename (directory, "ready"), "");
            int64 deadline = get_monotonic_time () + 12 * TimeSpan.SECOND;
            while (!FileUtils.test (published, FileTest.EXISTS)) {
                if (get_monotonic_time () >= deadline)
                    throw new IOError.TIMED_OUT ("La nouvelle version n’a pas été publiée");
                Thread.usleep (20 * 1000);
            }
        }

        private void publish () {
            string latest;
            try {
                FileUtils.get_contents (status_file.get_path (), out latest);
            } catch (FileError error) {
                return;
            }
            if (latest == status)
                return;
            status = latest;
            clients.foreach (client => {
                if (client.get_state () == Soup.WebsocketState.OPEN)
                    client.send_text (latest);
            });
        }
    }
}
