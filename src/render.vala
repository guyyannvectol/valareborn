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
        SERVER_REQUIRED
    }

    public abstract class Component : Object {
        public virtual RenderMode? get_render_mode () { return null; }
        public virtual bool prerender { get { return true; } }
        public virtual string? wasm_module { owned get { return null; } }
        public virtual int browser_state { get { return 0; } }
        /** Non-null selects the WebAssembly UTF-8 state ABI (including for an empty state). */
        public virtual string? browser_state_text { owned get { return null; } }

        public abstract string render ();
        public virtual bool dispatch (int event_id) { return false; }
        public virtual bool dispatch_payload (int event_id, string payload) {
            return payload == "" && dispatch (event_id);
        }
    }

    /** A component instance and its children. Construct a new tree for each page. */
    public class Mount : Object {
        public Component component { get; private set; }
        internal RenderMode? mode;
        internal bool? prerender;
        public Mount[] children;
        /** Optional stable instance key with a schema version, for dev reload of WebAssembly state. */
        public string? dev_state_key { get; set; }

        public Mount (Component component, RenderMode? mode = null,
                      bool? prerender = null, Mount[]? children = null) {
            this.component = component;
            this.mode = mode;
            this.prerender = prerender;
            this.children = children ?? new Mount[0];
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

    internal class RenderedPage : Object {
        public string html;
        public HashTable<int, Component> server_components =
            new HashTable<int, Component> (direct_hash, direct_equal);
        public bool has_browser_components;
        public int64 expires_at;
    }

    internal class Renderer : Object {
        private HashTable<string, Asset> assets;
        private RenderedPage page = new RenderedPage ();
        private StringBuilder html = new StringBuilder ();
        private int next_id;
        private bool exporting;
        private bool development;

        public Renderer (HashTable<string, Asset> assets, bool exporting, bool development = false) {
            this.assets = assets;
            this.exporting = exporting;
            this.development = development;
        }

        public RenderedPage render (Mount root, RenderMode global_mode) throws RenderError {
            append_mount (root, RenderMode.STATIC, global_mode, true);
            page.html = html.str;
            return page;
        }

        private void append_mount (Mount mount, RenderMode parent, RenderMode fallback,
                                   bool inherited_prerender) throws RenderError {
            var component = mount.component;
            RenderMode mode = mount.mode ?? component.get_render_mode () ?? fallback;
            if (parent != RenderMode.STATIC && parent != mode)
                throw new RenderError.INCOMPATIBLE_MODE (
                    "%s ne peut pas être imbriqué dans %s".printf (mode.to_string (), parent.to_string ()));

            bool prerender = parent == RenderMode.STATIC
                ? (mount.prerender ?? component.prerender) : inherited_prerender;
            int id = ++next_id;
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
            if (server)
                page.server_components.insert (id, component);

            html.append_printf ("<div data-vr-component=\"%d\"", id);
            if (server || browser) {
                string host = server && browser ? "auto" : (server ? "server" : "wasm");
                html.append_printf (" data-vr-mode=\"%s\"", host);
            }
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
            if (mode == RenderMode.STATIC || prerender)
                html.append (component.render ());
            html.append ("</div>");
            foreach (var child in mount.children)
                append_mount (child, mode, mode, prerender);
            html.append ("</div>");
        }
    }
}
