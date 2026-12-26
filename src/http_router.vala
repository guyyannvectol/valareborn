namespace ValaReborn {
    public errordomain RouteError {
        INVALID_PATTERN,
        INVALID_METHODS,
        CONFLICT
    }

    public delegate void HttpHandler (HttpRequest request);
    public delegate bool HttpMiddleware (HttpRequest request);
    public delegate Mount? RoutedPageFactory (HttpRequest request);

    public class HttpRequest : Object {
        public Soup.ServerMessage message { get; private set; }
        public AccessPrincipal? principal { get; set; }
        public string? locale { get; set; }
        public string? correlation_id { get; set; }
        private HashTable<string, string> parameters;

        internal HttpRequest (Soup.ServerMessage message, owned HashTable<string, string> parameters) {
            this.message = message;
            this.parameters = (owned) parameters;
            this.correlation_id = Observability.correlation_id_for (message);
        }

        public unowned string? param (string name) {
            return parameters.lookup (name);
        }

        /** Return a decoded UTF-8 query string parameter, or null if absent or invalid. */
        public string? query_param (string name) {
            string? query = message.get_uri ().get_query ();
            if (query == null || query == "")
                return null;
            try {
                var parsed = Uri.parse_params (query, -1, "&", UriParamsFlags.WWW_FORM);
                string? value = parsed.lookup (name);
                return value != null && value.validate () ? value : null;
            } catch (UriError error) {
                return null;
            }
        }

        public void respond (uint status, string content_type, string body) {
            Application.respond (message, status, content_type, body);
        }

        public void respond_bytes (uint status, string content_type, Bytes body) {
            Application.respond_bytes (message, status, content_type, body);
        }
    }

    public class HttpRoute : Object {
        private class MiddlewareStep : Object {
            public HttpMiddleware callback;

            public MiddlewareStep (owned HttpMiddleware callback) {
                this.callback = (owned) callback;
            }
        }

        private string[] methods = {};
        private HttpHandler handler;
        private GenericArray<MiddlewareStep> middleware = new GenericArray<MiddlewareStep> ();
        private string[] segments;
        private string?[] names;
        internal bool parameterized { get; private set; }

        internal HttpRoute (string pattern, string[] methods, owned HttpHandler handler) throws RouteError {
            if (!pattern.has_prefix ("/") || pattern.contains ("//"))
                throw new RouteError.INVALID_PATTERN ("Motif de route invalide : " + pattern);
            segments = pattern.split ("/");
            names = new string?[segments.length];
            for (int i = 1; i < segments.length; i++) {
                string segment = segments[i];
                if (Regex.match_simple ("^\\{[A-Za-z_][A-Za-z0-9_]*\\}\\z", segment)) {
                    string name = segment.substring (1, segment.length - 2);
                    if (name in names)
                        throw new RouteError.INVALID_PATTERN ("Paramètre répété : " + name);
                    names[i] = name;
                    parameterized = true;
                } else if (segment != "" && (!Regex.match_simple ("^[A-Za-z0-9_.~-]+\\z", segment)
                    || segment == "." || segment == "..")) {
                    throw new RouteError.INVALID_PATTERN ("Segment de route invalide : " + segment);
                }
            }

            foreach (string method in methods) {
                if (!Regex.match_simple ("^[A-Z0-9!#$%&'*+.^_`|~-]+\\z", method) || method in this.methods)
                    throw new RouteError.INVALID_METHODS ("Méthode invalide ou répétée : " + method);
                this.methods += method;
            }
            if (this.methods.length == 0)
                throw new RouteError.INVALID_METHODS ("Une route doit déclarer au moins une méthode");
            this.handler = (owned) handler;
        }

        /** Append a step. Return true to continue, or write a response and return false. */
        public void use (owned HttpMiddleware callback) {
            middleware.add (new MiddlewareStep ((owned) callback));
        }

        private static bool valid_parameter (string segment) {
            if (segment == "")
                return false;
            for (int i = 0; segment[i] != '\0'; i++) {
                char c = segment[i];
                if (!c.isalnum () && c != '_' && c != '-')
                    return false;
            }
            return true;
        }

        internal bool overlaps (HttpRoute other) {
            if (segments.length != other.segments.length)
                return false;
            for (int i = 1; i < segments.length; i++) {
                if (names[i] == null && other.names[i] == null && segments[i] != other.segments[i])
                    return false;
                if (names[i] == null && other.names[i] != null && !valid_parameter (segments[i]))
                    return false;
                if (names[i] != null && other.names[i] == null && !valid_parameter (other.segments[i]))
                    return false;
            }
            return true;
        }

        internal bool matches (string[] path) {
            if (path.length != segments.length)
                return false;
            for (int i = 1; i < segments.length; i++) {
                if (names[i] == null ? segments[i] != path[i] : !valid_parameter (path[i]))
                    return false;
            }
            return true;
        }

        internal void dispatch (Soup.ServerMessage message, string[]? path) {
            if (!(message.get_method () in methods)) {
                method_not_allowed (message, string.joinv (", ", methods));
                return;
            }

            var parameters = new HashTable<string, string> (str_hash, str_equal);
            if (path != null) {
                for (int i = 1; i < names.length; i++) {
                    if (names[i] != null)
                        parameters.insert (names[i], path[i]);
                }
            }
            var request = new HttpRequest (message, (owned) parameters);
            string? previous_cid = Observability.current_correlation_id ();
            if (request.correlation_id != null)
                Observability.set_current_correlation_id (request.correlation_id);
            try {
                uint count = middleware.length;
                for (uint i = 0; i < count; i++) {
                    if (!middleware[i].callback (request))
                        return;
                    if (request.correlation_id != null)
                        Observability.set_current_correlation_id (request.correlation_id);
                }
                handler (request);
            } finally {
                Observability.set_current_correlation_id (previous_cid);
            }
        }
    }

    internal static void method_not_allowed (Soup.ServerMessage message, string allow) {
        message.get_response_headers ().replace ("Allow", allow);
        message.set_status (405, null);
    }

    internal class HttpRouter : Object {
        private HashTable<string, HttpRoute> exact = new HashTable<string, HttpRoute> (str_hash, str_equal);
        private GenericArray<HttpRoute> patterns = new GenericArray<HttpRoute> ();

        internal bool has_exact (string path) {
            return exact.contains (path);
        }

        internal HttpRoute add (string pattern, string[] methods, owned HttpHandler handler) throws RouteError {
            var route = new HttpRoute (pattern, methods, (owned) handler);
            if (route.parameterized) {
                foreach (var other in patterns) {
                    if (route.overlaps (other))
                        throw new RouteError.CONFLICT ("Motif de route ambigu : " + pattern);
                }
                patterns.add (route);
            } else {
                if (has_exact (pattern))
                    throw new RouteError.CONFLICT ("Route déjà déclarée : " + pattern);
                exact.insert (pattern, route);
            }
            return route;
        }

        internal bool dispatch (Soup.ServerMessage message, string path) {
            if (!path.has_prefix ("/"))
                return false;
            var route = exact.lookup (path);
            if (route != null) {
                route.dispatch (message, null);
                return true;
            }
            if (patterns.length == 0)
                return false;
            string[] segments = path.split ("/");
            foreach (var candidate in patterns) {
                if (candidate.matches (segments)) {
                    candidate.dispatch (message, segments);
                    return true;
                }
            }
            return false;
        }
    }
}
