namespace ValaReborn {
    public enum PrincipalKind {
        ANONYMOUS,
        ADMIN,
        PUBLIC
    }

    /** Unified caller identity shared across HTTP routes, interactive components/circuits and admin. */
    public class AccessPrincipal : Object {
        public PrincipalKind kind { get; private set; }
        public string identifier { get; private set; }
        public bool verified { get; private set; }
        public AccountSession? admin_session { get; private set; }
        public PublicAccountSession? public_session { get; private set; }
        private GenericSet<string> grants = new GenericSet<string> (str_hash, str_equal);

        private AccessPrincipal () {}

        public AccessPrincipal.anonymous () {
            kind = PrincipalKind.ANONYMOUS;
            identifier = "";
            verified = false;
        }

        public AccessPrincipal.from_admin (AccountSession session) {
            kind = PrincipalKind.ADMIN;
            identifier = session.username;
            verified = true;
            admin_session = session;
        }

        public AccessPrincipal.from_public (PublicAccountSession session, string[] permissions = {}) {
            kind = PrincipalKind.PUBLIC;
            identifier = session.email;
            verified = session.email_verified;
            public_session = session;
            foreach (string permission in permissions)
                grants.add (permission);
        }

        public bool allows_permission (string permission) {
            if (admin_session != null && admin_session.allows (permission))
                return true;
            return grants.contains (permission);
        }
    }

    public delegate bool AccessCheck (AccessPrincipal principal, string resource, string action, string? target_id);
    public delegate Filter[]? AccessScope (AccessPrincipal principal, string resource, string action);
    public delegate AccessPrincipal? PrincipalResolver (HttpRequest request);

    internal class AccessCheckEntry : Object {
        public string resource;
        public string action;
        public AccessCheck callback;

        public AccessCheckEntry (string resource, string action, owned AccessCheck callback) {
            this.resource = resource;
            this.action = action;
            this.callback = (owned) callback;
        }

        public bool matches (string res, string act) {
            return (resource == res || resource == "*") && (action == act || action == "*");
        }
    }

    internal class AccessScopeEntry : Object {
        public AccessScope callback;

        public AccessScopeEntry (owned AccessScope callback) {
            this.callback = (owned) callback;
        }
    }

    /**
     * Fail-closed transversal authorization policy shared across HTTP routes, private circuits/components,
     * and administration models. Configure rules at startup before serving concurrent requests.
     */
    public class AccessPolicy : Object {
        private GenericArray<AccessCheckEntry> checks = new GenericArray<AccessCheckEntry> ();
        private HashTable<string, AccessScopeEntry> scopes =
            new HashTable<string, AccessScopeEntry> (str_hash, str_equal);

        /** Register an action check for (resource, action). "*" acts as a wildcard. */
        public void allow (string resource, string action, owned AccessCheck check) {
            return_if_fail (resource != "" && action != "");
            checks.add (new AccessCheckEntry (resource, action, (owned) check));
        }

        /** Register row-level SQL filters for a model/resource. Returning null denies access. */
        public void allow_scope (string resource, owned AccessScope scope) {
            return_if_fail (resource != "");
            scopes.insert (resource, new AccessScopeEntry ((owned) scope));
        }

        /** Evaluate whether principal can perform action on resource (default deny). */
        public bool can (AccessPrincipal principal, string resource, string action, string? target_id = null) {
            bool matched_check = false;
            for (uint i = 0; i < checks.length; i++) {
                var entry = checks[i];
                if (!entry.matches (resource, action))
                    continue;
                matched_check = true;
                if (!entry.callback (principal, resource, action, target_id))
                    return false;
            }
            var scope_entry = scopes.lookup (resource) ?? scopes.lookup ("*");
            if (scope_entry != null)
                return scope_entry.callback (principal, resource, action) != null;
            return matched_check;
        }

        /** Return row-level SQL filters for principal on resource, or null if denied. */
        public Filter[]? scope_for (AccessPrincipal principal, string resource, string action) {
            if (!can (principal, resource, action))
                return null;
            var scope_entry = scopes.lookup (resource) ?? scopes.lookup ("*");
            if (scope_entry != null)
                return scope_entry.callback (principal, resource, action);
            return new Filter[0];
        }

        /** Verify against SQL that record_id exists and satisfies this policy's scope for principal. */
        public bool can_access_record (Database db, AccessPrincipal principal, Model model,
                                       string action, int64 record_id) throws DatabaseError {
            if (record_id <= 0)
                return false;
            Filter[]? allowed = scope_for (principal, model.table_name, action);
            if (allowed == null)
                return false;
            return model.query ()
                .filter (new Filter ("id", record_id.to_string ()))
                .where (allowed)
                .exists (db);
        }

        /** Adapt this shared policy for mount_admin_with_policy() on a Model. */
        public AdminModelPolicy for_admin (Model model, bool audit = false) {
            string resource = model.table_name;
            var policy = new AdminModelPolicy ((session, action) => {
                return scope_for (new AccessPrincipal.from_admin (session), resource, action);
            }, audit);
            policy.bound_model = model;
            return policy;
        }

        /** Create an HttpMiddleware enforcing this policy on an HttpRoute. */
        public HttpMiddleware guard_route (owned PrincipalResolver resolve, string resource,
                                           string action, string? id_param = null) {
            var resolver = new ResolverHolder ((owned) resolve);
            return request => {
                var principal = resolver.resolve (request) ?? new AccessPrincipal.anonymous ();
                request.principal = principal;
                string? target_id = id_param == null ? null : request.param (id_param);
                if (can (principal, resource, action, target_id))
                    return true;
                request.message.get_response_headers ().replace ("Cache-Control", "no-store");
                if (principal.kind == PrincipalKind.ANONYMOUS)
                    request.respond (401, "text/plain; charset=utf-8", "Authentification requise");
                else
                    request.respond (403, "text/plain; charset=utf-8", "Accès refusé");
                return false;
            };
        }

        private class ResolverHolder : Object {
            public PrincipalResolver resolve;

            public ResolverHolder (owned PrincipalResolver resolve) {
                this.resolve = (owned) resolve;
            }
        }
    }
}
