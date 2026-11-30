"""Validate the exported public routes, local links, headings and search coverage."""

import json
import sys
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit
from xml.etree import ElementTree


class Page(HTMLParser):
    def __init__(self, source):
        super().__init__()
        self.ids = set()
        self.references = set()
        self.framework = False
        self.feed(source)

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if "data-vr-component" in attributes:
            self.framework = True
        if "id" in attributes:
            name = attributes["id"]
            if name in self.ids:
                raise ValueError(f"Identifiant dupliqué : {name}")
            self.ids.add(name)
        for name in ("href", "src"):
            if attributes.get(name):
                self.references.add(attributes[name])


def check(root):
    origin = "https://valareborn.com"
    search = json.loads((root / "assets/search.json").read_text())
    expected = {page["url"] for page in search}
    sitemap = ElementTree.parse(root / "sitemap.xml")
    assert {node.text for node in sitemap.findall(".//{*}loc")} == {
        origin + url for url in expected | {"/"}
    }, "Sitemap et recherche incohérents"

    public = {}
    for path in root.rglob("*.html"):
        local = "/" + path.relative_to(root).as_posix()
        url = local.removesuffix("index.html")
        public[url] = Page(path.read_text(encoding="utf8"))
        assert public[url].framework, f"{url} n’a pas été rendu par ValaReborn"
    assert set(public) == expected | {"/", "/404.html"}, "Pages manquantes ou non indexées"
    for url, page in public.items():
        for reference in page.references:
            target = urlsplit(urljoin(origin + url, reference))
            if target.netloc != "valareborn.com" or target.scheme not in {"http", "https"}:
                continue
            path = unquote(target.path)
            if path in public:
                assert not target.fragment or unquote(target.fragment) in public[path].ids, (url, reference)
            else:
                assert (root / path.lstrip("/")).is_file(), (url, reference)
    api = (root / "docs/api/index.html").read_text(encoding="utf8")
    assert 'id="signatures-generees"' in api and "namespace" in api, "Signatures API manquantes"
    print(f"Export vérifié : {len(expected)} chapitres, navigation, ancres, sitemap et signatures API.")


if __name__ == "__main__":
    check(Path(sys.argv[1]))
