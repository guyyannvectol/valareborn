namespace ValaReborn {
    public errordomain I18nError {
        INVALID_LOCALE,
        INVALID_CATALOG
    }

    public enum PluralForm {
        ZERO,
        ONE,
        TWO,
        FEW,
        MANY,
        OTHER;

        public string to_key () {
            switch (this) {
                case ZERO: return "zero";
                case ONE: return "one";
                case TWO: return "two";
                case FEW: return "few";
                case MANY: return "many";
                default: return "other";
            }
        }

        public static PluralForm? from_key (string key) {
            switch (key.ascii_down ()) {
                case "zero": return ZERO;
                case "one": return ONE;
                case "two": return TWO;
                case "few": return FEW;
                case "many": return MANY;
                case "other": return OTHER;
                default: return null;
            }
        }
    }

    public delegate PluralForm PluralSelector (int64 count);

    /** Locale negotiation, CLDR cardinal plural helpers and basic locale-aware formatting. */
    public class I18n : Object {
        private I18n () {}

        /** Normalize a BCP-47 locale tag (e.g. "fr_FR" -> "fr-fr"), or null if invalid. */
        public static string? normalize_locale (string? raw) {
            if (raw == null)
                return null;
            string cleaned = raw.strip ().replace ("_", "-").ascii_down ();
            if (!Regex.match_simple ("^[a-z]{2,3}(?:-[a-z0-9]{2,8})*\\z", cleaned))
                return null;
            return cleaned;
        }

        public static string base_language (string locale) {
            string normalized = normalize_locale (locale) ?? locale.ascii_down ();
            int dash = normalized.index_of_char ('-');
            return dash < 0 ? normalized : normalized.substring (0, dash);
        }

        private class LanguageRange : Object {
            public string tag;
            public double quality;
            public int order;

            public LanguageRange (string tag, double quality, int order) {
                this.tag = tag;
                this.quality = quality;
                this.order = order;
            }
        }

        /**
         * Negotiate the best locale from an explicit override and an HTTP Accept-Language header.
         * Explicit choice takes precedence when supported (exact or base language match).
         */
        public static string negotiate (string? accept_language, string[] supported,
                                        string fallback, string? explicit_locale = null) {
            string resolved_fallback = normalize_locale (fallback) ?? "fr";
            string[] clean_supported = {};
            foreach (string loc in supported) {
                string? norm = normalize_locale (loc);
                if (norm != null && !(norm in clean_supported))
                    clean_supported += norm;
            }
            if (clean_supported.length == 0)
                return resolved_fallback;

            string? explicit_match = match_supported (explicit_locale, clean_supported);
            if (explicit_match != null)
                return explicit_match;

            if (accept_language != null && accept_language.strip () != "") {
                var ranges = new GenericArray<LanguageRange> ();
                string[] parts = accept_language.split (",");
                for (int i = 0; i < parts.length; i++) {
                    string entry = parts[i].strip ();
                    if (entry == "")
                        continue;
                    string[] pieces = entry.split (";");
                    string tag = pieces[0].strip ();
                    double q = 1.0;
                    bool valid = true;
                    for (int j = 1; j < pieces.length; j++) {
                        string param = pieces[j].strip ();
                        if (param.ascii_down ().has_prefix ("q=")) {
                            string q_str = param.substring (2).strip ();
                            if (!double.try_parse (q_str, out q) || q < 0.0 || q > 1.0)
                                valid = false;
                        }
                    }
                    if (!valid || q <= 0.0)
                        continue;
                    if (tag == "*") {
                        ranges.add (new LanguageRange ("*", q, i));
                        continue;
                    }
                    string? norm = normalize_locale (tag);
                    if (norm != null)
                        ranges.add (new LanguageRange (norm, q, i));
                }
                ranges.sort ((a, b) => {
                    if (a.quality != b.quality)
                        return a.quality > b.quality ? -1 : 1;
                    return a.order - b.order;
                });
                for (uint i = 0; i < ranges.length; i++) {
                    if (ranges[i].tag == "*")
                        return resolved_fallback;
                    string? found = match_supported (ranges[i].tag, clean_supported);
                    if (found != null)
                        return found;
                }
            }
            return resolved_fallback;
        }

        private static string? match_supported (string? candidate, string[] supported) {
            string? norm = normalize_locale (candidate);
            if (norm == null)
                return null;
            foreach (string loc in supported) {
                if (loc == norm)
                    return loc;
            }
            string wanted_base = base_language (norm);
            foreach (string loc in supported) {
                if (loc == wanted_base)
                    return loc;
            }
            foreach (string loc in supported) {
                if (base_language (loc) == wanted_base)
                    return loc;
            }
            return null;
        }

        /** Standard cardinal plural rules: French (0 and 1 -> ONE), English/default (1 -> ONE). */
        public static PluralForm default_plural_form (string locale, int64 count) {
            int64 abs_count = count < 0 ? (count == int64.MIN ? int64.MAX : -count) : count;
            string lang = base_language (locale);
            if (lang == "fr")
                return (abs_count == 0 || abs_count == 1) ? PluralForm.ONE : PluralForm.OTHER;
            return abs_count == 1 ? PluralForm.ONE : PluralForm.OTHER;
        }

        /** Format an integer with locale-appropriate grouping separator. */
        public static string format_integer (string locale, int64 value) {
            string sep = base_language (locale) == "fr" ? "\u202f" : ",";
            bool negative = value < 0;
            string digits = value.to_string ();
            if (negative)
                digits = digits.substring (1);
            var out_buf = new StringBuilder ();
            if (negative)
                out_buf.append_c ('-');
            int len = digits.length;
            for (int i = 0; i < len; i++) {
                if (i > 0 && (len - i) % 3 == 0)
                    out_buf.append (sep);
                out_buf.append_c (digits[i]);
            }
            return out_buf.str;
        }

        /** Format a decimal number with locale-appropriate grouping and decimal separators. */
        public static string format_decimal (string locale, double value, int decimals = 2) {
            int prec = decimals < 0 ? 0 : (decimals > 6 ? 6 : decimals);
            bool french = base_language (locale) == "fr";
            string sep = french ? "\u202f" : ",";
            string dec = french ? "," : ".";
            bool negative = value < 0;
            double abs_val = negative ? -value : value;
            string formatted = ("%." + prec.to_string () + "f").printf (abs_val);
            // Force dot parsing regardless of process LC_NUMERIC.
            string normalized = formatted.replace (",", ".");
            string[] parts = normalized.split (".", 2);
            string int_part = parts[0];
            var out_buf = new StringBuilder ();
            if (negative)
                out_buf.append_c ('-');
            int len = int_part.length;
            for (int i = 0; i < len; i++) {
                if (i > 0 && (len - i) % 3 == 0)
                    out_buf.append (sep);
                out_buf.append_c (int_part[i]);
            }
            if (prec > 0 && parts.length == 2) {
                out_buf.append (dec);
                out_buf.append (parts[1]);
            }
            return out_buf.str;
        }

        /** Format a DateTime as a localized calendar date (fr/en-gb: DD/MM/YYYY, en-us: MM/DD/YYYY, en: YYYY-MM-DD). */
        public static string format_date (string locale, DateTime dt) {
            string norm = normalize_locale (locale) ?? "fr";
            string lang = base_language (norm);
            if (lang == "fr" || norm == "en-gb")
                return "%02d/%02d/%04d".printf (dt.get_day_of_month (), dt.get_month (), dt.get_year ());
            if (norm == "en-us")
                return "%02d/%02d/%04d".printf (dt.get_month (), dt.get_day_of_month (), dt.get_year ());
            return "%04d-%02d-%02d".printf (dt.get_year (), dt.get_month (), dt.get_day_of_month ());
        }

        /** Format a DateTime with localized calendar date and HH:MM time. */
        public static string format_datetime (string locale, DateTime dt) {
            return "%s %02d:%02d".printf (format_date (locale, dt), dt.get_hour (), dt.get_minute ());
        }

        /**
         * Create an HttpMiddleware negotiating request.locale from query_param, cookie_name,
         * and Accept-Language, while setting Content-Language and Vary headers.
         */
        public static HttpMiddleware locale_middleware (MessageCatalog catalog,
                                                        string? query_param = "lang",
                                                        string? cookie_name = "vr_lang") {
            return request => {
                string? explicit_choice = null;
                if (query_param != null)
                    explicit_choice = request.query_param (query_param);
                if ((explicit_choice == null || explicit_choice == "") && cookie_name != null)
                    explicit_choice = read_cookie (request.message, cookie_name);
                string? accept = request.message.get_request_headers ().get_list ("Accept-Language");
                string resolved = catalog.negotiate (accept, explicit_choice);
                request.locale = resolved;
                var headers = request.message.get_response_headers ();
                headers.replace ("Content-Language", resolved);
                string? existing_vary = headers.get_list ("Vary");
                if (existing_vary == null || !existing_vary.ascii_down ().contains ("accept-language"))
                    headers.append ("Vary", "Accept-Language");
                return true;
            };
        }
    }

    /** Multi-locale message catalog with plural rules, JSON loading and fallback chain. */
    public class MessageCatalog : Object {
        private class PluralEntry : Object {
            public HashTable<string, string> forms = new HashTable<string, string> (str_hash, str_equal);
        }

        private class PluralRuleHolder : Object {
            public PluralSelector selector;
            public PluralRuleHolder (owned PluralSelector selector) { this.selector = (owned) selector; }
        }

        public string default_locale { get; private set; }
        private HashTable<string, HashTable<string, string>> messages =
            new HashTable<string, HashTable<string, string>> (str_hash, str_equal);
        private HashTable<string, HashTable<string, PluralEntry>> plurals =
            new HashTable<string, HashTable<string, PluralEntry>> (str_hash, str_equal);
        private HashTable<string, PluralRuleHolder> plural_rules =
            new HashTable<string, PluralRuleHolder> (str_hash, str_equal);

        public MessageCatalog (string default_locale = "fr") throws I18nError {
            string? norm = I18n.normalize_locale (default_locale);
            if (norm == null)
                throw new I18nError.INVALID_LOCALE ("Locale par défaut invalide : " + default_locale);
            this.default_locale = norm;
            ensure_locale (norm);
        }

        private HashTable<string, string> ensure_locale (string normalized) {
            var bucket = messages.lookup (normalized);
            if (bucket == null) {
                bucket = new HashTable<string, string> (str_hash, str_equal);
                messages.insert (normalized, bucket);
            }
            if (!plurals.contains (normalized))
                plurals.insert (normalized, new HashTable<string, PluralEntry> (str_hash, str_equal));
            return bucket;
        }

        private string require_locale (string locale) throws I18nError {
            string? norm = I18n.normalize_locale (locale);
            if (norm == null)
                throw new I18nError.INVALID_LOCALE ("Locale invalide : " + locale);
            return norm;
        }

        public void add (string locale, string key, string message) throws I18nError {
            string norm = require_locale (locale);
            if (key == "" || !key.validate () || !message.validate ())
                throw new I18nError.INVALID_CATALOG ("Clé ou message de traduction invalide");
            ensure_locale (norm).insert (key, message);
        }

        /** Register singular ("one"), plural ("other") and optional explicit "zero" messages. */
        public void add_plural (string locale, string key, string singular, string plural,
                                string? zero = null) throws I18nError {
            string norm = require_locale (locale);
            if (key == "" || !key.validate () || !singular.validate () || !plural.validate ()
                || (zero != null && !zero.validate ()))
                throw new I18nError.INVALID_CATALOG ("Entrée plurielle invalide pour : " + key);
            ensure_locale (norm);
            var bucket = plurals.lookup (norm);
            var entry = bucket.lookup (key);
            if (entry == null) {
                entry = new PluralEntry ();
                bucket.insert (key, entry);
            }
            entry.forms.insert (PluralForm.ONE.to_key (), singular);
            entry.forms.insert (PluralForm.OTHER.to_key (), plural);
            if (zero != null)
                entry.forms.insert (PluralForm.ZERO.to_key (), zero);
        }

        /** Register a specific CLDR plural form for a key. */
        public void add_plural_form (string locale, string key, PluralForm form, string message)
                                     throws I18nError {
            string norm = require_locale (locale);
            if (key == "" || !key.validate () || !message.validate ())
                throw new I18nError.INVALID_CATALOG ("Forme plurielle invalide pour : " + key);
            ensure_locale (norm);
            var bucket = plurals.lookup (norm);
            var entry = bucket.lookup (key);
            if (entry == null) {
                entry = new PluralEntry ();
                bucket.insert (key, entry);
            }
            entry.forms.insert (form.to_key (), message);
        }

        /** Register a custom cardinal plural rule for a locale (or its base language). */
        public void set_plural_rule (string locale, owned PluralSelector selector) throws I18nError {
            string norm = require_locale (locale);
            ensure_locale (norm);
            plural_rules.insert (norm, new PluralRuleHolder ((owned) selector));
        }

        /**
         * Load messages for a locale from a JSON object.
         * String values register simple messages; object values with plural form keys
         * ("zero", "one", "two", "few", "many", "other") register plural entries.
         */
        public void load_json (string locale, string json_text) throws I18nError {
            string norm = require_locale (locale);
            var parser = new Json.Parser ();
            try {
                if (!parser.load_from_data (json_text))
                    throw new I18nError.INVALID_CATALOG ("JSON de catalogue invalide");
            } catch (Error error) {
                throw new I18nError.INVALID_CATALOG ("JSON de catalogue invalide : %s", error.message);
            }
            unowned Json.Node? root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                throw new I18nError.INVALID_CATALOG ("Le catalogue JSON doit être un objet");
            unowned Json.Object obj = root.get_object ();
            foreach (unowned string key in obj.get_members ()) {
                unowned Json.Node node = obj.get_member (key);
                if (node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == typeof (string)) {
                    add (norm, key, node.get_string ());
                } else if (node.get_node_type () == Json.NodeType.OBJECT) {
                    unowned Json.Object forms_obj = node.get_object ();
                    uint added = 0;
                    foreach (unowned string form_name in forms_obj.get_members ()) {
                        PluralForm? form = PluralForm.from_key (form_name);
                        unowned Json.Node val = forms_obj.get_member (form_name);
                        if (form == null || val.get_node_type () != Json.NodeType.VALUE
                            || val.get_value_type () != typeof (string))
                            throw new I18nError.INVALID_CATALOG ("Forme plurielle JSON invalide : " + key);
                        add_plural_form (norm, key, form, val.get_string ());
                        added++;
                    }
                    if (added == 0)
                        throw new I18nError.INVALID_CATALOG ("Objet pluriel vide : " + key);
                } else {
                    throw new I18nError.INVALID_CATALOG ("Entrée JSON non prise en charge : " + key);
                }
            }
        }

        public void load_json_file (string locale, string path) throws I18nError {
            try {
                string contents;
                FileUtils.get_contents (path, out contents);
                load_json (locale, contents);
            } catch (FileError error) {
                throw new I18nError.INVALID_CATALOG ("Lecture du catalogue impossible : %s", error.message);
            }
        }

        public string[] locales () {
            var keys = messages.get_keys ();
            keys.sort (strcmp);
            string[] result = {};
            foreach (unowned string loc in keys)
                result += loc;
            return result;
        }

        public string negotiate (string? accept_language, string? explicit_locale = null) {
            return I18n.negotiate (accept_language, locales (), default_locale, explicit_locale);
        }

        public string translate (string locale, string key, string[] args = {}) {
            string norm = I18n.normalize_locale (locale) ?? default_locale;
            string? template = lookup_message (norm, key);
            return interpolate (template ?? key, args);
        }

        public string translate_plural (string locale, string key, int64 count, string[] args = {}) {
            string norm = I18n.normalize_locale (locale) ?? default_locale;
            string? template = lookup_plural (norm, key, count);
            string[] merged = new string[args.length + 4];
            merged[0] = "count";
            merged[1] = count.to_string ();
            merged[2] = "count_formatted";
            merged[3] = I18n.format_integer (norm, count);
            for (int i = 0; i < args.length; i++)
                merged[4 + i] = args[i];
            return interpolate (template ?? key, merged);
        }

        /** Create a lightweight Translator bound to a resolved locale. */
        public Translator translator (string? locale = null) {
            string resolved = locale == null ? default_locale : negotiate (null, locale);
            return new Translator (this, resolved);
        }

        /** Create a Translator for an HTTP request, reusing request.locale when already negotiated. */
        public Translator for_request (HttpRequest request, string? explicit_locale = null) {
            string? chosen = explicit_locale;
            if ((chosen == null || chosen == "") && request.locale != null)
                chosen = request.locale;
            string? accept = request.message.get_request_headers ().get_list ("Accept-Language");
            string resolved = negotiate (accept, chosen);
            request.locale = resolved;
            return new Translator (this, resolved);
        }

        private string? lookup_message (string locale, string key) {
            string[] chain = fallback_chain (locale);
            foreach (string candidate in chain) {
                var bucket = messages.lookup (candidate);
                if (bucket != null) {
                    string? found = bucket.lookup (key);
                    if (found != null)
                        return found;
                }
            }
            return null;
        }

        private string? lookup_plural (string locale, string key, int64 count) {
            string[] chain = fallback_chain (locale);
            foreach (string candidate in chain) {
                var bucket = plurals.lookup (candidate);
                if (bucket == null)
                    continue;
                var entry = bucket.lookup (key);
                if (entry == null)
                    continue;
                if (count == 0) {
                    string? zero_form = entry.forms.lookup (PluralForm.ZERO.to_key ());
                    if (zero_form != null)
                        return zero_form;
                }
                PluralForm form = select_plural_form (candidate, count);
                string? exact = entry.forms.lookup (form.to_key ());
                if (exact != null)
                    return exact;
                string? fallback_other = entry.forms.lookup (PluralForm.OTHER.to_key ());
                if (fallback_other != null)
                    return fallback_other;
                string? fallback_one = entry.forms.lookup (PluralForm.ONE.to_key ());
                if (fallback_one != null)
                    return fallback_one;
            }
            return lookup_message (locale, key);
        }

        private PluralForm select_plural_form (string locale, int64 count) {
            var exact = plural_rules.lookup (locale);
            if (exact != null)
                return exact.selector (count);
            string lang = I18n.base_language (locale);
            var base_rule = plural_rules.lookup (lang);
            if (base_rule != null)
                return base_rule.selector (count);
            return I18n.default_plural_form (locale, count);
        }

        private string[] fallback_chain (string locale) {
            string[] chain = { locale };
            string lang = I18n.base_language (locale);
            if (lang != locale)
                chain += lang;
            if (!(default_locale in chain))
                chain += default_locale;
            string default_lang = I18n.base_language (default_locale);
            if (!(default_lang in chain))
                chain += default_lang;
            return chain;
        }

        private static string interpolate (string template, string[] args) {
            if (args.length < 2)
                return template;
            var map = new HashTable<string, string> (str_hash, str_equal);
            for (int i = 0; i + 1 < args.length; i += 2)
                map.insert (args[i], args[i + 1]);
            var result = new StringBuilder ();
            int pos = 0;
            int len = template.length;
            while (pos < len) {
                if (template[pos] == '{') {
                    int close = template.index_of_char ('}', pos + 1);
                    if (close > pos + 1) {
                        string name = template.substring (pos + 1, close - pos - 1);
                        string? replacement = map.lookup (name);
                        if (replacement != null) {
                            result.append (replacement);
                            pos = close + 1;
                            continue;
                        }
                    }
                }
                result.append_c (template[pos]);
                pos++;
            }
            return result.str;
        }
    }

    /** Locale-bound translation and formatting helper usable in HTTP routes and .vr components. */
    public class Translator : Object {
        private MessageCatalog catalog;
        public string locale { get; private set; }

        internal Translator (MessageCatalog catalog, string locale) {
            this.catalog = catalog;
            this.locale = locale;
        }

        public string t (string key) {
            return catalog.translate (locale, key);
        }

        /** Translate a message replacing {name} placeholders from flat { "name", value, ... } pairs. */
        public string format (string key, string[] args) {
            return catalog.translate (locale, key, args);
        }

        /** Translate a pluralized message, automatically supplying {count} and {count_formatted}. */
        public string n (string key, int64 count, string[] args = {}) {
            return catalog.translate_plural (locale, key, count, args);
        }

        public string format_integer (int64 value) {
            return I18n.format_integer (locale, value);
        }

        public string format_decimal (double value, int decimals = 2) {
            return I18n.format_decimal (locale, value, decimals);
        }

        public string format_date (DateTime dt) {
            return I18n.format_date (locale, dt);
        }

        public string format_datetime (DateTime dt) {
            return I18n.format_datetime (locale, dt);
        }
    }
}
