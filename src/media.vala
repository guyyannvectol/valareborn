namespace ValaReborn {
    public errordomain MediaError {
        INVALID_VALUE,
        TOO_LARGE,
        UNSUPPORTED_TYPE,
        NOT_FOUND,
        ACCESS_DENIED,
        IO
    }

    /** Metadata record for a stored media object in vr_media. */
    public class MediaRecord : Object {
        public int64 id { get; private set; }
        public string storage_key { get; private set; }
        public string original_name { get; private set; }
        public string content_type { get; private set; }
        public int64 size_bytes { get; private set; }
        public string sha256 { get; private set; }
        public string owner_identifier { get; private set; }
        public string scope { get; private set; }
        public int64 created_at { get; private set; }

        internal MediaRecord (int64 id, string storage_key, string original_name, string content_type,
                              int64 size_bytes, string sha256, string owner_identifier, string scope,
                              int64 created_at) {
            this.id = id;
            this.storage_key = storage_key;
            this.original_name = original_name;
            this.content_type = content_type;
            this.size_bytes = size_bytes;
            this.sha256 = sha256;
            this.owner_identifier = owner_identifier;
            this.scope = scope;
            this.created_at = created_at;
        }

        internal static MediaRecord from_row (Row row) {
            return new MediaRecord (
                row.get_integer (0) ?? 0,
                row.get (1) ?? "",
                row.get (2) ?? "",
                row.get (3) ?? "",
                row.get_integer (4) ?? 0,
                row.get (5) ?? "",
                row.get (6) ?? "",
                row.get (7) ?? "",
                row.get_integer (8) ?? 0
            );
        }
    }

    /** Storage backend abstraction for opaque media keys. */
    public interface MediaBackend : Object {
        public abstract void write_bytes (string storage_key, Bytes data) throws MediaError;
        public abstract Bytes read_bytes (string storage_key) throws MediaError;
        public abstract bool delete_key (string storage_key) throws MediaError;
        public abstract GenericArray<string> list_keys () throws MediaError;
        public virtual int cleanup_temp_files () throws MediaError { return 0; }
    }

    /**
     * Local filesystem media backend using opaque sharded keys (<2 hex>/<64 hex>),
     * atomic temp-file writes and strict symlink/path-traversal rejection.
     */
    public class LocalMediaBackend : Object, MediaBackend {
        public string root_directory { get; private set; }

        public LocalMediaBackend (string root_directory) throws MediaError {
            if (root_directory == "" || !root_directory.validate ())
                throw new MediaError.INVALID_VALUE ("Répertoire de stockage de médias invalide");
            string canonical = File.new_for_path (root_directory).get_path () ?? root_directory;
            if (FileUtils.test (canonical, FileTest.IS_SYMLINK))
                throw new MediaError.IO ("Le répertoire de médias ne doit pas être un lien symbolique");
            if (!FileUtils.test (canonical, FileTest.EXISTS)) {
                if (DirUtils.create_with_parents (canonical, 0700) != 0)
                    throw new MediaError.IO ("Impossible de créer le répertoire de médias : " + canonical);
            } else if (!FileUtils.test (canonical, FileTest.IS_DIR)) {
                throw new MediaError.IO ("Le chemin de médias n’est pas un répertoire : " + canonical);
            }
            this.root_directory = canonical;
        }

        private void resolve_key (string storage_key, out string shard_dir, out string full_path) throws MediaError {
            if (!MediaStore.is_valid_storage_key (storage_key))
                throw new MediaError.INVALID_VALUE ("Clé de stockage de média invalide");
            string shard = storage_key.substring (0, 2);
            string leaf = storage_key.substring (3);
            shard_dir = Path.build_filename (root_directory, shard);
            full_path = Path.build_filename (shard_dir, leaf);
            string prefix = root_directory.has_suffix ("/") ? root_directory : root_directory + "/";
            if (!full_path.has_prefix (prefix))
                throw new MediaError.INVALID_VALUE ("Chemin de stockage hors racine");
            if (FileUtils.test (shard_dir, FileTest.IS_SYMLINK) || FileUtils.test (full_path, FileTest.IS_SYMLINK))
                throw new MediaError.IO ("Lien symbolique interdit dans le stockage de médias");
        }

        public void write_bytes (string storage_key, Bytes data) throws MediaError {
            string shard_dir, target;
            resolve_key (storage_key, out shard_dir, out target);
            if (!FileUtils.test (shard_dir, FileTest.EXISTS)) {
                if (DirUtils.create_with_parents (shard_dir, 0700) != 0)
                    throw new MediaError.IO ("Impossible de créer le sous-répertoire de médias");
            }
            if (FileUtils.test (shard_dir, FileTest.IS_SYMLINK) || !FileUtils.test (shard_dir, FileTest.IS_DIR))
                throw new MediaError.IO ("Sous-répertoire de médias invalide");

            string tmp_path = Path.build_filename (shard_dir, ".tmp-" + Uuid.string_random ());
            try {
                FileUtils.set_data (tmp_path, data.get_data ());
                FileUtils.chmod (tmp_path, 0600);
                if (FileUtils.rename (tmp_path, target) != 0) {
                    FileUtils.unlink (tmp_path);
                    throw new MediaError.IO ("Impossible de finaliser l’écriture du média");
                }
            } catch (FileError error) {
                FileUtils.unlink (tmp_path);
                throw new MediaError.IO ("Écriture du média impossible : %s", error.message);
            }
        }

        public Bytes read_bytes (string storage_key) throws MediaError {
            string shard_dir, target;
            resolve_key (storage_key, out shard_dir, out target);
            if (!FileUtils.test (target, FileTest.IS_REGULAR))
                throw new MediaError.NOT_FOUND ("Média introuvable sur le disque");
            try {
                uint8[] raw;
                FileUtils.get_data (target, out raw);
                return new Bytes.take ((owned) raw);
            } catch (FileError error) {
                throw new MediaError.IO ("Lecture du média impossible : %s", error.message);
            }
        }

        public bool delete_key (string storage_key) throws MediaError {
            string shard_dir, target;
            resolve_key (storage_key, out shard_dir, out target);
            if (!FileUtils.test (target, FileTest.EXISTS))
                return false;
            if (FileUtils.unlink (target) != 0)
                throw new MediaError.IO ("Suppression du média impossible");
            return true;
        }

        public GenericArray<string> list_keys () throws MediaError {
            var keys = new GenericArray<string> ();
            try {
                var root = Dir.open (root_directory);
                string? shard;
                while ((shard = root.read_name ()) != null) {
                    if (!Regex.match_simple ("^[0-9a-f]{2}\\z", shard))
                        continue;
                    string shard_dir = Path.build_filename (root_directory, shard);
                    if (FileUtils.test (shard_dir, FileTest.IS_SYMLINK) || !FileUtils.test (shard_dir, FileTest.IS_DIR))
                        continue;
                    var sub = Dir.open (shard_dir);
                    string? leaf;
                    while ((leaf = sub.read_name ()) != null) {
                        string candidate = shard + "/" + leaf;
                        string full = Path.build_filename (shard_dir, leaf);
                        if (MediaStore.is_valid_storage_key (candidate)
                            && !FileUtils.test (full, FileTest.IS_SYMLINK)
                            && FileUtils.test (full, FileTest.IS_REGULAR))
                            keys.add (candidate);
                    }
                }
            } catch (FileError error) {
                throw new MediaError.IO ("Inventaire du stockage impossible : %s", error.message);
            }
            return keys;
        }

        public int cleanup_temp_files () throws MediaError {
            int removed = 0;
            try {
                var root = Dir.open (root_directory);
                string? shard;
                while ((shard = root.read_name ()) != null) {
                    if (!Regex.match_simple ("^[0-9a-f]{2}\\z", shard))
                        continue;
                    string shard_dir = Path.build_filename (root_directory, shard);
                    if (FileUtils.test (shard_dir, FileTest.IS_SYMLINK) || !FileUtils.test (shard_dir, FileTest.IS_DIR))
                        continue;
                    var sub = Dir.open (shard_dir);
                    string? entry;
                    while ((entry = sub.read_name ()) != null) {
                        if (!entry.has_prefix (".tmp-"))
                            continue;
                        string full = Path.build_filename (shard_dir, entry);
                        if (!FileUtils.test (full, FileTest.IS_SYMLINK) && FileUtils.unlink (full) == 0)
                            removed++;
                    }
                }
            } catch (FileError error) {
                throw new MediaError.IO ("Nettoyage temporaire impossible : %s", error.message);
            }
            return removed;
        }
    }

    /**
     * Media storage manager combining safe opaque storage, size & MIME signature verification,
     * SQL metadata, transversal AccessPolicy checks, atomic deletion and orphan cleanup.
     */
    public class MediaStore : Object {
        public const int64 DEFAULT_MAX_BYTES = 5 * 1024 * 1024;
        public const string RESOURCE_NAME = "vr_media";
        private const string SELECT_COLUMNS =
            "id, storage_key, original_name, content_type, size_bytes, sha256, owner_identifier, scope, created_at";

        public MediaBackend backend { get; private set; }
        public int64 max_bytes { get; private set; }
        private GenericSet<string> allowed_types = new GenericSet<string> (str_hash, str_equal);

        public MediaStore (MediaBackend backend, int64 max_bytes = DEFAULT_MAX_BYTES,
                           string[]? allowed_mime_types = null) throws MediaError {
            if (max_bytes < 1 || max_bytes > 100 * 1024 * 1024)
                throw new MediaError.INVALID_VALUE ("Taille maximale de média invalide");
            this.backend = backend;
            this.max_bytes = max_bytes;
            string[] defaults = { "application/pdf", "image/png", "image/jpeg", "image/webp", "text/plain" };
            string[] chosen = allowed_mime_types == null ? defaults : allowed_mime_types;
            if (chosen.length == 0)
                throw new MediaError.INVALID_VALUE ("Au moins un type MIME autorisé est requis");
            foreach (string mime in chosen) {
                string normalized = normalize_mime (mime);
                if (normalized == "")
                    throw new MediaError.INVALID_VALUE ("Type MIME invalide : " + mime);
                allowed_types.add (normalized);
            }
        }

        /** Media metadata schema; keep its SQL stable once published. */
        public static Migration migration (int version) {
            string columns =
                "storage_key TEXT NOT NULL UNIQUE CHECK (length(storage_key) BETWEEN 3 AND 128), "
                + "original_name TEXT NOT NULL CHECK (length(original_name) BETWEEN 1 AND 200), "
                + "content_type TEXT NOT NULL CHECK (length(content_type) BETWEEN 1 AND 128), "
                + "size_bytes BIGINT NOT NULL CHECK (size_bytes > 0), "
                + "sha256 TEXT NOT NULL CHECK (length(sha256) = 64), "
                + "owner_identifier TEXT NOT NULL, "
                + "scope TEXT NOT NULL CHECK (length(scope) BETWEEN 1 AND 63), "
                + "created_at BIGINT NOT NULL)";
            string idx_owner = "CREATE INDEX vr_media_owner_scope_idx ON vr_media (scope, owner_identifier, id)";
            string idx_created = "CREATE INDEX vr_media_created_idx ON vr_media (created_at)";
            return new Migration (version,
                {
                    "CREATE TABLE vr_media (id INTEGER PRIMARY KEY, " + columns,
                    idx_owner, idx_created
                },
                {
                    "CREATE TABLE vr_media (id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY, " + columns,
                    idx_owner, idx_created
                });
        }

        /** ORM Model representation of vr_media for row-level AccessPolicy scoping. */
        public static Model model () throws DatabaseError {
            return new Model.with_fields (RESOURCE_NAME, "Médias", {
                new TextField ("storage_key", "Clé", 128),
                new TextField ("original_name", "Nom", 200),
                new TextField ("content_type", "Type MIME", 128),
                new IntegerField ("size_bytes", "Taille"),
                new TextField ("sha256", "Empreinte", 64),
                new TextField.optional ("owner_identifier", "Propriétaire", 200),
                new TextField ("scope", "Périmètre", 63),
                new IntegerField ("created_at", "Date")
            });
        }

        public static bool is_valid_storage_key (string key) {
            return Regex.match_simple ("^[0-9a-f]{2}/[0-9a-f]{64}\\z", key);
        }

        public static string sanitize_filename (string raw, string content_type) {
            string clean = raw.validate () ? raw : "";
            int last_slash = int.max (clean.last_index_of_char ('/'), clean.last_index_of_char ('\\'));
            if (last_slash >= 0)
                clean = clean.substring (last_slash + 1);
            var builder = new StringBuilder ();
            unichar c;
            int index = 0;
            while (clean.get_next_char (ref index, out c)) {
                if (c < 0x20 || c == 0x7f || c == '"' || c == ';' || c == '/' || c == '\\')
                    continue;
                builder.append_unichar (c);
            }
            string result = builder.str.strip ();
            while (result.has_prefix ("."))
                result = result.substring (1);
            if (result == "")
                result = "fichier" + extension_for_mime (content_type);
            if (result.char_count () > 200)
                result = result.substring (0, result.index_of_nth_char (200));
            return result;
        }

        /** Detect and validate MIME type from file bytes (magic headers / UTF-8 check). */
        public static string? detect_mime (Bytes data, string? declared_mime = null) {
            unowned uint8[] bytes = data.get_data ();
            if (bytes.length == 0)
                return null;
            string? sniffed = sniff_magic (bytes);
            string declared = declared_mime == null ? "" : normalize_mime (declared_mime);
            if (sniffed != null) {
                if (declared != "" && declared != "application/octet-stream" && declared != sniffed)
                    return null;
                return sniffed;
            }
            if (is_valid_utf8_text (bytes)) {
                if (declared == "" || declared == "application/octet-stream" || declared == "text/plain")
                    return "text/plain";
                if (declared == "text/csv")
                    return "text/csv";
                if (declared == "application/json")
                    return is_valid_json (bytes) ? "application/json" : null;
                return null;
            }
            return null;
        }

        private static string? sniff_magic (uint8[] bytes) {
            if (bytes.length >= 5
                && bytes[0] == '%' && bytes[1] == 'P' && bytes[2] == 'D' && bytes[3] == 'F' && bytes[4] == '-')
                return "application/pdf";
            if (bytes.length >= 8
                && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4e && bytes[3] == 0x47
                && bytes[4] == 0x0d && bytes[5] == 0x0a && bytes[6] == 0x1a && bytes[7] == 0x0a)
                return "image/png";
            if (bytes.length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff)
                return "image/jpeg";
            if (bytes.length >= 12
                && bytes[0] == 'R' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == 'F'
                && bytes[8] == 'W' && bytes[9] == 'E' && bytes[10] == 'B' && bytes[11] == 'P')
                return "image/webp";
            if (bytes.length >= 6
                && bytes[0] == 'G' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == '8'
                && (bytes[4] == '7' || bytes[4] == '9') && bytes[5] == 'a')
                return "image/gif";
            return null;
        }

        private static bool is_valid_utf8_text (uint8[] bytes) {
            for (int i = 0; i < bytes.length; i++) {
                if (bytes[i] == 0)
                    return false;
            }
            var text = new uint8[bytes.length + 1];
            Memory.copy (text, bytes, bytes.length);
            return ((string) text).validate ();
        }

        private static bool is_valid_json (uint8[] bytes) {
            var parser = new Json.Parser ();
            try {
                return parser.load_from_data ((string) bytes, (ssize_t) bytes.length);
            } catch (Error error) {
                return false;
            }
        }

        private static string normalize_mime (string raw) {
            string main_part = raw.split (";", 2)[0].strip ().ascii_down ();
            return Regex.match_simple ("^[a-z0-9][a-z0-9.+-]*/[a-z0-9][a-z0-9.+-]*\\z", main_part)
                ? main_part : "";
        }

        private static string extension_for_mime (string mime) {
            switch (mime) {
                case "application/pdf": return ".pdf";
                case "image/png": return ".png";
                case "image/jpeg": return ".jpg";
                case "image/webp": return ".webp";
                case "image/gif": return ".gif";
                case "text/plain": return ".txt";
                case "text/csv": return ".csv";
                case "application/json": return ".json";
                default: return ".bin";
            }
        }

        private static string generate_storage_key () throws MediaError {
            try {
                string token = random_token ();
                return token.substring (0, 2) + "/" + token;
            } catch (AuthError error) {
                throw new MediaError.IO ("Génération de clé de média impossible : %s", error.message);
            }
        }

        /** Store bytes with opaque naming, size/MIME checks and SQL metadata rollback on DB failure. */
        public MediaRecord save (Database db, string scope, string owner_identifier,
                                 string original_name, string? declared_content_type, Bytes data)
                                 throws DatabaseError, MediaError {
            if (!Model.is_identifier (scope))
                throw new MediaError.INVALID_VALUE ("Périmètre de média invalide : " + scope);
            if (!owner_identifier.validate () || owner_identifier.length > 200)
                throw new MediaError.INVALID_VALUE ("Propriétaire de média invalide");
            int64 size = (int64) data.get_size ();
            if (size <= 0)
                throw new MediaError.INVALID_VALUE ("Le fichier est vide");
            if (size > max_bytes)
                throw new MediaError.TOO_LARGE ("Fichier trop volumineux (maximum %" + int64.FORMAT + " octets)", max_bytes);

            string? verified_mime = detect_mime (data, declared_content_type);
            if (verified_mime == null || !allowed_types.contains (verified_mime))
                throw new MediaError.UNSUPPORTED_TYPE ("Type de fichier non autorisé ou contenu incohérent");

            string safe_name = sanitize_filename (original_name, verified_mime);
            string storage_key = generate_storage_key ();
            string digest = Checksum.compute_for_bytes (ChecksumType.SHA256, data);
            int64 created = now_seconds ();

            backend.write_bytes (storage_key, data);
            try {
                var rows = db.query (
                    "INSERT INTO vr_media (storage_key, original_name, content_type, size_bytes, sha256, "
                    + "owner_identifier, scope, created_at) "
                    + "VALUES ($1, $2, $3, $4, $5, $6, $7, $8) RETURNING id",
                    { storage_key, safe_name, verified_mime, size.to_string (), digest,
                      owner_identifier, scope, created.to_string () });
                int64 id = rows[0].get_integer (0) ?? 0;
                return new MediaRecord (id, storage_key, safe_name, verified_mime, size, digest,
                    owner_identifier, scope, created);
            } catch (DatabaseError error) {
                try { backend.delete_key (storage_key); }
                catch (MediaError cleanup_err) { warning ("%s", cleanup_err.message); }
                throw error;
            }
        }

        public MediaRecord save_upload (Database db, string scope, string owner_identifier, FormFile file)
                                        throws DatabaseError, MediaError {
            return save (db, scope, owner_identifier, file.filename, file.content_type, file.bytes);
        }

        public MediaRecord? find (Database db, int64 id) throws DatabaseError {
            if (id <= 0)
                return null;
            var rows = db.query ("SELECT " + SELECT_COLUMNS + " FROM vr_media WHERE id = $1", { id.to_string () });
            return rows.length == 0 ? null : MediaRecord.from_row (rows[0]);
        }

        public Bytes read_data (MediaRecord record) throws MediaError {
            return backend.read_bytes (record.storage_key);
        }

        public GenericArray<MediaRecord> list (Database db, string? scope = null,
                                               string? owner_identifier = null, int limit = 100, int offset = 0)
                                               throws DatabaseError {
            if (limit < 1 || limit > 1000 || offset < 0)
                throw new DatabaseError.INVALID_VALUE ("Pagination invalide");
            var where = new StringBuilder ();
            string?[] params = {};
            if (scope != null) {
                params += scope;
                where.append (" WHERE scope = $%d".printf (params.length));
            }
            if (owner_identifier != null) {
                params += owner_identifier;
                where.append (where.len == 0 ? " WHERE " : " AND ");
                where.append ("owner_identifier = $%d".printf (params.length));
            }
            params += limit.to_string ();
            int lim_idx = params.length;
            params += offset.to_string ();
            int off_idx = params.length;
            var rows = db.query ("SELECT " + SELECT_COLUMNS + " FROM vr_media" + where.str
                + " ORDER BY id DESC LIMIT $%d OFFSET $%d".printf (lim_idx, off_idx), params);
            var records = new GenericArray<MediaRecord> ();
            for (uint i = 0; i < rows.length; i++)
                records.add (MediaRecord.from_row (rows[i]));
            return records;
        }

        /** List media records allowed by AccessPolicy for principal. */
        public GenericArray<MediaRecord> list_authorized (Database db, AccessPolicy policy,
                                                          AccessPrincipal principal, string action = "view",
                                                          int limit = 100, int offset = 0) throws DatabaseError {
            Filter[]? allowed = policy.scope_for (principal, RESOURCE_NAME, action);
            var records = new GenericArray<MediaRecord> ();
            if (allowed == null)
                return records;
            var rows = model ().query ().where (allowed).order ("id", true).limit (limit).offset (offset).list (db);
            for (uint i = 0; i < rows.length; i++)
                records.add (MediaRecord.from_row (rows[i]));
            return records;
        }

        /** Delete metadata row first, then physical object (any interrupted file is reclaimed by cleanup_orphans). */
        public bool remove (Database db, int64 id) throws DatabaseError, MediaError {
            if (id <= 0)
                return false;
            var rows = db.query ("DELETE FROM vr_media WHERE id = $1 RETURNING storage_key", { id.to_string () });
            if (rows.length == 0)
                return false;
            string? storage_key = rows[0].get (0);
            if (storage_key != null)
                backend.delete_key (storage_key);
            return true;
        }

        /** Check AccessPolicy row-level scope before deleting a media record and its stored file. */
        public bool remove_authorized (Database db, AccessPolicy policy, AccessPrincipal principal,
                                       int64 id, string action = "delete") throws DatabaseError, MediaError {
            if (!policy.can (principal, RESOURCE_NAME, action, id.to_string ()))
                throw new MediaError.ACCESS_DENIED ("Suppression non autorisée");
            var existing = find (db, id);
            if (existing == null)
                return false;
            if (!policy.can_access_record (db, principal, model (), action, id))
                throw new MediaError.ACCESS_DENIED ("Média hors périmètre autorisé");
            return remove (db, id);
        }

        /** Delete orphaned storage objects absent from vr_media and clean up stale temp files. */
        public int cleanup_orphans (Database db) throws DatabaseError, MediaError {
            var known = new GenericSet<string> (str_hash, str_equal);
            var rows = db.query ("SELECT storage_key FROM vr_media");
            for (uint i = 0; i < rows.length; i++) {
                string? key = rows[i].get (0);
                if (key != null)
                    known.add (key);
            }
            int removed = backend.cleanup_temp_files ();
            var stored = backend.list_keys ();
            for (uint i = 0; i < stored.length; i++) {
                if (!known.contains (stored[i])) {
                    if (backend.delete_key (stored[i]))
                        removed++;
                }
            }
            return removed;
        }

        /** Serve a private media download guarded by AccessPolicy with hardened headers. */
        public void serve_download (HttpRequest request, Database db, AccessPolicy policy,
                                    int64 id, string action = "download", bool attachment = true) {
            var principal = request.principal ?? new AccessPrincipal.anonymous ();
            var headers = request.message.get_response_headers ();
            headers.replace ("Cache-Control", "private, no-store");
            headers.replace ("X-Content-Type-Options", "nosniff");
            if (!policy.can (principal, RESOURCE_NAME, action, id.to_string ())) {
                if (principal.kind == PrincipalKind.ANONYMOUS)
                    request.respond (401, "text/plain; charset=utf-8", "Authentification requise");
                else
                    request.respond (403, "text/plain; charset=utf-8", "Accès refusé");
                return;
            }
            try {
                var record = find (db, id);
                if (record == null) {
                    request.respond (404, "text/plain; charset=utf-8", "Média introuvable");
                    return;
                }
                if (!policy.can_access_record (db, principal, model (), action, id)) {
                    request.respond (403, "text/plain; charset=utf-8", "Accès refusé");
                    return;
                }
                Bytes bytes = read_data (record);
                headers.replace ("Content-Security-Policy", "default-src 'none'; sandbox");
                headers.replace ("Content-Disposition",
                    format_content_disposition (record.original_name, attachment));
                request.respond_bytes (200, record.content_type, bytes);
            } catch (MediaError error) {
                if (error is MediaError.NOT_FOUND)
                    request.respond (404, "text/plain; charset=utf-8", "Média introuvable");
                else
                    request.respond (500, "text/plain; charset=utf-8", "Erreur de lecture du média");
            } catch (DatabaseError error) {
                request.respond (500, "text/plain; charset=utf-8", "Erreur SQL");
            }
        }

        private static string format_content_disposition (string filename, bool attachment) {
            var ascii = new StringBuilder ();
            for (int i = 0; i < filename.length; i++) {
                uint8 b = (uint8) filename[i];
                if (b >= 0x20 && b <= 0x7e && b != '"' && b != '\\' && b != ';')
                    ascii.append_c ((char) b);
                else
                    ascii.append_c ('_');
            }
            string fallback = ascii.len == 0 ? "fichier" : ascii.str;
            string encoded = Uri.escape_string (filename, ".-_", false);
            return "%s; filename=\"%s\"; filename*=UTF-8''%s".printf (
                attachment ? "attachment" : "inline", fallback, encoded);
        }
    }
}
