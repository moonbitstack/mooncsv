#!/usr/bin/env python3
# Copyright 2026 Leo Cheng
# SPDX-License-Identifier: Apache-2.0
"""Generate docs/api.html from docs/api.template.html, the generated .mbti
interface and the /// doc comments in the package source."""

import html
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TEMPLATE = ROOT / "docs" / "api.template.html"
OUT = ROOT / "docs" / "api.html"
SRC = ROOT / "src"

DECL = re.compile(
    r"^(?:pub(?:\([a-z]+\))?\s+)?(?:async\s+)?(fn|let|struct|enum|suberror|trait|type)(?:\[[^\]]*\])?"
    r"\s+([A-Za-z_]\w*(?:::[A-Za-z_]\w*)?)"
)
IMPL = re.compile(r"^pub\s+impl(?:\[[^\]]*\])?\s+(.+?)\s+for\s+([A-Za-z_]\w*)")
NAME_RE = re.compile(r"^pub(?:\([a-z]+\))?\s+([A-Za-z_]\w*)")


def read_meta():
    mod = (ROOT / "moon.mod").read_text(encoding="utf-8")
    name = re.search(r'^name\s*=\s*"([^"]+)"', mod, re.M).group(1)
    version = re.search(r'^version\s*=\s*"([^"]+)"', mod, re.M).group(1)
    return name, version


def collect_source_docs():
    """Map full item names to their /// blocks and constructor names to inline notes."""
    docs = {}
    variants = {}
    for path in sorted(SRC.rglob("*.mbt")):
        rel = path.relative_to(SRC).as_posix()
        if rel.startswith("examples/") or path.name.endswith(("_test.mbt", "_wbtest.mbt")):
            continue
        pending = []
        in_block = None
        for raw in path.read_text(encoding="utf-8").splitlines():
            s = raw.strip()
            if in_block is not None:
                if s == "}":
                    in_block = None
                else:
                    m = re.match(r"^([A-Z]\w*)(\([^)]*\))?\s*//\s*(.+)$", s)
                    if m:
                        variants[m.group(1)] = m.group(3).strip()
                continue
            if s == "///|":
                pending = []
                continue
            if s.startswith("///"):
                text = s[3:].strip()
                if text:
                    pending.append(text)
                continue
            if s.startswith("#"):
                continue
            m = DECL.match(s)
            if m and (s.startswith("pub") or m.group(1) == "struct"):
                kind, name = m.group(1), m.group(2)
                if pending:
                    docs[name] = " ".join(pending)
                pending = []
                if kind in ("enum", "suberror") and s.endswith("{"):
                    in_block = name
                continue
            if s and not s.startswith("//"):
                pending = []
    return docs, variants


def parse_mbti():
    text = (SRC / "pkg.generated.mbti").read_text(encoding="utf-8")
    lines = text.splitlines()
    section = None
    entries = []
    i = 0
    while i < len(lines):
        raw = lines[i]
        s = raw.strip()
        if s.startswith("// "):
            label = s[3:].strip()
            if label in (
                "Values",
                "Errors",
                "Types and methods",
                "Type aliases",
                "Traits",
            ):
                section = label
            i += 1
            continue
        if s.startswith("pub"):
            if s.endswith("{") and re.search(r"\b(struct|enum|suberror|trait)\b", s):
                block = [s]
                i += 1
                while i < len(lines) and lines[i].strip() != "}":
                    block.append(lines[i].rstrip())
                    i += 1
                if i < len(lines):
                    block.append("}")
                    i += 1
                entries.append({"section": section, "block": True, "lines": block})
                continue
            line = s
            while line.count("(") > line.count(")") and i + 1 < len(lines):
                i += 1
                line += " " + lines[i].strip()
            entries.append({"section": section, "block": False, "lines": [line]})
            i += 1
            continue
        if re.match(r"^type\s+[A-Za-z_]\w*", s):
            entries.append({"section": section, "block": False, "lines": [s]})
            i += 1
            continue
        i += 1
    return entries


