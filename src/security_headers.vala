namespace ValaReborn {
    /**
     * Reusable HTTP security headers policy (usable globally via Application.security_headers
     * or per route via middleware()).
     */
    public class SecurityHeaders : Object {
        public string content_type_options { get; set; default = "nosniff"; }
        public string frame_options { get; set; default = "DENY"; }
        public string referrer_policy { get; set; default = "strict-origin-when-cross-origin"; }
        public string permissions_policy { get; set; default = "camera=(), microphone=(), geolocation=()"; }
        public string? content_security_policy { get; set; default = null; }
        public uint hsts_max_age_seconds { get; set; default = 0; }
        public bool hsts_include_subdomains { get; set; default = false; }
        public bool trust_forwarded_proto { get; set; default = false; }
        public TrustedProxies? trusted_proxies { get; set; default = null; }

        public SecurityHeaders () {}

        /**
         * Strict production preset with a ValaReborn-compatible CSP and HTTPS-only HSTS.
         */
        public SecurityHeaders.strict (bool allow_wasm = false,
                                       uint hsts_max_age_seconds = 31536000,
                                       bool trust_forwarded_proto = true) {
            this.content_security_policy = default_csp (allow_wasm);
            this.hsts_max_age_seconds = hsts_max_age_seconds;
            this.trust_forwarded_proto = trust_forwarded_proto;
        }

        /**
         * Build a default Content-Security-Policy compatible with ValaReborn SSR,
         * interactive circuits, and optionally WebAssembly modules.
         */
        public static string default_csp (bool allow_wasm = false) {
            string script_src = allow_wasm ? "'self' 'wasm-unsafe-eval'" : "'self'";
            return "default-src 'self'; script-src %s; style-src 'self'; connect-src 'self'; "
                .printf (script_src)
                + "img-src 'self' data:; frame-ancestors 'none'; base-uri 'self'; form-action 'self'";
        }

        /** Apply all configured headers to a Soup.ServerMessage response. */
        public void apply (Soup.ServerMessage message) {
            if (message.get_request_headers ().get_one ("Upgrade") != null)
                return;
            var headers = message.get_response_headers ();
            if (content_type_options != "")
                headers.replace ("X-Content-Type-Options", content_type_options);
            if (frame_options != "")
                headers.replace ("X-Frame-Options", frame_options);
            if (referrer_policy != "")
                headers.replace ("Referrer-Policy", referrer_policy);
            if (permissions_policy != "")
                headers.replace ("Permissions-Policy", permissions_policy);
            if (content_security_policy != null && content_security_policy != "")
                headers.replace ("Content-Security-Policy", content_security_policy);
            if (hsts_max_age_seconds > 0 && is_https_request (message)) {
                string hsts = "max-age=%u".printf (hsts_max_age_seconds);
                if (hsts_include_subdomains)
                    hsts += "; includeSubDomains";
                headers.replace ("Strict-Transport-Security", hsts);
            }
        }

        /** Return an HttpMiddleware that applies these security headers. */
        public HttpMiddleware middleware () {
            return (request) => {
                apply (request.message);
                return true;
            };
        }

        private bool is_https_request (Soup.ServerMessage message) {
            if (trusted_proxies != null)
                return trusted_proxies.is_https (message);
            string? scheme = message.get_uri ()?.get_scheme ();
            if (scheme != null && scheme.ascii_casecmp ("https") == 0)
                return true;
            if (trust_forwarded_proto) {
                string? proto = message.get_request_headers ().get_one ("X-Forwarded-Proto");
                if (proto != null) {
                    string first = proto.split (",", 2)[0].strip ();
                    if (first.ascii_casecmp ("https") == 0)
                        return true;
                }
            }
            return false;
        }
    }

    /**
     * Explicit opt-in CORS middleware for API routes. Never emits wildcard '*'
     * alongside Access-Control-Allow-Credentials: true.
     */
    public class CorsPolicy : Object {
        private string[] origins = {};
        private string[] methods = {};
        private string[] headers = {};
        private string[] exposed = {};

        public bool allow_credentials { get; set; default = false; }
        public uint max_age_seconds { get; set; default = 600; }

        public CorsPolicy (string[] allowed_origins,
                           string[] allowed_methods = { "GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS" },
                           string[] allowed_headers = { "Content-Type", "Authorization", "X-Request-ID" }) {
            foreach (string origin in allowed_origins) {
                string trimmed = origin.strip ();
                if (trimmed != "")
                    origins += trimmed;
            }
            foreach (string method in allowed_methods) {
                string trimmed = method.strip ().ascii_up ();
                if (trimmed != "")
                    methods += trimmed;
            }
            foreach (string header in allowed_headers) {
                string trimmed = header.strip ();
                if (trimmed != "")
                    headers += trimmed;
            }
        }

        /** Set headers exposed to browser JavaScript via Access-Control-Expose-Headers. */
        public void set_exposed_headers (string[] header_names) {
            string[] cleaned = {};
            foreach (string name in header_names) {
                string trimmed = name.strip ();
                if (trimmed != "")
                    cleaned += trimmed;
            }
            exposed = cleaned;
        }

        /** Return true when the given Origin header is permitted by this policy. */
        public bool is_origin_allowed (string origin) {
            string trimmed = origin.strip ();
            if (trimmed == "" || trimmed.contains ("\r") || trimmed.contains ("\n"))
                return false;
            foreach (string allowed in origins) {
                if (allowed == "*") {
                    if (!allow_credentials)
                        return true;
                    continue;
                }
                if (allowed == trimmed)
                    return true;
            }
            return false;
        }

        /** Build an HttpMiddleware handling CORS headers and preflight OPTIONS requests. */
        public HttpMiddleware middleware () {
            string methods_csv = string.joinv (", ", methods);
            string headers_csv = string.joinv (", ", headers);
            return (request) => {
                var req_headers = request.message.get_request_headers ();
                var resp_headers = request.message.get_response_headers ();
                string? origin = req_headers.get_one ("Origin");

                bool is_wildcard_only = origins.length == 1 && origins[0] == "*" && !allow_credentials;
                if (!is_wildcard_only)
                    append_vary (resp_headers, "Origin");

                if (origin == null || origin.strip () == "")
                    return true;

                string? req_method = req_headers.get_one ("Access-Control-Request-Method");
                bool is_preflight = request.message.get_method () == "OPTIONS" && req_method != null;

                if (!is_origin_allowed (origin)) {
                    if (is_preflight) {
                        request.respond (403, "text/plain; charset=utf-8", "Origine CORS refusée");
                        return false;
                    }
                    return true;
                }

                string allow_origin = is_wildcard_only ? "*" : origin.strip ();
                resp_headers.replace ("Access-Control-Allow-Origin", allow_origin);
                if (allow_credentials)
                    resp_headers.replace ("Access-Control-Allow-Credentials", "true");
                if (exposed.length > 0)
                    resp_headers.replace ("Access-Control-Expose-Headers", string.joinv (", ", exposed));

                if (is_preflight) {
                    string requested_upper = req_method.strip ().ascii_up ();
                    if (!(requested_upper in methods)) {
                        request.respond (403, "text/plain; charset=utf-8", "Méthode CORS refusée");
                        return false;
                    }
                    append_vary (resp_headers, "Access-Control-Request-Method");
                    append_vary (resp_headers, "Access-Control-Request-Headers");
                    resp_headers.replace ("Access-Control-Allow-Methods", methods_csv);
                    if (headers_csv != "")
                        resp_headers.replace ("Access-Control-Allow-Headers", headers_csv);
                    resp_headers.replace ("Access-Control-Max-Age", max_age_seconds.to_string ());
                    request.message.set_status (204, null);
                    return false;
                }
                return true;
            };
        }

        private static void append_vary (Soup.MessageHeaders headers, string token) {
            string? existing = headers.get_list ("Vary");
            if (existing == null || existing.strip () == "") {
                headers.replace ("Vary", token);
                return;
            }
            foreach (string part in existing.split (",")) {
                if (part.strip ().ascii_casecmp (token) == 0)
                    return;
            }
            headers.replace ("Vary", existing + ", " + token);
        }
    }
}
