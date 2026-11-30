namespace ValaReborn {
    /** One UTF-8 value per name, as submitted by a native HTML form. */
    public class FormData : Object {
        public const int MAX_BODY_BYTES = 65536;
        private HashTable<string, string> entries = new HashTable<string, string> (str_hash, str_equal);

        private FormData () {}

        public unowned string? lookup (string name) {
            return entries.lookup (name);
        }

        public List<weak string> get_names () {
            return entries.get_keys ();
        }

        /** On failure returns null and a 400, 413 or 415 status; otherwise status is 0. */
        public static FormData? read (Soup.ServerMessage message, out uint status) {
            var body = message.get_request_body ();
            if (body.length > MAX_BODY_BYTES) {
                status = 413;
                return null;
            }
            var headers = message.get_request_headers ();
            HashTable<string, string> parameters;
            var type = headers.get_content_type (out parameters);
            string? charset = parameters == null ? null : parameters.lookup ("charset");
            var encoding = headers.get_list ("Content-Encoding");
            if (type == null || type.ascii_casecmp ("application/x-www-form-urlencoded") != 0
                || (charset != null && charset.ascii_casecmp ("UTF-8") != 0)
                || (encoding != null && encoding.ascii_casecmp ("identity") != 0)) {
                status = 415;
                return null;
            }

            var bytes = body.flatten ();
            unowned uint8[] data = bytes.get_data ();
            var source = new uint8[data.length + 1];
            status = 400;
            for (int i = 0; i < data.length; i++) {
                if (data[i] == 0)
                    return null;
                source[i] = data[i];
            }
            var form = new FormData ();
            foreach (string pair in ((string) source).split ("&")) {
                if (pair == "")
                    continue;
                var parts = pair.split ("=", 2);
                var name = decode_component (parts[0]);
                var value = parts.length == 2 ? decode_component (parts[1]) : "";
                if (name == null || name == "" || value == null || form.entries.contains (name))
                    return null;
                form.entries.insert (name, value);
            }
            status = 0;
            return form;
        }

        private static string? decode_component (string source) {
            // GLib rejects malformed percent escapes and escaped NUL bytes.
            var decoded = Uri.unescape_string (source.replace ("+", " "));
            return decoded != null && decoded.validate () ? decoded : null;
        }
    }

    /** Raw input, normalized values and validation errors for one submission. */
    public class FormResult : Object {
        private FormData data;
        private HashTable<string, string> values = new HashTable<string, string> (str_hash, str_equal);
        private HashTable<string, string> errors = new HashTable<string, string> (str_hash, str_equal);
        public string? form_error { get; set; }
        public bool valid { get { return form_error == null && errors.size () == 0; } }

        internal FormResult (FormData data) {
            this.data = data;
        }

        public unowned string? raw (string name) { return data.lookup (name); }
        public unowned string? value (string name) { return values.lookup (name); }
        public unowned string? field_error (string name) { return errors.lookup (name); }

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

        private HashTable<string, Rule> rules = new HashTable<string, Rule> (str_hash, str_equal);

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

        public FormResult bind (FormData data) {
            var result = new FormResult (data);
            rules.foreach ((name, rule) => {
                var raw = data.lookup (name);
                if (raw == null || (rule.optional && raw == "")) {
                    if (!rule.optional)
                        result.set_field_error (name, "Champ obligatoire : " + rule.label);
                    return;
                }
                var value = rule.normalize (raw);
                if (value == null)
                    result.set_field_error (name, (raw == "" ? "Champ obligatoire : " : "Valeur invalide pour ")
                        + rule.label);
                else
                    result.set_value (name, value);
            });
            return result;
        }
    }
}