def classify(entry):
    first = entry["lines"][0]
    section = entry["section"]
    if first.startswith("pub impl"):
        m = IMPL.match(first)
        trait, owner = (m.group(1), m.group(2)) if m else ("impl", "")
        return {
            "kind": "impl",
            "trait": trait,
            "owner": owner if section == "Types and methods" or section == "Errors" else None,
            "name": f"impl {trait} for {owner}",
            "full": f"impl {trait} for {owner}",
            "lines": entry["lines"],
            "section": section,
        }
    if entry["block"]:
        m = re.match(
            r"^pub(?:\([a-z]+\))?\s+(struct|enum|suberror|trait)\s+([A-Za-z_]\w*)",
            first,
        )
        word = m.group(1)
        kind = {"struct": "struct", "enum": "enum", "suberror": "error", "trait": "trait"}[word]
        name = m.group(2)
        return {
            "kind": kind,
            "name": name,
            "full": name,
            "owner": name if section == "Types and methods" else None,
            "lines": entry["lines"],
            "section": section,
            "variants": [],
        }
    m = re.match(r"^type\s+([A-Za-z_]\w*)", first)
    if m:
        name = m.group(1)
        return {
            "kind": "struct",
            "name": name,
            "full": name,
            "owner": name if section == "Types and methods" else None,
            "lines": entry["lines"],
            "section": section,
            "variants": [],
        }
    m = re.match(r"^pub(?:\([a-z]+\))?\s+(?:async\s+)?fn(?:\[[^\]]*\])?\s+([A-Za-z_]\w*(?:::[A-Za-z_]\w*)?)", first)
    if m:
        full = m.group(1)
        if "::" in full:
            owner, name = full.split("::", 1)
            return {
                "kind": "method",
                "owner": owner,
                "name": name,
                "full": full,
                "lines": entry["lines"],
                "section": section,
            }
        return {
            "kind": "function",
            "owner": None,
            "name": full,
            "full": full,
            "lines": entry["lines"],
            "section": section,
        }
    m = re.match(r"^pub(?:\([a-z]+\))?\s+let\s+([A-Za-z_]\w*)", first)
    if m:
        return {
            "kind": "value",
            "owner": None,
            "name": m.group(1),
            "full": m.group(1),
            "lines": entry["lines"],
            "section": section,
        }
    fallback = NAME_RE.match(first)
    name = fallback.group(1) if fallback else first
    return {
        "kind": "entry",
        "owner": None,
        "name": name,
        "full": name,
        "lines": entry["lines"],
        "section": section,
    }


def parse_variants(lines):
    out = []
    for raw in lines[1:-1]:
        s = raw.strip()
        m = re.match(r"^([A-Z]\w*)(\(.*\))?$", s)
        if m:
            out.append((m.group(1), m.group(2) or ""))
    return out


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def anchor_for(item):
    kind = item["kind"]
    if kind in ("function", "value", "entry"):
        return "fn-" + slug(item["full"])
    if kind in ("struct", "enum", "error", "trait"):
        return "type-" + slug(item["name"])
    if kind == "method":
        return "method-" + slug(item["owner"] + "-" + item["name"])
    if kind == "impl":
        return "impl-" + slug(item["full"])
    return slug(item["full"])


def doc_html(text):
    escaped = html.escape(text, quote=False)
    return re.sub(r"`([^`]+)`", r"<code>\1</code>", escaped)


def build_groups(entries, docs, variants):
    functions = []
    errors = []
    type_groups = []
    by_owner = {}
    extra = []

    for raw in entries:
        item = classify(raw)
        if item["kind"] in ("enum", "error"):
            item["variants"] = parse_variants(item["lines"])
            for name, _params in item["variants"]:
                if name in variants:
                    item.setdefault("variant_docs", {})[name] = variants[name]
        section = item["section"]
        if section == "Values":
            functions.append(item)
        elif section == "Errors":
            errors.append(item)
        elif section == "Types and methods":
            if item["kind"] in ("struct", "enum", "error", "trait"):
                group = {
                    "owner": item["name"],
                    "anchor": "group-" + slug(item["name"]),
                    "type": item,
                    "members": [],
                }
                type_groups.append(group)
                by_owner[item["name"]] = group
            elif item["kind"] == "method":
                owner = item["owner"]
                if owner not in by_owner:
                    group = {
                        "owner": owner,
                        "anchor": "group-" + slug(owner),
                        "type": None,
                        "members": [],
                    }
                    type_groups.append(group)
                    by_owner[owner] = group
                by_owner[owner]["members"].append(item)
            else:
                extra.append(item)
        elif section in ("Type aliases", "Traits") and item["kind"] != "impl":
            extra.append(item)
    if functions:
        type_groups.insert(0, {"owner": "Functions", "anchor": "group-functions", "type": None, "members": functions, "plain": True})
    if errors:
        type_groups.insert(1 if functions else 0, {"owner": "Errors", "anchor": "group-errors", "type": None, "members": errors, "plain": True})
    if extra:
        type_groups.append({"owner": "Other declarations", "anchor": "group-other", "type": None, "members": extra, "plain": True})
    return type_groups


KIND_LABEL = {
    "function": "function",
    "value": "value",
    "struct": "struct",
    "enum": "enum",
    "error": "error",
    "trait": "trait",
    "method": "method",
    "impl": "impl",
    "entry": "declaration",
}


