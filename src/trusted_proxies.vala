namespace ValaReborn {
    /**
     * Explicit allow-list of trusted reverse-proxy IP addresses and CIDR prefixes (IPv4 and IPv6).
     * When attached to Application, RateLimiter or SecurityHeaders, X-Forwarded-For and
     * X-Forwarded-Proto headers are only honoured when the TCP peer matches this policy.
     */
    public class TrustedProxies : Object {
        private GenericArray<InetAddressMask> masks = new GenericArray<InetAddressMask> ();

        public TrustedProxies (string[] entries = {}) throws IOError {
            foreach (string entry in entries)
                add (entry);
        }

        /** Parse a comma-separated IP/CIDR configuration or the loopback preset. */
        public static TrustedProxies? parse (string? configuration) throws IOError {
            string value = (configuration ?? "").strip ();
            if (value == "")
                return null;
            if (value == "loopback")
                return loopback ();
            string[] entries = value.split (",");
            foreach (string entry in entries) {
                if (!("/" in entry) && new InetAddress.from_string (entry.strip ()) == null)
                    throw new IOError.INVALID_ARGUMENT ("Adresse IP de proxy invalide : " + entry);
            }
            return new TrustedProxies (entries);
        }

        /** Preset trusting loopback proxies (127.0.0.0/8 and ::1/128). */
        public static TrustedProxies loopback () {
            try {
                return new TrustedProxies ({ "127.0.0.0/8", "::1/128" });
            } catch (IOError error) {
                assert_not_reached ();
            }
        }

        /** Add a trusted proxy IP address (IPv4/IPv6) or CIDR prefix (e.g. "10.0.0.0/8", "fd00::/8"). */
        public void add (string cidr_or_ip) throws IOError {
            string cleaned = cidr_or_ip.strip ();
            if (cleaned == "")
                throw new IOError.INVALID_ARGUMENT ("Adresse ou préfixe CIDR de proxy vide");
            if ("/" in cleaned) {
                try {
                    masks.add (new InetAddressMask.from_string (cleaned));
                } catch (Error error) {
                    throw new IOError.INVALID_ARGUMENT ("Préfixe CIDR de proxy invalide : " + cleaned);
                }
                return;
            }
            var addr = parse_address (cleaned);
            if (addr == null)
                throw new IOError.INVALID_ARGUMENT ("Adresse IP de proxy invalide : " + cleaned);
            uint prefix_length = addr.get_family () == SocketFamily.IPV6 ? 128 : 32;
            try {
                masks.add (new InetAddressMask (addr, prefix_length));
            } catch (Error error) {
                throw new IOError.INVALID_ARGUMENT ("Adresse IP de proxy invalide : " + cleaned);
            }
        }

        /** Return true when remote_host parses as an IP matching a configured proxy or CIDR prefix. */
        public bool is_trusted (string? remote_host) {
            var addr = parse_address (remote_host);
            return addr != null && matches_address (addr);
        }

        /**
         * Resolve the effective client IP for message.
         * Untrusted TCP peers always return their own peer IP (ignoring X-Forwarded-For).
         * Trusted TCP peers walk X-Forwarded-For right-to-left until the first untrusted hop.
         */
        public string resolve_client_ip (Soup.ServerMessage message) {
            string? peer_raw = message.get_remote_host ();
            string? xff = message.get_request_headers ().get_list ("X-Forwarded-For");
            return resolve_client_ip_from (peer_raw, xff);
        }

        /**
         * Return true when the request arrived over native HTTPS, or via a trusted proxy
         * whose X-Forwarded-Proto header indicates https.
         */
        public bool is_https (Soup.ServerMessage message) {
            string? scheme = message.get_uri ()?.get_scheme ();
            if (scheme != null && scheme.ascii_casecmp ("https") == 0)
                return true;
            if (!is_trusted (message.get_remote_host ()))
                return false;
            string? proto = message.get_request_headers ().get_list ("X-Forwarded-Proto");
            if (proto == null)
                return false;
            string[] hops = proto.split (",");
            for (int i = hops.length - 1; i >= 0; i--) {
                string hop = hops[i].strip ();
                if (hop == "")
                    continue;
                return hop.ascii_casecmp ("https") == 0;
            }
            return false;
        }

        internal string resolve_client_ip_from (string? peer_raw, string? forwarded_for) {
            string peer_fallback = (peer_raw != null && peer_raw.strip () != "") ? peer_raw.strip () : "unknown";
            var peer_addr = parse_address (peer_raw);
            if (peer_addr == null)
                return peer_fallback;
            string peer_ip = canonical_ip (peer_addr);
            if (!matches_address (peer_addr))
                return peer_ip;
            if (forwarded_for == null || forwarded_for.strip () == "")
                return peer_ip;

            string? last_valid = null;
            string[] hops = forwarded_for.split (",");
            for (int i = hops.length - 1; i >= 0; i--) {
                string hop = hops[i].strip ();
                if (hop == "")
                    continue;
                var hop_addr = parse_address (hop);
                if (hop_addr == null)
                    return last_valid ?? peer_ip;
                last_valid = canonical_ip (hop_addr);
                if (!matches_address (hop_addr))
                    return last_valid;
            }
            return last_valid ?? peer_ip;
        }

        private bool matches_address (InetAddress addr) {
            for (uint i = 0; i < masks.length; i++) {
                var mask = masks[i];
                if (mask.get_family () == addr.get_family () && mask.matches (addr))
                    return true;
            }
            var mapped_v4 = extract_ipv4_from_mapped (addr);
            if (mapped_v4 != null) {
                for (uint i = 0; i < masks.length; i++) {
                    var mask = masks[i];
                    if (mask.get_family () == SocketFamily.IPV4 && mask.matches (mapped_v4))
                        return true;
                }
            }
            return false;
        }

        private static InetAddress? parse_address (string? raw) {
            if (raw == null)
                return null;
            string cleaned = raw.strip ();
            if (cleaned == "" || cleaned.length > 64)
                return null;
            if (cleaned.has_prefix ("[")) {
                int close = cleaned.index_of_char (']');
                if (close <= 1)
                    return null;
                cleaned = cleaned.substring (1, close - 1);
            } else {
                int first_colon = cleaned.index_of_char (':');
                if (first_colon > 0 && first_colon == cleaned.last_index_of_char (':'))
                    cleaned = cleaned.substring (0, first_colon);
            }
            int pct = cleaned.index_of_char ('%');
            if (pct > 0)
                cleaned = cleaned.substring (0, pct);
            return new InetAddress.from_string (cleaned);
        }

        private static InetAddress? extract_ipv4_from_mapped (InetAddress addr) {
            if (addr.get_family () != SocketFamily.IPV6 || addr.get_native_size () != 16)
                return null;
            unowned uint8[] bytes = addr.to_bytes ();
            for (int i = 0; i < 10; i++) {
                if (bytes[i] != 0)
                    return null;
            }
            if (bytes[10] != 0xff || bytes[11] != 0xff)
                return null;
            uint8[] ipv4_bytes = { bytes[12], bytes[13], bytes[14], bytes[15] };
            return new InetAddress.from_bytes (ipv4_bytes, SocketFamily.IPV4);
        }

        private static string canonical_ip (InetAddress addr) {
            var mapped_v4 = extract_ipv4_from_mapped (addr);
            return mapped_v4 != null ? mapped_v4.to_string () : addr.to_string ();
        }
    }
}
