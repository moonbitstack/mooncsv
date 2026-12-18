#!/usr/bin/env python3
# Copyright 2026 Leo Cheng
# SPDX-License-Identifier: Apache-2.0
"""Check the mooncsv site and its supporting files against the house rules:
four pages with one material, a data-URI mark, a four-state theme stored in
sessionStorage, guarded custom scrollbars, no rounded single-side bars, and an
API page generated from the interface that lists every public entry."""

import html
import pathlib
import re
import sys
import xml.etree.ElementTree as ET
from html.parser import HTMLParser

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
ASSETS = DOCS / "assets"
PAGES = ["index.html", "guide.html", "api.html", "playground.html"]
THEME_MODES = {"system", "light", "dark", "scheduled"}
EMOJI = re.compile(
    "[\U0001F000-\U0001FAFF\U00002600-\U000027BF\U0001F1E6-\U0001F1FF\U0000FE0F]"
)
VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track", "wbr"}


class Doc(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.tags = []
        self.text = []
        self.ids = {}
        self.duplicate_ids = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.tags.append((tag, attrs))
        if "id" in attrs:
            if attrs["id"] in self.ids:
                self.duplicate_ids.append(attrs["id"])
            self.ids[attrs["id"]] = (tag, attrs)

    def handle_data(self, data):
        self.text.append(data)


def parse(path):
    doc = Doc()
    doc.feed(path.read_text(encoding="utf-8"))
    return doc


def css_rules(css):
    return [(sel.strip(), body) for sel, body in re.findall(r"([^{}]+)\{([^{}]*)\}", css)]


def cut_supports(css, header):
    idx = css.find(header)
    if idx < 0:
        return None, css
    brace = css.find("{", idx)
    depth = 0
    i = brace
    while i < len(css):
        if css[i] == "{":
            depth += 1
        elif css[i] == "}":
            depth -= 1
            if depth == 0:
                return css[idx : i + 1], css[:idx] + css[i + 1 :]
        i += 1
    return None, css


def check_logo(errors):
    path = ASSETS / "logo.svg"
    if not path.exists():
        errors.append("logo.svg: missing")
        return
    try:
        root = ET.parse(path).getroot()
    except ET.ParseError as bad:
        errors.append(f"logo.svg: not well formed ({bad})")
        return
    ns = "{http://www.w3.org/2000/svg}"
    if root.tag != f"{ns}svg":
        errors.append("logo.svg: root is not an SVG element")
    if root.get("viewBox") != "0 0 64 64":
        errors.append("logo.svg: expected a 64 x 64 viewBox")
    if root.find(f"{ns}title") is None:
        errors.append("logo.svg: missing a title")
    if any(True for _ in root.iter(f"{ns}image")):
        errors.append("logo.svg: an embedded raster image is not a vector mark")
    paths = list(root.iter(f"{ns}path"))
    if not paths:
        errors.append("logo.svg: no paths drawn")
    if not any("M16 5h23l12 12" in p.get("d", "") for p in paths):
        errors.append("logo.svg: missing the codec-family page silhouette")
    if not any("M39 5v9" in p.get("d", "") for p in paths):
        errors.append("logo.svg: missing the folded page corner")
    if not any("M21 16h14M21 22h22" in p.get("d", "") for p in paths):
        errors.append("logo.svg: missing the two printed guide lines")
    rects = list(root.iter(f"{ns}rect"))
    if not any(r.get("rx") == "5" and r.get("width") == "54" and r.get("height") == "21" for r in rects):
        errors.append("logo.svg: missing the family ribbon band")
    for r in rects:
        try:
            if float(r.get("width", "0")) >= 60 and float(r.get("height", "0")) >= 60:
                errors.append("logo.svg: a rigid square container sneaked into the mark")
        except ValueError:
            pass
    if not any("".join(t.itertext()).strip() == "CSV" for t in root.iter(f"{ns}text")):
        errors.append("logo.svg: missing the CSV band label")

    fav = ASSETS / "favicon.svg"
    if not fav.exists():
        errors.append("favicon.svg: missing")
        return
    try:
        froot = ET.parse(fav).getroot()
    except ET.ParseError as bad:
        errors.append(f"favicon.svg: not well formed ({bad})")
        return
    if froot.get("viewBox") != "0 0 64 64":
        errors.append("favicon.svg: expected a 64 x 64 viewBox")
    if froot.find(f"{ns}title") is None:
        errors.append("favicon.svg: missing a title")
    if not any("M16 5h23l12 12" in p.get("d", "") for p in froot.iter(f"{ns}path")):
        errors.append("favicon.svg: missing the codec-family page silhouette")
    if not any(r.get("rx") == "5" and r.get("width") == "58" and r.get("height") == "22" for r in froot.iter(f"{ns}rect")):
        errors.append("favicon.svg: missing the full-width family ribbon band")
    if not any("".join(t.itertext()).strip() == "CSV" for t in froot.iter(f"{ns}text")):
        errors.append("favicon.svg: missing the CSV band label")


def check_css(errors):
    css = (ASSETS / "style.css").read_text(encoding="utf-8")
    for selector, body in css_rules(css):
        if re.search(r"border-(?:left|top)\s*:", body):
            for value in re.findall(r"border-radius\s*:\s*([^;]+)", body):
                if value.strip() not in ("0", "0px"):
                    errors.append(f"style.css: {selector} pairs a single-side bar with a radius")
    guarded_not, rest = cut_supports(css, "@supports not selector(::-webkit-scrollbar)")
    if guarded_not is None:
        errors.append("style.css: missing the @supports not selector(::-webkit-scrollbar) guard")
    else:
        for prop in ("scrollbar-width", "scrollbar-color"):
            if prop not in guarded_not:
                errors.append(f"style.css: {prop} is absent from the guarded block")
            if prop in rest:
                line = rest[: rest.find(prop)].count("\n") + 1
                errors.append(f"style.css: {prop} appears outside the guard near line {line}")
    if "@supports selector(::-webkit-scrollbar)" not in css:
        errors.append("style.css: missing the WebKit scrollbar block")
    if "html::-webkit-scrollbar" not in css or "html.at-top::-webkit-scrollbar-thumb" not in css:
        errors.append("style.css: page thumb is not styled or hidden at the top")
    for selector, body in css_rules(css):
        if re.search(r"(?:-webkit-)?user-select\s*:\s*text", body):
            for part in selector.split(","):
                part = part.strip()
                if part not in ("pre", "code", "input", "textarea", "pre *", "code *") and not re.match(
                    r"^(?:pre|code|input|textarea)(?:\b|$)", part
                ):
                    errors.append(f"style.css: {part} grants text selection outside code/inputs")
    for needle in (
        "font-variant-ligatures: no-contextual",
        "-webkit-user-select: none",
        "user-select: none",
        "-webkit-user-drag: none",
        "prefers-reduced-motion: reduce",
        "::-webkit-scrollbar",
        "carbon-stamp",
        "printer-pos",
        "back-top",
        "webkit-resizer",
    ):
        if needle not in css:
            errors.append(f"style.css: missing {needle!r}")
    if "localStorage" in css:
        errors.append("style.css: localStorage belongs nowhere in this site")


def check_pages(errors):
    docs = {}
    for name in PAGES:
        path = DOCS / name
        if not path.exists():
            errors.append(f"{name}: missing")
            continue
        raw = path.read_text(encoding="utf-8")
        doc = parse(path)
        docs[name] = (doc, raw)
        if doc.duplicate_ids:
            errors.append(f"{name}: duplicate ids {sorted(set(doc.duplicate_ids))[:5]}")
        def has(tag, **want):
            return any(t == tag and all(a.get(k) == v for k, v in want.items()) for t, a in doc.tags)
        if not has("html", lang="en"):
            errors.append(f"{name}: the static language has to be en")
        if not has("meta", charset="utf-8") and not any(t == "meta" and a.get("charset") for t, a in doc.tags):
            errors.append(f"{name}: no utf-8 charset")
        if not has("meta", name="viewport"):
            errors.append(f"{name}: no viewport")
        if not any(t == "title" for t, _ in doc.tags):
            errors.append(f"{name}: no title")
        if not has("meta", name="description"):
            errors.append(f"{name}: no description")
        if not any(t == "link" and a.get("rel") == "stylesheet" and a.get("href") == "assets/style.css" for t, a in doc.tags):
            errors.append(f"{name}: no stylesheet link")
        if not any(
            t == "link" and a.get("rel") == "icon" and (a.get("href") or "").startswith("data:image/svg+xml,")
            for t, a in doc.tags
        ):
            errors.append(f"{name}: favicon is not an SVG data URI")
        if "href='data:image/svg+xml,<svg xmlns=\"http://www.w3.org/2000/svg\"" not in raw:
            errors.append(f"{name}: favicon data URI needs single quotes and xmlns")
        if "M16 5h23l12 12" not in raw or ">CSV</text>" not in raw:
            errors.append(f"{name}: favicon is not the family CSV mark")
        if not any(t == "script" and a.get("type") == "module" and a.get("src") == "assets/site.js" for t, a in doc.tags):
            errors.append(f"{name}: site.js is not loaded as a module")
        if not any(t == "main" and a.get("id") == "content" for t, a in doc.tags):
            errors.append(f"{name}: no main#content target")
        if not any(t == "img" and a.get("src") == "assets/logo.svg" for t, a in doc.tags):
            errors.append(f"{name}: header draws no logo.svg")
        github = [a for t, a in doc.tags if t == "a" and a.get("href") == "https://github.com/moonbitstack/mooncsv"]
        if len(github) < 2:
            errors.append(f"{name}: needs GitHub repository links at the top and the bottom")
        nav = [
            a
            for t, a in doc.tags
            if t == "a" and a.get("href") in ("index.html", "guide.html", "api.html", "playground.html")
        ]
        current = [a for t, a in doc.tags if t == "a" and "aria-current" in a]
        if len(nav) < 4:
            errors.append(f"{name}: nav needs four entries")
        if len(current) != 1 or current[0].get("href") != name:
            errors.append(f"{name}: exactly one nav entry should mark aria-current")
        for need in ("theme-trigger", "theme-panel", "theme-label", "theme-state", "tz-input", "tz-note"):
            if need not in doc.ids:
                errors.append(f"{name}: #{need} is missing")
        if 'class="colophon"' not in raw:
            errors.append(f"{name}: footer colophon strip is missing")
        modes = {a.get("data-theme-opt") for t, a in doc.tags if t == "button" and a.get("data-theme-opt")}
        if modes != THEME_MODES:
            errors.append(f"{name}: theme options are {sorted(modes)}")
        if "sessionStorage" not in raw or "mooncsv.theme" not in raw or "mooncsv.tz" not in raw:
            errors.append(f"{name}: theme bootstrap does not use sessionStorage")
        if "hour >= 7 && hour < 19" not in raw or "hourCycle: \"h23\"" not in raw:
            errors.append(f"{name}: theme bootstrap lost the 07:00-19:00 scheduled window")
        if not any(t == "a" and a.get("href") == "#content" for t, a in doc.tags):
            errors.append(f"{name}: no skip link")
        text = "".join(doc.text)
        found = EMOJI.findall(text)
        if found:
            errors.append(f"{name}: emoji in the copy ({found[:3]})")
        for t, a in doc.tags:
            src = a.get("src") or ""
            if t == "script" and src and not src.startswith("assets/"):
                errors.append(f"{name}: external script {src}")
        if "http://" in raw.replace("http://www.w3.org/2000/svg", ""):
            errors.append(f"{name}: unsecured http link in page")

    index_doc, index_raw = docs.get("index.html", (None, ""))
    if index_doc:
        for need in ("mini-printer", "mini-source"):
            if need not in index_doc.ids:
                errors.append(f"index.html: #{need} is missing")
        if not any(t == "script" and a.get("src") == "assets/printer.js" for t, a in index_doc.tags):
            errors.append("index.html: printer.js is not loaded")
        if "playground.html" not in [a.get("href") for t, a in index_doc.tags if t == "a"]:
            errors.append("index.html: no path to the playground")
        blocks = re.findall(r'<pre[^>]*data-lang="moonbit"', index_raw)
        if len(blocks) < 2:
            errors.append("index.html: expected at least two compilable snippets")
        for needle in ('data-role="cursor"', 'class="carbon-stamp"', 'class="back-top"', 'class="printer-pos"'):
            if needle not in index_raw:
                errors.append(f"index.html: missing {needle}")
        if index_raw.count('class="carbon-stamp"') != 1:
            errors.append("index.html: expected exactly one round-trip stamp")

    guide_doc, guide_raw = docs.get("guide.html", (None, ""))
    if guide_doc:
        sections = set(re.findall(r'<section class="guide-section" id="([^"]+)"', guide_raw))
        toc = set(re.findall(r'<a href="#([^"]+)">', guide_raw.split("</aside>")[0].split("guide-toc")[-1]))
        if len(sections) < 7:
            errors.append(f"guide.html: expected seven sections, found {len(sections)}")
        if not toc or not toc <= sections:
            errors.append(f"guide.html: table of contents points outside sections ({sorted(toc - sections)})")
        if len(re.findall(r'<pre[^>]*data-lang="moonbit"', guide_raw)) < 7:
            errors.append("guide.html: expected seven compilable snippets")
        if guide_raw.count('class="output-slip"') < 7:
            errors.append("guide.html: expected seven printed output blocks")

    api_doc, api_raw = docs.get("api.html", (None, ""))
    if api_doc:
        for marker in ("API_META", "API_COUNT", "API_NAV", "API_BODY"):
            if marker in api_raw:
                errors.append(f"api.html: unexpanded template marker {marker}")
        for need in ("api-filter", "api-count"):
            if need not in api_doc.ids:
                errors.append(f"api.html: #{need} is missing")
        mod = (ROOT / "moon.mod").read_text(encoding="utf-8")
        version = re.search(r'^version\s*=\s*"([^"]+)"', mod, re.M).group(1)
        if f"version <b>{html.escape(version)}</b>" not in api_raw:
            errors.append("api.html: version stamp does not match moon.mod")
        mbti = (ROOT / "src" / "pkg.generated.mbti").read_text(encoding="utf-8")
        text = " ".join("".join(api_doc.text).split())
        for line in mbti.splitlines():
            s = line.strip()
            m = re.match(r"^pub(?:\([a-z]+\))?\s+(?:async\s+)?fn\s+([A-Za-z_]\w*(?:::[A-Za-z_]\w*)?)", s)
            if m:
                if m.group(1) not in text:
                    errors.append(f"api.html: missing function/method {m.group(1)}")
                continue
            m = re.match(r"^pub(?:\([a-z]+\))?\s+(?:struct|enum|suberror|trait)\s+([A-Za-z_]\w*)", s)
            if m:
                if m.group(1) not in text:
                    errors.append(f"api.html: missing type {m.group(1)}")
                continue
        impl_count = len(re.findall(r"^pub\s+impl\b", mbti, re.M))
        if api_raw.count('<span class="api-kind">impl</span>') != impl_count:
            errors.append("api.html: impl entries do not match pkg.generated.mbti")
        for block in re.findall(r'<article class="api-item"[^>]*>(.*?)</article>', api_raw, re.S):
            if '<pre class="api-sig"' not in block:
                errors.append("api.html: an entry has no signature")
            if '<span class="api-kind">impl</span>' not in block and '<p class="api-doc">' not in block:
                errors.append("api.html: an entry has no doc comment")
        if len(re.findall(r'<article class="api-item"', api_raw)) < 30:
            errors.append("api.html: too few entries rendered")

    play_doc, play_raw = docs.get("playground.html", (None, ""))
    if play_doc:
        if not any(t == "script" and a.get("src") == "assets/printer.js" for t, a in play_doc.tags):
            errors.append("playground.html: printer.js is not loaded")
        for need in (
            "workbench", "source", "toggle-spans", "chunk-size", "chunk-result", "chunk-pulse",
            "write-quote", "write-term", "rewrite-out",
            "opt-delimiter", "opt-quote", "opt-escape", "opt-comment",
            "opt-header", "opt-double-quote", "opt-trim", "opt-strict",
            "opt-max-field", "opt-max-record", "opt-max-fields",
        ):
            if need not in play_doc.ids:
                errors.append(f"playground.html: #{need} is missing")
        for preset in ("csv", "tsv", "excel", "unix"):
            if f'data-preset="{preset}"' not in play_raw:
                errors.append(f"playground.html: missing {preset} preset")
        for sample in ("people", "ragged", "quote", "guard"):
            if f'data-sample="{sample}"' not in play_raw:
                errors.append(f"playground.html: missing {sample} sample")
        for needle in ('data-role="source-count"', 'data-role="rewrite-meta"', 'class="pulse-legend"', 'aria-pressed="true"'):
            if needle not in play_raw:
                errors.append(f"playground.html: missing {needle}")
    return docs


def check_scripts(errors):
    site = (ASSETS / "site.js").read_text(encoding="utf-8")
    printer = (ASSETS / "printer.js").read_text(encoding="utf-8")
    glue = (ROOT / "src" / "examples" / "browser" / "main.mbt").read_text(encoding="utf-8")
    pkg = (ROOT / "src" / "examples" / "browser" / "moon.pkg").read_text(encoding="utf-8")
    if "localStorage" in site or "localStorage" in printer:
        errors.append("scripts: use sessionStorage, not localStorage")
    for needle in ("sessionStorage", "scheduled", "Intl.DateTimeFormat", "timeZone", "hour >= 7 && hour < 19", "dragstart", "preventDefault", "ctrlKey", "metaKey", "getSelection", "api-filter", "theme-state", 'setAttribute("aria-current", "location")'):
        if needle not in site:
            errors.append(f"site.js: missing {needle!r}")
    if "innerHTML" in site or "innerHTML" in printer:
        errors.append("scripts: innerHTML is banned; build nodes with textContent")
    for needle in ("engine/mooncsv.js", "engine.parse(", "engine.rewrite(", "engine.chunked(", "jam-line", "rewrite-meta", "source-count", "pulse", "showCursor", 'data-role="cursor"'):
        if needle not in printer:
            errors.append(f"printer.js: missing {needle!r}")
    for needle in ('#export_name("parse")', '#export_name("rewrite")', '#export_name("chunked")'):
        if needle not in glue:
            errors.append(f"browser glue: missing {needle}")
    if 'pkgtype(kind: "foreign_library")' not in pkg:
        errors.append("browser glue: not a foreign library package")
    if '"js": { "format": "esm" }' not in pkg:
        errors.append("browser glue: ES module output is not requested")

    workflow = (ROOT / ".github" / "workflows" / "docs.yml").read_text(encoding="utf-8")
    for needle in (
        "name: Docs",
        "ubuntu-26.04",
        "actions/configure-pages@v6",
        "actions/upload-pages-artifact@v5",
        "actions/deploy-pages@v5",
        "src/examples/browser",
        "docs/engine",
        "scripts/gen_api.py",
        "scripts/check_snippets.py",
        "scripts/check_site.py",
        "git diff --exit-code",
    ):
        if needle not in workflow:
            errors.append(f"docs.yml: missing {needle!r}")
    if "gh-pages" in workflow or ".nojekyll" in workflow:
        errors.append("docs.yml: deploy with Pages workflow artifacts, not gh-pages or .nojekyll")

    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    for href in (
        "https://moonbitstack.github.io/mooncsv/",
        "https://moonbitstack.github.io/mooncsv/guide.html",
        "https://moonbitstack.github.io/mooncsv/api.html",
        "https://mooncakes.io/docs/moonbitstack/mooncsv",
        "docs/assets/logo.svg",
    ):
        if href not in readme:
            errors.append(f"README.md: missing {href}")
    gitignore = (ROOT / ".gitignore").read_text(encoding="utf-8")
    if "docs/engine/" not in gitignore:
        errors.append(".gitignore: docs/engine/ must stay out of the repository")
    if "#" in gitignore:
        errors.append(".gitignore: no comments")
    moonignore = (ROOT / ".moonignore").read_text(encoding="utf-8")
    if "src/examples/" not in moonignore:
        errors.append(".moonignore: examples must not be published")


def main():
    errors = []
    check_logo(errors)
    check_css(errors)
    check_pages(errors)
    check_scripts(errors)
    if errors:
        for error in errors:
            print(f"  {error}", file=sys.stderr)
        print(f"{len(errors)} problems", file=sys.stderr)
        return 1
    for page in PAGES:
        print(f"checked {page}")
    print("site is consistent")
    return 0


if __name__ == "__main__":
    sys.exit(main())