def render_item(item, docs, variant_docs):
    kind = item["kind"]
    anchor = anchor_for(item)
    label = KIND_LABEL.get(kind, kind)
    heading = item["full"] if kind in ("method", "impl") else item["name"]
    title = heading if kind != "method" else item["full"]
    signature = "\n".join(item["lines"])
    escaped_sig = html.escape(signature, quote=False)
    parts = [
        f'<article class="api-item" id="{anchor}">',
        '  <div class="api-item-head">',
        f'    <span class="api-kind">{label}</span>',
        f"    <h3>{html.escape(title)}</h3>",
        "  </div>",
        f'  <pre class="api-sig" data-nocheck>{escaped_sig}</pre>',
    ]
    key = item["full"] if kind == "method" else item["name"]
    if kind == "impl":
        doc = ""
    else:
        doc = docs.get(key, "")
    if doc:
        parts.append(f'  <p class="api-doc">{doc_html(doc)}</p>')
    if item.get("variants"):
        parts.append('  <ul class="api-variants">')
        notes = item.get("variant_docs", {})
        for name, params in item["variants"]:
            note = notes.get(name, "")
            suffix = f" — {html.escape(note)}" if note else ""
            parts.append(
                f"    <li><b>{html.escape(name)}</b>{html.escape(params)}{suffix}</li>"
            )
        parts.append("  </ul>")
    parts.append("</article>")
    return "\n".join(parts), doc, key


def render(groups, docs, meta_name, version):
    total = 0
    missing = []
    nav_parts = []
    body_parts = []
    for group in groups:
        owner = group["owner"]
        body_parts.append(
            f'<section class="api-group" id="{group["anchor"]}">'
        )
        if group.get("plain"):
            group_kind = "package" if owner == "Functions" else owner.lower()
            body_parts.append(
                f'  <div class="api-group-head"><h2>{html.escape(owner)}</h2>'
                f'<span class="api-kind">{group_kind}</span></div>'
            )
        else:
            type_item = group["type"]
            if type_item is not None:
                group_label = KIND_LABEL.get(type_item["kind"], "type")
                rendered, doc, key = render_item(type_item, docs, None)
                body_parts.append(
                    f'  <div class="api-group-head"><h2>{html.escape(owner)}</h2>'
                    f'<span class="api-kind">{group_label}</span></div>'
                )
                body_parts.append(rendered)
                total += 1
                if type_item["kind"] != "impl" and not doc:
                    missing.append(key)
            else:
                body_parts.append(
                    f'  <div class="api-group-head"><h2>{html.escape(owner)}</h2></div>'
                )
        nav_sub = []
        for member in group["members"]:
            rendered, doc, key = render_item(member, docs, None)
            body_parts.append(rendered)
            total += 1
            if member["kind"] != "impl" and not doc:
                missing.append(key)
            nav_sub.append(
                f'    <a class="sub" href="#{anchor_for(member)}">{html.escape(member["full"])}</a>'
            )
        body_parts.append("</section>")
        nav_parts.append('<div class="api-nav-group">')
        nav_parts.append(
            f'  <a href="#{group["anchor"]}">{html.escape(owner)}</a>'
        )
        if not group.get("plain"):
            nav_parts.extend(nav_sub)
        else:
            for member in group["members"]:
                nav_parts.append(
                    f'  <a class="sub" href="#{anchor_for(member)}">{html.escape(member["full"])}</a>'
                )
        nav_parts.append("</div>")
    meta = "\n            ".join(
        [
            f"<span>module <b>{html.escape(meta_name)}</b></span>",
            f"<span>version <b>{html.escape(version)}</b></span>",
            f"<span><b>{total}</b> public entries</span>",
            "<span><b>1</b> package</span>",
        ]
    )
    template = TEMPLATE.read_text(encoding="utf-8")
    page = template.replace("<!-- API_META -->", meta)
    page = page.replace("<!-- API_COUNT -->", f"{total} entries")
    page = page.replace("<!-- API_NAV -->", "\n".join(nav_parts))
    page = page.replace("<!-- API_BODY -->", "\n".join(body_parts))
    return page, total, missing


def main():
    name, version = read_meta()
    docs, variants = collect_source_docs()
    entries = parse_mbti()
    groups = build_groups(entries, docs, variants)
    page, total, missing = render(groups, docs, name, version)
    OUT.write_text(page, encoding="utf-8", newline="\n")
    print(f"docs/api.html: {len(groups)} groups, {total} public entries")
    if missing:
        for key in missing:
            print(f"missing /// doc comment: {key}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
