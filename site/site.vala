using ValaReborn;

private const string ORIGIN = "https://valareborn.com";
private const string REPOSITORY = "https://github.com/guyyannvectol/valareborn";
private const string HOME_TITLE = "ValaReborn — Le web en Vala";
private const string HOME_DESCRIPTION = "Créez des applications web en Vala, du HTML statique à WebAssembly.";
private const string MISSING_TITLE = "Page introuvable — ValaReborn";

private class Chapter : Object {
    public string group;
    public string title;
    public string description;
    public string url;
    public string article;
    public string toc;

    public Chapter (string directory, string line) throws Error {
        var fields = line.split ("\t");
        if (fields.length != 4)
            throw new IOError.INVALID_DATA ("Entrée du sommaire invalide");
        group = fields[0];
        title = fields[2];
        description = fields[3];
        url = fields[1] == "index" ? "/docs/" : "/docs/" + fields[1] + "/";
        FileUtils.get_contents (Path.build_filename (directory, "articles", fields[1] + ".html"), out article);
        FileUtils.get_contents (Path.build_filename (directory, "articles", fields[1] + ".toc"), out toc);
    }

    public string document_title () {
        return title + " — Documentation ValaReborn";
    }
}

private string escape (string value) {
    return Markup.escape_text (value);
}

private string icon (string name) {
    return """<svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24"><use href="/assets/icons.svg#%s"/></svg>""".printf (name);
}

private string button (string type, string url, string label, string glyph) {
    return """<a class="button %s" href="%s">%s %s</a>""".printf (type, url, escape (label), icon (glyph));
}

private abstract class SitePage : Component {
    private const string BRAND = """<a class="brand" href="/" aria-label="ValaReborn, accueil"><img src="/assets/logo.svg" alt="" width="33" height="33"><span>Vala<span>Reborn</span></span></a>""";
    protected abstract string body ();
    protected virtual bool documentation { get { return false; } }

    public override string render () {
        var active = documentation ? " aria-current=\"true\"" : "";
        var revision = Environment.get_variable ("VALAREBORN_REVISION") ?? "";
        var source_links = """<a href="%s/tree/feat/release-candidate/site">Code source du site</a>""".printf (REPOSITORY);
        if (Regex.match_simple ("\\A[0-9a-f]{40}\\z", revision)) {
            source_links = """<a href="%s/tree/%s/site">Code source du site</a><a href="%s/commit/%s">Révision %s</a>"""
                .printf (REPOSITORY, revision, REPOSITORY, revision, revision.substring (0, 7));
        }
        return """<a class="skip" href="#main">Aller au contenu</a>
<header class="site-header"><div class="shell header-inner">%s
<nav aria-label="Navigation principale"><a href="/#rendu">Modes de rendu</a><a href="/docs/"%s>Documentation</a></nav>
<button class="search-trigger" type="button" aria-label="Rechercher dans la documentation" hidden>%s<span>Rechercher</span><kbd aria-hidden="true">Ctrl K</kbd></button></div></header>
%s
<footer class="site-footer"><div class="shell footer-inner">%s%s<a href="/docs/">Documentation %s</a></div></footer>
<dialog id="search-dialog" aria-labelledby="search-label"><div class="search-heading"><h2 id="search-label">Rechercher dans la documentation</h2><button type="button" class="search-close" aria-label="Fermer">%s</button></div>
<input id="search-input" type="search" placeholder="Ex. WebAssembly, migrations, rendre une page…" aria-labelledby="search-label" autocomplete="off"><p id="search-status" role="status"></p><ul id="search-results"></ul></dialog>"""
            .printf (BRAND, active, icon ("search"), body (), BRAND, source_links, icon ("arrow"), icon ("close"));
    }
}

private class HomePage : SitePage {
    private string version;
    private string example;

    public HomePage (string version, string example) {
        this.version = version;
        this.example = example;
    }

    private string mode (string anchor, string glyph, string number, string title, string description) {
        return """<a class="mode-card" href="/docs/rendu/#%s"><div class="card-top"><span class="tile-icon">%s</span><span>%s</span></div><h3>%s</h3><p>%s</p><span class="card-arrow">%s</span></a>"""
            .printf (anchor, icon (glyph), number, escape (title), escape (description), icon ("arrow"));
    }

    private string guide (string url, string glyph, string title, string description) {
        return """<a href="%s"><span class="tile-icon">%s</span><div><h3>%s</h3><p>%s</p></div>%s</a>"""
            .printf (url, icon (glyph), escape (title), escape (description), icon ("arrow"));
    }

