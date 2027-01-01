namespace ValaReborn {
    [Flags]
    public enum FormEncoding {
        URL_ENCODED,
        MULTIPART,
        JSON
    }

    /** A small in-memory upload. The filename and media type are client claims. */
    public class FormFile : Object {
        public string filename { get; private set; }
        public string? content_type { get; private set; }
        public Bytes bytes { get; private set; }

        public FormFile (string filename, string? content_type, Bytes bytes) {
            this.filename = filename;
            this.content_type = content_type;
            this.bytes = bytes;
        }
    }

    /** One UTF-8 value per name, as submitted by a native HTML form. */
    public class FormData : Object {
        public const int MAX_BODY_BYTES = 65536;
        private HashTable<string, string> entries = new HashTable<string, string> (str_hash, str_equal);
        private HashTable<string, FormFile> files = new HashTable<string, FormFile> (str_hash, str_equal);

        private FormData () {}

        /** Create an in-memory form data container for interactive component validation. */
        public FormData.memory () {}

        /** Store a UTF-8 field value in an in-memory FormData. */
        public void set_value (string name, string value) {
            return_if_fail (name != "" && name.validate () && value.validate ());
            entries.insert (name, value);
        }

        public unowned string? lookup (string name) {
            return entries.lookup (name);
        }

        public List<weak string> get_names () {
            return entries.get_keys ();
        }

        public unowned FormFile? lookup_file (string name) { return files.lookup (name); }

        public List<weak string> get_file_names () { return files.get_keys (); }

        /** On failure returns null and a 400, 413 or 415 status; otherwise status is 0. */
        public static FormData? read (Soup.ServerMessage message, out uint status) {
            return read_with_encodings (message, FormEncoding.URL_ENCODED, out status);
        }

        public static FormData? read_with_encodings (Soup.ServerMessage message, FormEncoding allowed, out uint status) {
            return read_with_limit (message, allowed, MAX_BODY_BYTES, out status);
        }

        /** Read form or multipart data with a custom body size limit (up to 100 MiB). */
        public static FormData? read_with_limit (Soup.ServerMessage message, FormEncoding allowed,
                                                 int64 max_bytes, out uint status) {
            int64 limit = max_bytes < 1 ? MAX_BODY_BYTES : (max_bytes > 100 * 1024 * 1024 ? 100 * 1024 * 1024 : max_bytes);
            var body = message.get_request_body ();
            if (body.length > limit) {
                status = 413;
                return null;
            }
            var headers = message.get_request_headers ();
            HashTable<string, string> parameters;
            var type = headers.get_content_type (out parameters);
            string? charset = parameters == null ? null : parameters.lookup ("charset");
            var encoding = headers.get_list ("Content-Encoding");
            if (type == null || (charset != null && charset.ascii_casecmp ("UTF-8") != 0)
                || (encoding != null && encoding.ascii_casecmp ("identity") != 0)) {
                status = 415;
                return null;
            }

            FormData? form;
            if (type.ascii_casecmp ("application/x-www-form-urlencoded") == 0
                && (allowed & FormEncoding.URL_ENCODED) != 0)
                form = read_urlencoded (body.flatten ());
            else if (type.ascii_casecmp ("multipart/form-data") == 0 && (allowed & FormEncoding.MULTIPART) != 0)
                form = read_multipart (headers, body.flatten ());
            else if (type.ascii_casecmp ("application/json") == 0 && (allowed & FormEncoding.JSON) != 0)
                form = read_json (body.flatten ());
            else {
                status = 415;
                return null;
            }
            status = form == null ? 400 : 0;
            return form;
        }

        private static string? nul_free_text (Bytes bytes) {
            unowned uint8[] data = bytes.get_data ();
            var source = new uint8[data.length + 1];
            for (int i = 0; i < data.length; i++) {
                if (data[i] == 0)
                    return null;
                source[i] = data[i];
            }
            return (string) source;
        }

        private static FormData? read_urlencoded (Bytes bytes) {
            string? source = nul_free_text (bytes);
            if (source == null)
                return null;
            var form = new FormData ();
            foreach (string pair in source.split ("&")) {
                if (pair == "")
                    continue;
                var parts = pair.split ("=", 2);
                var name = decode_component (parts[0]);
                var value = parts.length == 2 ? decode_component (parts[1]) : "";
                if (name == null || name == "" || value == null || form.entries.contains (name))
                    return null;
                form.entries.insert (name, value);
            }
            return form;
        }

        private static FormData? read_multipart (Soup.MessageHeaders headers, Bytes body) {
            Soup.Multipart? multipart = new Soup.Multipart.from_message (headers, body);
            if (multipart == null)
                return null;
            var form = new FormData ();
            for (int i = 0; i < multipart.get_length (); i++) {
                unowned Soup.MessageHeaders part;
                unowned Bytes bytes;
                string disposition;
                HashTable<string, string> parameters;
                if (!multipart.get_part (i, out part, out bytes))
                    return null;
                if (!part.get_content_disposition (out disposition, out parameters)
                    || disposition.ascii_casecmp ("form-data") != 0 || parameters == null)
                    return null;
                var name = parameters.lookup ("name");
                if (name == null || name == "" || !name.validate ()
                    || form.entries.contains (name) || form.files.contains (name))
                    return null;
                var filename = parameters.lookup ("filename");
                var type = part.get_content_type (null);
                if (type != null && type.ascii_down ().has_prefix ("multipart/"))
                    return null;
                if (filename != null) {
                    if (!filename.validate ())
                        return null;
                    form.files.insert (name, new FormFile (filename, type, bytes));
                } else {
                    var text = nul_free_text (bytes);
                    if (text == null || !text.validate ())
                        return null;
                    form.entries.insert (name, text);
                }
            }
            return form;
        }

        private static FormData? read_json (Bytes body) {
            var source = nul_free_text (body);
            if (source == null || !source.validate () || !source.strip ().has_prefix ("{"))
                return null;
            // GLib strings cannot represent the JSON character U+0000.
            int length = source.length;
            for (int i = 0; i + 1 < length; i++) {
                if (source[i] == '\\') {
                    if (i + 5 < length && source[i + 1] == 'u' && source[i + 2] == '0'
                        && source[i + 3] == '0' && source[i + 4] == '0' && source[i + 5] == '0')
                        return null;
                    i++;
                }
            }
            var parser = new Json.Parser ();
            uint members = 0;
            parser.object_member.connect (() => { members++; });
            try {
                if (!is_flat_json (source) || !parser.load_from_data (source))
                    return null;
            } catch (Error error) {
                return null;
            }
            unowned Json.Node? root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return null;
            unowned Json.Object object = root.get_object ();
            if (members != object.get_size ())
                return null;
            var form = new FormData ();
            foreach (unowned string name in object.get_members ()) {
                if (name == "")
                    return null;
                unowned Json.Node value = object.get_member (name);
                if (value.get_node_type () != Json.NodeType.VALUE)
                    return null;
                Type type = value.get_value_type ();
                string text;
                if (type == typeof (string))
                    text = value.get_string ();
                else if (type == typeof (bool))
                    text = value.get_boolean () ? "1" : "0";
                else
                    text = Json.to_string (value, false);
                form.entries.insert (name, text);
            }
            return form;
        }

        private static bool is_flat_json (string source) throws RegexError {
            // JSON-GLib < 1.10 accepts additional syntaxes, including comments and single quotes.
            // Match one member at a time to keep regex backtracking bounded by one token.
            string space = "[ \\t\\r\\n]*";
            string text = "\"(?:[^\"\\\\\\x00-\\x1f]++|\\\\(?:[\"\\\\/bfnrt]|u[0-9a-fA-F]{4}))*+\"";
            string number = "-?(?:0|[1-9][0-9]*+)(?:\\.[0-9]++)?(?:[eE][+-]?[0-9]++)?";
            var opening = new Regex ("\\A" + space + "\\{" + space);
            var ending = new Regex ("\\G\\}" + space + "\\z");
            var field = new Regex ("\\G" + space + text + space + ":" + space
                + "(?:" + text + "|true|false|" + number + ")" + space);
            MatchInfo match;
            int position;
            int length = source.length;
            if (!opening.match (source, 0, out match))
                return false;
            match.fetch_pos (0, null, out position);
            if (ending.match_full (source, length, position))
                return true;
            while (field.match_full (source, length, position, 0, out match)) {
                match.fetch_pos (0, null, out position);
                if (ending.match_full (source, length, position))
                    return true;
                if (position == length || source[position] != ',')
                    return false;
                position++;
            }
            return false;
        }

        private static string? decode_component (string source) {
            // GLib rejects malformed percent escapes and escaped NUL bytes.
            var decoded = Uri.unescape_string (source.replace ("+", " "));
            return decoded != null && decoded.validate () ? decoded : null;
        }
    }

    /**
     * Cross-field validation rule evaluated by FormSchema.bind() after per-field normalization.
     * Rules may inspect normalized values on result and report targeted field errors via
     * result.set_field_error() or global errors via result.add_form_error().
     */
    public delegate void FormRule (FormResult result);

    /** Raw input, normalized values and validation errors for one submission. */
    public class FormResult : Object {
        private FormData data;
        private HashTable<string, string> values = new HashTable<string, string> (str_hash, str_equal);
        private HashTable<string, string> errors = new HashTable<string, string> (str_hash, str_equal);
        private GenericArray<string> global_errors = new GenericArray<string> ();
        public string? form_error {
            get { return global_errors.length == 0 ? null : global_errors[0]; }
            set {
                global_errors.remove_range (0, global_errors.length);
                if (value != null)
                    global_errors.add (value);
            }
        }
        public bool valid { get { return global_errors.length == 0 && errors.size () == 0; } }

        internal FormResult (FormData data) {
            this.data = data;
        }

        public unowned string? raw (string name) { return data.lookup (name); }
        public unowned string? value (string name) { return values.lookup (name); }
        public unowned string? field_error (string name) { return errors.lookup (name); }

        /** Record a global (form-level) validation error without replacing earlier ones. */
        public void add_form_error (string message) {
            return_if_fail (message != "" && message.validate ());
            global_errors.add (message);
        }

        /** Return all global form-level validation errors in declaration order. */
        public string[] get_form_errors () {
            var copy = new string[global_errors.length];
            for (uint i = 0; i < global_errors.length; i++)
                copy[i] = global_errors[i];
            return copy;
        }

        public int64? integer (string name) {
            int64 number = 0;
            var text = value (name);
            if (text != null && parse_decimal (text, out number))
                return number;
            return null;
        }

        public bool? boolean (string name) {
            switch (value (name)) {
                case "0": return false;
                case "1": return true;
                default: return null;
            }
        }

        /** Record a custom field error and discard its normalized value. */
        public void set_field_error (string name, string message) {
            values.remove (name);
            errors.insert (name, message);
        }

        internal void set_value (string name, string value) {
            values.insert (name, value);
        }
    }

    /** A reusable declaration. Binding does not perform I/O or mutate the schema. */
    public class FormSchema : Object {
        private delegate string? Normalize (string value);

        private class Rule : Object {
            public string label;
            public bool optional;
            public Normalize normalize;

            public Rule (string label, bool optional, owned Normalize normalize) {
                this.label = label;
                this.optional = optional;
                this.normalize = (owned) normalize;
            }
        }

        private class CrossRule : Object {
            public FormRule validate;

            public CrossRule (owned FormRule validate) {
                this.validate = (owned) validate;
            }
        }

        private HashTable<string, Rule> rules = new HashTable<string, Rule> (str_hash, str_equal);
        private GenericArray<CrossRule> form_rules = new GenericArray<CrossRule> ();

        /**
         * Register a cross-field validation rule evaluated in registration order during bind().
         * Rules must not perform I/O or mutate the schema.
         */
        public void add_rule (owned FormRule rule) {
            form_rules.add (new CrossRule ((owned) rule));
        }

        public void add_text (string name, string label, int max_length = 200, bool optional = false) {
            return_if_fail (max_length > 0);
            add (name, label, optional, value => {
                var trimmed = value.strip ();
                return trimmed != "" && trimmed.char_count () <= max_length ? trimmed : null;
            });
        }

        public void add_integer (string name, string label, bool optional = false) {
            add (name, label, optional, value => {
                int64 number;
                return parse_decimal (value.strip (), out number) ? number.to_string () : null;
            });
        }

        public void add_boolean (string name, string label, bool optional = false) {
            add (name, label, optional, value => value == "0" || value == "1" ? value : null);
        }

        /** Use the field's ORM normalization and nullability under a form control name. */
        public void add_model_field (string name, Field field) {
            add (name, field.label, field.nullable, value => {
                try {
                    return field.normalize (value);
                } catch (DatabaseError error) {
                    return null;
                }
            });
        }

        private void add (string name, string label, bool optional, owned Normalize normalize) {
            return_if_fail (name != "" && !rules.contains (name));
            rules.insert (name, new Rule (label, optional, (owned) normalize));
        }

        /** Validate a single declared field, returning the error message or null when valid. */
        public string? validate_field (string name, string? raw, out string? normalized) {
            normalized = null;
            var rule = rules.lookup (name);
            if (rule == null)
                return null;
            if (raw == null || (rule.optional && raw == "")) {
                if (!rule.optional)
                    return "Champ obligatoire : " + rule.label;
                return null;
            }
            var value = rule.normalize (raw);
            if (value == null)
                return (raw == "" ? "Champ obligatoire : " : "Valeur invalide pour ") + rule.label;
            normalized = value;
            return null;
        }

        public FormResult bind (FormData data) {
            var result = new FormResult (data);
            rules.foreach ((name, rule) => {
                string? normalized;
                var error = validate_field (name, data.lookup (name), out normalized);
                if (error != null)
                    result.set_field_error (name, error);
                else if (normalized != null)
                    result.set_value (name, normalized);
            });
            for (uint i = 0; i < form_rules.length; i++)
                form_rules[i].validate (result);
            return result;
        }
    }
}
