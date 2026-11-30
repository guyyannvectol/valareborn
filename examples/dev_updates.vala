private class DevUpdates : Object {
    private File status_file;
    private FileMonitor monitor;
    private GenericSet<Soup.WebsocketConnection> clients =
        new GenericSet<Soup.WebsocketConnection> (direct_hash, direct_equal);
    private string? status;

    public DevUpdates (ValaReborn.Application app, string directory) throws Error {
        var session = File.new_for_path (directory);
        status_file = session.get_child ("status.json");
        // The supervisor replaces status.json by rename. Watch its directory so
        // the subscription follows replacements instead of the old inode.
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
