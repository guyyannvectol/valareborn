namespace ValaReborn {
    public enum RenderMode {
        STATIC,
        INTERACTIVE_SERVER,
        INTERACTIVE_WEBASSEMBLY,
        INTERACTIVE_AUTO
    }

    public errordomain RenderError {
        INCOMPATIBLE_MODE,
        MISSING_MODULE,
        SERVER_REQUIRED,
        INVALID_SLOT,
        INVALID_KEY
    }

    public delegate Component ComponentFactory ();
    public delegate void ComponentUpdater (Component existing);

    public abstract class Component : Object {
        public virtual RenderMode? get_render_mode () { return null; }
        public virtual bool prerender { get { return true; } }
        public virtual string? wasm_module { owned get { return null; } }
        public virtual int browser_state { get { return 0; } }
        /** Non-null selects the WebAssembly UTF-8 state ABI (including for an empty state). */
        public virtual string? browser_state_text { owned get { return null; } }
        /** Serializable state for an explicitly resumable public page. Null opts out. */
        public virtual string? save_circuit_state () { return null; }
        /** Restore a snapshot into a fresh instance. Return false for incompatible state. */
        public virtual bool restore_circuit_state (string state) { return false; }
        /** Called when a server component is mounted into a live page tree. */
        public virtual void on_mount () {}
        /** Called asynchronously when a server component attaches to a live circuit. */
        public virtual async void on_mount_async (Cancellable cancellable) {}
        /** Called when a server component is removed during reconciliation or circuit close. */
        public virtual void on_unmount () {}
        /** Optional dynamic child list for keyed reconciliation on server components. */
        public virtual Mount[]? get_children () { return null; }

        public abstract string render ();
        internal signal void render_requested ();

        /** Request a view update during an event or asynchronously on a live server circuit. */
        public void request_render () {
            render_requested ();
        }

        public virtual bool dispatch (int event_id) { return false; }
        public virtual bool dispatch_payload (int event_id, string payload) {
            return payload == "" && dispatch (event_id);
        }
    }

    /** A static wrapper with optional <!--vr-slot:name--> insertion points. */
    public abstract class Layout : Component {
        public override RenderMode? get_render_mode () { return RenderMode.STATIC; }
    }

    /** A component instance and its children. Construct a new tree for each page. */
    public class Mount : Object {
        public Component? component { get; private set; }
        internal RenderMode? mode;
        internal bool? prerender;
        internal ComponentFactory? factory;
        internal ComponentUpdater? updater;
        public Mount[] children;
        /** Optional stable instance key among siblings, required for dynamic child lists. */
        public string? key { get; set; }
        /** Optional stable instance key with a schema version, for dev reload of WebAssembly state. */
        public string? dev_state_key { get; set; }
        /** When nested under a Layout, use this named slot instead of "default". */
        public string slot_name { get; set; default = "default"; }

        public Mount (Component component, RenderMode? mode = null,
                      bool? prerender = null, Mount[]? children = null) {
            this.component = component;
            this.mode = mode;
            this.prerender = prerender;
            this.children = children ?? new Mount[0];
        }

        /** Lazy keyed child mount. Reuses the existing instance for the same key on reconciliation. */
        public Mount.keyed (string key, owned ComponentFactory create,
                            owned ComponentUpdater? update = null,
                            RenderMode? mode = null, bool? prerender = null) {
            this.key = key;
            this.factory = (owned) create;
            this.updater = (owned) update;
            this.mode = mode;
            this.prerender = prerender;
            this.children = new Mount[0];
        }

        internal Component? resolve () {
            if (component == null && factory != null)
                component = factory ();
            return component;
        }
    }

    internal class Asset : Object {
        public Bytes bytes;
        public string content_type;
        public string revision;

        public Asset (Bytes bytes, string content_type) {
            this.bytes = bytes;
            this.content_type = content_type;
            revision = Checksum.compute_for_bytes (ChecksumType.SHA256, bytes);
        }
    }

    internal class MountedNode : Object {
        public int id;
        public string? key;
        public Component component;
        public RenderMode mode;
        public bool prerender;
        public bool server;
        public bool dynamic_children;
        public Cancellable cancellable = new Cancellable ();
        public GenericArray<MountedNode> children = new GenericArray<MountedNode> ();

        public MountedNode (int id, string? key, Component component, RenderMode mode,
                            bool prerender, bool server, bool dynamic_children) {
            this.id = id;
            this.key = key;
            this.component = component;
            this.mode = mode;
            this.prerender = prerender;
            this.server = server;
            this.dynamic_children = dynamic_children;
        }
    }

    internal class MountedChild : Object {
        public int id;
        public string html;

        public MountedChild (int id, string html) {
            this.id = id;
            this.html = html;
        }
    }

    internal class ChildPatch : Object {
        public int parent_id;
        public int[] order;
        public int[] removed;
        public MountedChild[] added;

        public ChildPatch (int parent_id, int[] order, int[] removed, MountedChild[] added) {
            this.parent_id = parent_id;
            this.order = order;
            this.removed = removed;
            this.added = added;
        }

        public string to_frame () {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("parent");
            builder.add_int_value (parent_id);
            builder.set_member_name ("order");
            builder.begin_array ();
            foreach (int id in order)
                builder.add_int_value (id);
            builder.end_array ();
            builder.set_member_name ("removed");
            builder.begin_array ();
            foreach (int id in removed)
                builder.add_int_value (id);
            builder.end_array ();
            builder.set_member_name ("added");
            builder.begin_array ();
            foreach (var child in added) {
                builder.begin_object ();
                builder.set_member_name ("id");
                builder.add_int_value (child.id);
                builder.set_member_name ("html");
                builder.add_string_value (child.html);
                builder.end_object ();
            }
            builder.end_array ();
            builder.end_object ();
            var generator = new Json.Generator ();
            generator.set_root (builder.get_root ());
            return "children\n" + generator.to_data (null);
        }
    }

    internal class PageUpdate : Object {
        public int[] views = {};
        public ChildPatch[] patches = {};
    }

    internal delegate void LiveFlush (int[] views, ChildPatch[] patches);

    internal class RenderedPage : Object {
        public string html;
        public HashTable<int, Component> server_components =
            new HashTable<int, Component> (direct_hash, direct_equal);
        public HashTable<int, MountedNode> nodes =
            new HashTable<int, MountedNode> (direct_hash, direct_equal);
        public HashTable<int, string> initial_views =
            new HashTable<int, string> (direct_hash, direct_equal);
        public MountedNode? root_node;
        public HashTable<string, Asset>? assets;
        public bool development;
        public int next_id;
        public bool has_browser_components;
        public int64 expires_at;
        private bool dispatching;
        private bool disposed;
        private GenericSet<Component> requested = new GenericSet<Component> (direct_hash, direct_equal);
        private GenericSet<Component> async_dirty = new GenericSet<Component> (direct_hash, direct_equal);
        private LiveFlush? live_flush;
        private Source? async_flush_source;

        public void register_server (int id, Component component, MountedNode node) {
            server_components.insert (id, component);
            nodes.insert (id, node);
            component.render_requested.connect (queue_render);
            component.on_mount ();
        }

        public void activate_live (owned LiveFlush flush) {
            if (disposed)
                return;
            live_flush = (owned) flush;
            if (root_node != null)
                start_async_mount_subtree (root_node);
        }

        private void start_async_mount_subtree (MountedNode node) {
            if (node.server && server_components.contains (node.id))
                node.component.on_mount_async.begin (node.cancellable);
            for (uint i = 0; i < node.children.length; i++)
                start_async_mount_subtree (node.children[i]);
        }

        private void queue_render (Component component) {
            if (disposed)
                return;
            if (dispatching) {
                requested.add (component);
            } else if (live_flush != null) {
                async_dirty.add (component);
                schedule_async_flush ();
            }
        }

        private void schedule_async_flush () {
            if (async_flush_source != null || disposed)
                return;
            var source = new IdleSource ();
            source.set_priority (Priority.DEFAULT);
            source.set_callback (() => {
                flush_async ();
                return Source.REMOVE;
            });
            source.attach (MainContext.get_thread_default ());
            async_flush_source = source;
        }

        private void flush_async () {
            async_flush_source = null;
            if (disposed || live_flush == null || async_dirty.length == 0) {
                async_dirty.remove_all ();
                return;
            }
            var dirty = new GenericSet<Component> (direct_hash, direct_equal);
            foreach (var component in async_dirty.get_values ())
                dirty.add (component);
            async_dirty.remove_all ();

            dispatching = true;
            var newly_added = new GenericSet<int> (direct_hash, direct_equal);
            var patch_list = new GenericArray<ChildPatch> ();
            if (root_node != null)
                reconcile_tree (root_node, dirty, newly_added, patch_list);
            foreach (var req in requested.get_values ())
                dirty.add (req);
            requested.remove_all ();
            dispatching = false;

            var view_list = new GenericArray<int> ();
            if (root_node != null)
                collect_dirty_views (root_node, 0, dirty, newly_added, view_list);
            int[] views = new int[view_list.length];
            for (uint i = 0; i < view_list.length; i++)
                views[i] = view_list[i];
            ChildPatch[] patches = new ChildPatch[patch_list.length];
            for (uint i = 0; i < patch_list.length; i++)
                patches[i] = patch_list[i];
            if ((views.length > 0 || patches.length > 0) && live_flush != null && !disposed)
                live_flush (views, patches);
        }

        public void dispose_page () {
            if (disposed)
                return;
            disposed = true;
            if (async_flush_source != null) {
                async_flush_source.destroy ();
                async_flush_source = null;
            }
            live_flush = null;
            async_dirty.remove_all ();
            if (root_node != null)
                unmount_subtree (root_node);
            server_components.remove_all ();
            nodes.remove_all ();
            initial_views.remove_all ();
            root_node = null;
        }

        private void unmount_subtree (MountedNode node) {
            for (uint i = 0; i < node.children.length; i++)
                unmount_subtree (node.children[i]);
            node.children.length = 0;
            node.cancellable.cancel ();
            async_dirty.remove (node.component);
            if (node.server && server_components.contains (node.id)) {
                node.component.render_requested.disconnect (queue_render);
                server_components.remove (node.id);
                nodes.remove (node.id);
                node.component.on_unmount ();
            }
        }

        private void mark_subtree_ids (MountedNode node, GenericSet<int> set) {
            set.add (node.id);
            for (uint i = 0; i < node.children.length; i++)
                mark_subtree_ids (node.children[i], set);
        }

        private void reconcile_tree (MountedNode node, GenericSet<Component> dirty,
                                     GenericSet<int> newly_added, GenericArray<ChildPatch> patches) {
            if (node.server && node.dynamic_children && dirty.contains (node.component))
                reconcile_children (node, dirty, newly_added, patches);
            for (uint i = 0; i < node.children.length; i++)
                reconcile_tree (node.children[i], dirty, newly_added, patches);
        }

        private void reconcile_children (MountedNode parent, GenericSet<Component> dirty,
                                         GenericSet<int> newly_added, GenericArray<ChildPatch> patches) {
            var desired = parent.component.get_children ();
            if (desired == null)
                return;
            var seen_keys = new GenericSet<string> (str_hash, str_equal);
            foreach (var child_mount in desired) {
                if (!Renderer.valid_key (child_mount.key) || !seen_keys.add (child_mount.key)) {
                    warning ("Clé d’enfant invalide ou dupliquée lors de la réconciliation : %s",
                        child_mount.key ?? "(null)");
                    return;
                }
            }
            var old_by_key = new HashTable<string, MountedNode> (str_hash, str_equal);
            for (uint i = 0; i < parent.children.length; i++) {
                var child = parent.children[i];
                if (child.key != null)
                    old_by_key.insert (child.key, child);
            }

            var next_children = new GenericArray<MountedNode> ();
            var kept = new GenericSet<int> (direct_hash, direct_equal);
            int[] order = {};
            MountedChild[] added = {};
            foreach (var child_mount in desired) {
                var existing = old_by_key.lookup (child_mount.key);
                bool reuse = existing != null && !kept.contains (existing.id)
                    && (child_mount.factory != null || existing.component == child_mount.component);
                if (reuse) {
                    kept.add (existing.id);
                    next_children.add (existing);
                    order += existing.id;
                    if (child_mount.updater != null) {
                        requested.remove_all ();
                        child_mount.updater (existing.component);
                        foreach (var req in requested.get_values ())
                            dirty.add (req);
                        requested.remove_all ();
                    }
                    continue;
                }
                try {
                    string fragment;
                    var renderer = new Renderer.for_page (this, assets ?? new HashTable<string, Asset> (str_hash, str_equal),
                        development);
                    var mounted = renderer.render_fragment (child_mount, parent.mode, parent.prerender, out fragment);
                    next_children.add (mounted);
                    order += mounted.id;
                    added += new MountedChild (mounted.id, fragment);
                    mark_subtree_ids (mounted, newly_added);
                } catch (RenderError error) {
                    for (uint j = 0; j < next_children.length; j++) {
                        if (!kept.contains (next_children[j].id))
                            unmount_subtree (next_children[j]);
                    }
                    warning ("Insertion d’enfant impossible : %s", error.message);
                    return;
                }
            }

            int[] removed = {};
            for (uint i = 0; i < parent.children.length; i++) {
                var old_child = parent.children[i];
                if (!kept.contains (old_child.id)) {
                    removed += old_child.id;
                    unmount_subtree (old_child);
                }
            }

            bool order_changed = next_children.length != parent.children.length;
            if (!order_changed) {
                for (uint i = 0; i < next_children.length; i++) {
                    if (next_children[i].id != parent.children[i].id) {
                        order_changed = true;
                        break;
                    }
                }
            }
            parent.children = (owned) next_children;
            if (live_flush != null) {
                for (uint i = 0; i < parent.children.length; i++) {
                    var child = parent.children[i];
                    if (!kept.contains (child.id))
                        start_async_mount_subtree (child);
                }
            }
            if (added.length > 0 || removed.length > 0 || order_changed)
                patches.add (new ChildPatch (parent.id, order, removed, added));
        }

        private void collect_dirty_views (MountedNode node, int target_id, GenericSet<Component> dirty,
                                          GenericSet<int> newly_added, GenericArray<int> views) {
            if (node.server && node.id != target_id && !newly_added.contains (node.id)
                && server_components.contains (node.id) && dirty.contains (node.component))
                views.add (node.id);
            for (uint i = 0; i < node.children.length; i++)
                collect_dirty_views (node.children[i], target_id, dirty, newly_added, views);
        }

        public PageUpdate dispatch_update (int id, int event_id, string payload) {
            var update = new PageUpdate ();
            var target = server_components.lookup (id);
            if (target == null || dispatching || disposed)
                return update;
            dispatching = true;
            bool accepted = target.dispatch_payload (event_id, payload);
            if (!accepted) {
                dispatching = false;
                requested.remove_all ();
                return update;
            }
            var dirty = new GenericSet<Component> (direct_hash, direct_equal);
            dirty.add (target);
            foreach (var req in requested.get_values ())
                dirty.add (req);
            requested.remove_all ();

            var newly_added = new GenericSet<int> (direct_hash, direct_equal);
            var patch_list = new GenericArray<ChildPatch> ();
            if (root_node != null)
                reconcile_tree (root_node, dirty, newly_added, patch_list);
            dispatching = false;
            requested.remove_all ();

            var view_list = new GenericArray<int> ();
            if (server_components.contains (id) && !newly_added.contains (id))
                view_list.add (id);
            if (root_node != null)
                collect_dirty_views (root_node, id, dirty, newly_added, view_list);
            int[] views = new int[view_list.length];
            for (uint i = 0; i < view_list.length; i++)
                views[i] = view_list[i];
            ChildPatch[] patches = new ChildPatch[patch_list.length];
            for (uint i = 0; i < patch_list.length; i++)
                patches[i] = patch_list[i];
            update.views = (owned) views;
            update.patches = (owned) patches;
            return update;
        }

        public int[] dispatch_event (int id, int event_id, string payload) {
            return dispatch_update (id, event_id, payload).views;
        }
    }

    internal class Renderer : Object {
        private HashTable<string, Asset> assets;
        private RenderedPage page;
        private StringBuilder html = new StringBuilder ();
        private bool exporting;
        private bool development;

        public Renderer (HashTable<string, Asset> assets, bool exporting, bool development = false) {
            this.assets = assets;
            this.exporting = exporting;
            this.development = development;
            this.page = new RenderedPage ();
            this.page.assets = assets;
            this.page.development = development;
        }

        internal Renderer.for_page (RenderedPage page, HashTable<string, Asset> assets, bool development) {
            this.page = page;
            this.assets = assets;
            this.exporting = false;
            this.development = development;
        }

        internal static bool valid_key (string? key) {
            return key != null && Regex.match_simple ("^[a-zA-Z0-9_.:-]{1,128}\\z", key);
        }

        public RenderedPage render (Mount root, RenderMode global_mode) throws RenderError {
            page.root_node = append_mount (root, RenderMode.STATIC, global_mode, true, false);
            page.html = html.str;
            return page;
        }

        public MountedNode render_fragment (Mount root, RenderMode parent_mode, bool inherited_prerender,
                                            out string fragment) throws RenderError {
            var node = append_mount (root, parent_mode, parent_mode, true, true);
            fragment = html.str;
            return node;
        }

        private MountedNode append_mount (Mount mount, RenderMode parent, RenderMode fallback,
                                          bool inherited_prerender, bool require_key) throws RenderError {
            if (require_key && !valid_key (mount.key))
                throw new RenderError.INVALID_KEY ("Clé stable requise et valide pour un enfant dynamique");
            if (mount.key != null && !valid_key (mount.key))
                throw new RenderError.INVALID_KEY ("Clé de composant invalide : " + mount.key);
            var component = mount.resolve ();
            if (component == null)
                throw new RenderError.INVALID_KEY ("Composant absent pour le montage");
            RenderMode mode = mount.mode ?? component.get_render_mode () ?? fallback;
            if (component is Layout && mode != RenderMode.STATIC)
                throw new RenderError.INCOMPATIBLE_MODE ("Un layout doit rester statique");
            if (parent != RenderMode.STATIC && parent != mode)
                throw new RenderError.INCOMPATIBLE_MODE (
                    "%s ne peut pas être imbriqué dans %s".printf (mode.to_string (), parent.to_string ()));

            var dynamic = component.get_children ();
            if (dynamic != null && (mount.children.length > 0 || component is Layout))
                throw new RenderError.INCOMPATIBLE_MODE (
                    "Les enfants dynamiques ne peuvent pas être combinés avec Mount.children ou Layout");
            if (dynamic != null && mode != RenderMode.STATIC && mode != RenderMode.INTERACTIVE_SERVER)
                throw new RenderError.INCOMPATIBLE_MODE (
                    "Les enfants dynamiques exigent Static ou InteractiveServer");

            bool prerender = parent == RenderMode.STATIC
                ? (mount.prerender ?? component.prerender) : inherited_prerender;
            int id = ++page.next_id;
            bool server = mode == RenderMode.INTERACTIVE_SERVER || mode == RenderMode.INTERACTIVE_AUTO;
            bool browser = mode == RenderMode.INTERACTIVE_WEBASSEMBLY || mode == RenderMode.INTERACTIVE_AUTO;
            if (exporting && server)
                throw new RenderError.SERVER_REQUIRED ("Ce composant interactif nécessite un serveur");

            string? module_url = null;
            if (browser) {
                string? path = component.wasm_module;
                var asset = path == null ? null : assets.lookup (path);
                if (asset == null || asset.content_type != "application/wasm")
                    throw new RenderError.MISSING_MODULE (
                        "Module WebAssembly absent pour %s".printf (component.get_type ().name ()));
                module_url = "%s?v=%s".printf (path, asset.revision);
                page.has_browser_components = true;
            }
            var node = new MountedNode (id, mount.key, component, mode, prerender, server, dynamic != null);
            if (server)
                page.register_server (id, component, node);

            html.append_printf ("<div data-vr-component=\"%d\"", id);
            if (server || browser) {
                string host = server && browser ? "auto" : (server ? "server" : "wasm");
                html.append_printf (" data-vr-mode=\"%s\"", host);
            }
            if (mount.key != null)
                html.append_printf (" data-vr-key=\"%s\"", Markup.escape_text (mount.key));
            if (module_url != null) {
                html.append_printf (" data-vr-module=\"%s\"", Markup.escape_text (module_url));
                string? text = component.browser_state_text;
                if (text != null)
                    html.append_printf (" data-vr-initial-text=\"%s\"", Base64.encode (text.data));
                else
                    html.append_printf (" data-vr-initial=\"%d\"", component.browser_state);
            }
            if (development && browser && mount.dev_state_key != null)
                html.append_printf (" data-vr-dev-state=\"%s\"", Markup.escape_text (mount.dev_state_key));

            html.append ("><div data-vr-view>");
            if (component is Layout) {
                append_layout (component.render (), mount.children, fallback, inherited_prerender, node);
                html.append ("</div></div>");
                return node;
            }
            if (mode == RenderMode.STATIC || prerender) {
                string rendered = component.render ();
                if (server)
                    page.initial_views.insert (id, rendered);
                html.append (rendered);
            }
            html.append ("</div>");
            Mount[] child_list = dynamic ?? mount.children;
            var sibling_keys = new GenericSet<string> (str_hash, str_equal);
            foreach (var child in child_list) {
                if (dynamic != null && !valid_key (child.key))
                    throw new RenderError.INVALID_KEY ("Chaque enfant dynamique doit déclarer une clé valide");
                if (child.key != null && !sibling_keys.add (child.key))
                    throw new RenderError.INVALID_KEY ("Clé d’enfant dupliquée : " + child.key);
                node.children.add (append_mount (child, mode, mode, prerender, dynamic != null));
            }
            html.append ("</div>");
            return node;
        }

        private void append_layout (string template, Mount[] children, RenderMode fallback, bool prerender,
                                    MountedNode parent) throws RenderError {
            var slots = new GenericSet<string> (str_hash, str_equal);
            var sibling_keys = new GenericSet<string> (str_hash, str_equal);
            foreach (var child in children) {
                if (child.key != null) {
                    if (!valid_key (child.key))
                        throw new RenderError.INVALID_KEY ("Clé de composant invalide : " + child.key);
                    if (!sibling_keys.add (child.key))
                        throw new RenderError.INVALID_KEY ("Clé d’enfant dupliquée : " + child.key);
                }
            }
            int position = 0;
            const string opening = "<!--vr-slot:";
            const string closing = "-->";
            while (true) {
                int start = template.index_of (opening, position);
                if (start < 0)
                    break;
                html.append_len (template.substring (position, start - position), start - position);
                int name_start = start + opening.length;
                int end = template.index_of (closing, name_start);
                if (end < 0)
                    throw new RenderError.INVALID_SLOT ("Marqueur de slot non terminé");
                string name = template.substring (name_start, end - name_start);
                if (!Regex.match_simple ("^[a-z][a-z0-9_-]*\\z", name) || !slots.add (name))
                    throw new RenderError.INVALID_SLOT ("Nom de slot invalide ou dupliqué : " + name);
                foreach (var child in children)
                    if (child.slot_name == name)
                        parent.children.add (append_mount (child, RenderMode.STATIC, fallback, prerender, false));
                position = end + closing.length;
            }
            html.append (template.substring (position));
            foreach (var child in children)
                if (!slots.contains (child.slot_name))
                    throw new RenderError.INVALID_SLOT ("Slot absent du layout : " + child.slot_name);
        }
    }
}
