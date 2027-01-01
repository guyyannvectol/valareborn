using ValaReborn;

[CCode (cname = "take_queries")]
extern int take_queries ();

private AccountSession resolve (AuthStore store, string token, int expected = 2) throws DatabaseError {
    take_queries ();
    var session = store.find_session (token);
    assert (session != null);
    assert (take_queries () == expected);
    return session;
}

int main () {
    try {
        string? dsn = Environment.get_variable ("VR_TEST_GROUPS_POSTGRES");
        var db = dsn == null ? new Database.sqlite (":memory:") : new Database.postgres (dsn);
        Migration[] changes = { AuthStore.migration (1), AdminAudit.migration (2), PublicAccountStore.migration (3) };
        db.migrate (changes);
        var legacy = new AuthStore (db);
        string password = "Un mot de passe de test";
        legacy.bootstrap_admin ("root", password);
        legacy.create_account ("alice", password);
        legacy.set_permission ("alice", "tasks.view", true);
        string root = legacy.sign_in ("root", password);
        string token = legacy.sign_in ("alice", password);
        AdminAudit.record (db, "root", "tasks", "create", 1);
        assert (resolve (legacy, token).allows ("tasks.view"));
        changes += AdminGroups.migration (4).depends_on ({ 1, 2 });
        db.migrate (changes);
        db.migrate (changes);
        var store = new AuthStore.with_groups (db);
        var groups = new AdminGroups (db, root);
        assert (resolve (store, root, 1).allows ("anything"));
        assert (resolve (store, token).allows ("tasks.view"));
        assert (new AdminGroups (db, token).create ("team", "Test") == AdminGroupResult.FORBIDDEN);
        var accounts = new PublicAccountStore (db);
        assert (accounts.register ("alice@example.org", password));
        string pub = accounts.sign_in ("alice@example.org", password);
        assert (pub != null && store.find_session (pub) == null);
        assert (new AdminGroups (db, pub).create ("team", "Test") == AdminGroupResult.FORBIDDEN);
        assert (groups.create ("team", "Préparation", "trace-test") == AdminGroupResult.CHANGED);
        assert (groups.create ("team", "Duplicata") == AdminGroupResult.CONFLICT);
        assert (groups.set_member ("team", "unknown", true, 1) == AdminGroupResult.INVALID);
        assert (groups.set_member ("team", "alice", true, 1) == AdminGroupResult.CHANGED);
        assert (groups.set_member ("team", "alice", true, 2) == AdminGroupResult.UNCHANGED);
        assert (groups.set_permission ("team", "superuser", true, 2) == AdminGroupResult.INVALID);
        assert (groups.set_permission ("team", "tasks.view", true, 2) == AdminGroupResult.CHANGED);
        assert (groups.sources ("alice").length == 2);
        assert (groups.sources ("root")[0].get (0) == "*");
        legacy.set_permission ("alice", "tasks.view", false);
        assert (!resolve (legacy, token).allows ("tasks.view"));
        assert (resolve (store, token).allows ("tasks.view"));
        assert (groups.create ("second", "Deux") == AdminGroupResult.CHANGED);
        assert (groups.set_member ("second", "alice", true, 1) == AdminGroupResult.CHANGED);
        assert (groups.set_permission ("second", "tasks.view", true, 2) == AdminGroupResult.CHANGED);
        assert (groups.sources ("alice").length == 2);
        assert (groups.set_member ("team", "alice", false, 3) == AdminGroupResult.CHANGED);
        assert (resolve (store, token).allows ("tasks.view"));
        assert (groups.set_permission ("second", "tasks.view", false, 3) == AdminGroupResult.CHANGED);
        assert (!resolve (store, token).allows ("tasks.view"));
        assert (groups.sources ("alice").length == 0);
        assert (db.query ("SELECT id FROM vr_admin_audit").length == 9);
        assert (db.query ("SELECT id FROM vr_admin_audit WHERE correlation_id='trace-test'").length == 1);
        // Force a real audit SQL failure after the grant, revision and detail writes.
        db.query ("ALTER TABLE vr_admin_audit RENAME TO unavailable_audit");
        try {
            groups.set_permission ("second", "tasks.view", true, 4);
            assert_not_reached ();
        } catch (DatabaseError.QUERY expected) {}
        db.query ("ALTER TABLE unavailable_audit RENAME TO vr_admin_audit");
        assert (groups.permissions ("second").length == 0);
        assert (db.query ("SELECT id FROM vr_admin_group_changes").length == 8);
        assert (groups.set_permission ("second", "tasks.view", true, 4) == AdminGroupResult.CHANGED);
        assert (groups.rename ("second", "  Deux ", 5) == AdminGroupResult.UNCHANGED);
        assert (groups.rename ("second", string.nfill (127, 'a') + "é", 5) == AdminGroupResult.INVALID);
        assert (groups.rename ("second", "Trois", 5) == AdminGroupResult.CHANGED);
        assert (groups.delete_group ("second", "second", 5) == AdminGroupResult.CONFLICT);
        assert (groups.delete_group ("second", "", 6) == AdminGroupResult.INVALID);
        assert (new AdminGroups (db, token).delete_group ("second", "second", 6) == AdminGroupResult.FORBIDDEN);
        db.query ("ALTER TABLE vr_admin_audit RENAME TO unavailable_audit");
        try {
            groups.delete_group ("second", "second", 6);
            assert_not_reached ();
        } catch (DatabaseError.QUERY expected) {}
        db.query ("ALTER TABLE unavailable_audit RENAME TO vr_admin_audit");
        assert (resolve (store, token).allows ("tasks.view"));
        assert (groups.set_member ("team", "alice", true, 4) == AdminGroupResult.CHANGED);
        legacy.set_permission ("alice", "tasks.view", true);
        assert (groups.delete_group ("second", "second", 6) == AdminGroupResult.CHANGED);
        assert (groups.sources ("alice").length == 2);
        assert (groups.list_groups ().length == 1 && groups.members ("second").length == 0);
        assert (groups.permissions ("second").length == 0);
        assert (groups.create ("second", "Réutilisation") == AdminGroupResult.CONFLICT);
        assert (groups.rename ("second", "Inactif", 7) == AdminGroupResult.CONFLICT);
        assert (db.query ("SELECT id FROM vr_admin_group_changes WHERE group_key='second'").length == 7);
        legacy.set_permission ("alice", "tasks.view", false);
        db.transaction (conn => {
            for (int i = 1; i < 100; i++) {
                string key = "test" + i.to_string ();
                conn.query ("INSERT INTO vr_admin_groups(group_key,label) VALUES($1,'test')", { key });
                conn.query ("INSERT INTO vr_admin_group_members VALUES($1,'alice')", { key });
                conn.query ("INSERT INTO vr_admin_group_permissions VALUES($1,'tasks.view')", { key });
            }
        });
        assert (groups.sources ("alice").length == 50 && groups.sources ("alice", 50).length == 50);
        assert (resolve (store, token).allows ("tasks.view"));
        assert (!resolve (legacy, token).allows ("tasks.view"));
        legacy.sign_out (root);
        assert (groups.create ("third", "Test") == AdminGroupResult.FORBIDDEN);
        return 0;
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
}