    protected override string body () {
        bool stable = !version.has_prefix ("0.") && !version.contains ("-");
        string stage = stable ? "STABLE" : "EN DÉVELOPPEMENT";
        return """<main id="main">
<section class="hero"><div class="shell hero-inner"><div class="hero-copy">
<div class="version"><span></span> V%s <b>·</b> %s</div>
<h1>Le web,<br><em>en Vala.</em></h1>
<p>Un framework web à composants, du HTML statique à WebAssembly. Écrivez votre logique en Vala et choisissez où elle s’exécute.</p>
<div class="actions">%s%s</div></div>
<div class="hero-code"><div class="code-decoration" aria-hidden="true"></div>%s<a class="example-link" href="/docs/premier-composant/">Voir l’exemple complet %s</a></div>
</div></section>
<section class="shell section" id="rendu"><p class="eyebrow"><span></span> LE MODÈLE DE RENDU</p>
<h2>Un framework, quatre modes.</h2><p class="section-intro">Choisissez le mode adapté à chaque route ou composant. Plusieurs modes peuvent cohabiter sur une même page.</p>
<div class="modes">%s%s%s%s</div></section>
<section class="journey"><div class="shell section"><p class="eyebrow"><span></span> LE GUIDE</p>
<h2>De l’installation au déploiement.</h2><p class="section-intro">Suivez le parcours pas à pas ou ouvrez directement le chapitre dont vous avez besoin.</p>
<div class="guide-cards">%s%s%s</div></div></section></main>""".printf (
            escape (version), stage, button ("primary", "/docs/application/", "Créer mon premier projet", "arrow"),
            button ("secondary", "/docs/", "Documentation", "book"), example, icon ("arrow"),
            mode ("ssr-statique", "layers", "01", "SSR statique", "Le serveur produit le HTML des pages sans état interactif."),
            mode ("serveur-interactif", "server", "02", "Serveur interactif", "L’état reste sur le serveur. Un WebSocket transmet les événements et les mises à jour."),
            mode ("webassembly", "cpu", "03", "WebAssembly", "Le composant s’exécute dans le navigateur sans WebSocket de rendu."),
            mode ("auto", "switch", "04", "Auto", "Le composant peut choisir WebAssembly au prochain montage, une fois le module disponible."),
            guide ("/docs/application/", "terminal", "Prise en main", "Installer, compiler et lancer votre première page."),
            guide ("/docs/donnees/", "database", "Données et admin", "Modèles SQL, migrations et comptes."),
            guide ("/docs/deploiement/", "server", "Mise en production", "Export statique, Nginx et Docker Compose."));
    }
}

private class DocumentationPage : SitePage {
    private GenericArray<Chapter> chapters;
    private uint index;
    protected override bool documentation { get { return true; } }

    public DocumentationPage (GenericArray<Chapter> chapters, uint index) {
        this.chapters = chapters;
        this.index = index;
    }

    private string sidebar () {
        var html = new StringBuilder ();
        string group = "";
        for (uint i = 0; i < chapters.length; i++) {
            var chapter = chapters[i];
            if (chapter.group != group) {
                if (group != "")
                    html.append ("</div>");
                group = chapter.group;
                html.append_printf ("<div class=\"nav-group\"><p>%s</p>", escape (group));
            }
            html.append_printf ("<a href=\"%s\"%s>%s</a>", escape (chapter.url),
                i == index ? " aria-current=\"page\"" : "", escape (chapter.title));
        }
        html.append ("</div>");
        return html.str;
    }

    private string pager (Chapter chapter, bool previous) {
        return "<a href=\"%s\"><small>%s</small><span>%s%s%s</span></a>".printf (escape (chapter.url),
            previous ? "Précédent" : "Suivant", previous ? icon ("left") : "", escape (chapter.title),
            previous ? "" : icon ("arrow"));
    }

    protected override string body () {
        var chapter = chapters[index];
        var nav = sidebar ();
        return """<div class="shell docs-layout"><aside class="docs-sidebar"><nav aria-label="Sommaire de la documentation">
<details class="mobile-nav"><summary>Sommaire de la documentation</summary>%s</details><div class="desktop-nav">%s</div>
</nav></aside>
<main id="main" class="docs-main"><div class="breadcrumbs"><a href="/docs/">Documentation</a><span aria-hidden="true">/</span>%s</div>
<h1>%s</h1><p class="lead">%s</p><article>%s</article>
<nav class="pager" aria-label="Chapitre précédent ou suivant">%s%s</nav></main>
<aside class="toc"><nav aria-label="Dans cette page"><p>Dans cette page</p>%s</nav></aside></div>"""
            .printf (nav, nav, escape (chapter.group), escape (chapter.title), escape (chapter.description), chapter.article,
                index > 0 ? pager (chapters[index - 1], true) : "",
                index + 1 < chapters.length ? pager (chapters[index + 1], false) : "", chapter.toc);
    }
}

private class MissingPage : SitePage {
    protected override string body () {
        return """<main id="main" class="shell section missing"><p class="eyebrow">ERREUR 404</p><h1>Page introuvable.</h1><p>La page a peut-être été déplacée.</p>%s</main>"""
            .printf (button ("primary", "/docs/", "Ouvrir la documentation", "arrow"));
    }
}

private PageFactory chapter_factory (GenericArray<Chapter> chapters, uint index) {
    return () => new ValaReborn.Mount (new DocumentationPage (chapters, index));
}

private string head (string title, string path, string description) {
    var html = new StringBuilder ("""
<meta name="theme-color" content="#f9f8ff">
<link rel="icon" href="/assets/logo.svg" type="image/svg+xml">
<script type="module" src="/assets/site.js"></script>""");
    if (path == "")
        html.append ("<meta name=\"robots\" content=\"noindex\">");
    else
        html.append_printf ("""
<meta name="description" content="%s"><link rel="canonical" href="%s%s">
<meta property="og:title" content="%s"><meta property="og:description" content="%s">
<meta property="og:url" content="%s%s"><meta property="og:type" content="website">""",
            escape (description), ORIGIN, path, escape (title), escape (description), ORIGIN, path);
    return html.str;
}

private void add_file (ValaReborn.Application app, string folder, string filename, string path, string mime)
                       throws Error {
    uint8[] contents;
    FileUtils.get_data (Path.build_filename (folder, "assets", filename), out contents);
    app.add_asset (path, mime, new Bytes.take ((owned) contents));
}

private void export_site (string data, string destination, string version) throws Error {
    var app = new ValaReborn.Application ();
    app.document_main_landmark = false;
    var metadata = new HashTable<string, string> (str_hash, str_equal);
    app.set_document_head (title => metadata.lookup (title) ?? "");
    string manifest, example;
    FileUtils.get_contents (Path.build_filename (data, "chapters.tsv"), out manifest);
    FileUtils.get_contents (Path.build_filename (data, "example.html"), out example);

    var chapters = new GenericArray<Chapter> ();
    foreach (var line in manifest.strip ().split ("\n"))
        chapters.add (new Chapter (data, line));

    app.add_page ("/", HOME_TITLE, () => new ValaReborn.Mount (new HomePage (version, example)),
        RenderMode.STATIC, true);
    metadata.insert (HOME_TITLE, head (HOME_TITLE, "/", HOME_DESCRIPTION));
    app.add_page ("/404/", MISSING_TITLE, () => new ValaReborn.Mount (new MissingPage ()), RenderMode.STATIC, true);
    metadata.insert (MISSING_TITLE, head (MISSING_TITLE, "", ""));

    var sitemap = new StringBuilder ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        + "<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\"><url><loc>" + ORIGIN + "/</loc></url>\n");
    for (uint i = 0; i < chapters.length; i++) {
        var chapter = chapters[i];
        var title = chapter.document_title ();
        metadata.insert (title, head (title, chapter.url, chapter.description));
        app.add_page (chapter.url, title, chapter_factory (chapters, i), RenderMode.STATIC, true);
        sitemap.append_printf ("<url><loc>%s%s</loc></url>\n", ORIGIN, chapter.url);
    }
    sitemap.append ("</urlset>\n");
    app.add_asset ("/sitemap.xml", "application/xml", new Bytes (sitemap.str.data));
    var robots = "User-agent: *\nAllow: /\nSitemap: " + ORIGIN + "/sitemap.xml\n";
    app.add_asset ("/robots.txt", "text/plain", new Bytes (robots.data));
    add_file (app, data, "site.css", "/_vr/style.css", "text/css");
    add_file (app, data, "site.js", "/assets/site.js", "text/javascript");
    add_file (app, data, "search.json", "/assets/search.json", "application/json");
    add_file (app, data, "logo.svg", "/assets/logo.svg", "image/svg+xml");
    add_file (app, data, "icons.svg", "/assets/icons.svg", "image/svg+xml");
    add_file (app, data, "manrope.woff2", "/assets/manrope.woff2", "font/woff2");
    add_file (app, data, "manrope-license.txt", "/assets/manrope-license.txt", "text/plain");
    app.export_static (destination);
    var missing = Path.build_filename (destination, "404");
    if (FileUtils.rename (Path.build_filename (missing, "index.html"), Path.build_filename (destination, "404.html")) != 0)
        throw new IOError.FAILED ("Impossible de finaliser la page 404");
    DirUtils.remove (missing);
}

int main (string[] args) {
    if (args.length != 4) {
        stderr.printf ("Usage : %s DONNÉES DESTINATION VERSION\n", args[0]);
        return 2;
    }
    try {
        export_site (args[1], args[2], args[3]);
        return 0;
    } catch (Error error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
}
