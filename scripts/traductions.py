#!/usr/bin/env python3
"""Traductions de ClassicPod (iPhone et Android) : un seul catalogue, i18n/en.json (clé = texte français).

    scripts/traductions.py verifier     # textes tr("…") du code sans traduction, traductions inutilisées, {n} incohérents
    scripts/traductions.py completer    # ajoute au catalogue les textes nouveaux (traduction vide, à remplir)
    scripts/traductions.py generer      # écrit les fichiers des apps (à relancer après chaque modification du catalogue)

Fichiers générés (à ne pas modifier à la main) :
- ios/Resources/en.lproj/Localizable.strings  : textes utilisés par le code iPhone ;
- android/app/src/main/assets/i18n/en.json     : textes utilisés par le code Android.

Dans le code : tr("Texte français") ; valeurs insérées : tr("« {0} » ajoutée", nom). Seuls les textes écrits en une
seule chaîne littérale dans l'appel sont repérés (pas de concaténation ni d'interpolation dans la clé).
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "i18n/en.json"
IOS_OUT = "ios/Resources/en.lproj/Localizable.strings"
ANDROID_OUT = "android/app/src/main/assets/i18n/en.json"

# tr("…") : chaîne littérale sur une ligne (Swift et Kotlin).
CALL = re.compile(r'\btr\(\s*"((?:[^"\\\n]|\\.)*)"')
PLACEHOLDER = re.compile(r"\{\d+\}")


def unescape(s: str) -> str:
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            if n == "n": out.append("\n"); i += 2; continue
            if n == "t": out.append("\t"); i += 2; continue
            if n in "\"\\'$": out.append(n); i += 2; continue
            if n == "u":
                m = re.match(r"u\{([0-9a-fA-F]+)\}", s[i + 1:]) or re.match(r"u([0-9a-fA-F]{4})", s[i + 1:])
                if m: out.append(chr(int(m.group(1), 16))); i += 1 + m.end(); continue
        out.append(c); i += 1
    return "".join(out)


def keys_in(paths) -> dict:
    """Clé → première occurrence (fichier:ligne)."""
    found = {}
    for p in paths:
        text = p.read_text(errors="ignore")
        for m in CALL.finditer(text):
            k = unescape(m.group(1))
            found.setdefault(k, f"{p.relative_to(ROOT) if p.is_relative_to(ROOT) else p}:{text[:m.start()].count(chr(10)) + 1}")
    return found


def sources(base: Path, platform: str):
    if platform == "ios":
        return sorted((base / "ios/Sources").rglob("*.swift"))
    return sorted(p for p in (base / "android").rglob("*.kt") if "/build/" not in p.as_posix() and "/src/test/" not in p.as_posix())


def load() -> dict:
    return json.loads(CATALOG.read_text()) if CATALOG.exists() else {}


def save(cat: dict):
    CATALOG.parent.mkdir(exist_ok=True)
    CATALOG.write_text(json.dumps(cat, ensure_ascii=False, indent=1, sort_keys=True) + "\n")


def strings_escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def generate(base: Path, cat: dict):
    """Fichiers de chaque plateforme, limités aux textes que son code utilise (base = racine du dépôt à écrire)."""
    for platform, out in (("ios", IOS_OUT), ("android", ANDROID_OUT)):
        if not (base / platform).exists():
            continue
        used = keys_in(sources(base, platform))
        entries = {k: cat[k] for k in sorted(used) if cat.get(k)}
        f = base / out
        f.parent.mkdir(parents=True, exist_ok=True)
        if platform == "ios":
            body = "/* Généré par scripts/traductions.py depuis i18n/en.json : ne pas modifier. */\n"
            body += "".join(f'"{strings_escape(k)}" = "{strings_escape(v)}";\n' for k, v in entries.items())
            f.write_text(body)
        else:
            f.write_text(json.dumps(entries, ensure_ascii=False, indent=0, sort_keys=True) + "\n")
        print(f"{out} : {len(entries)} textes")


def check(cat: dict) -> int:
    used = {**keys_in(sources(ROOT, "ios")), **keys_in(sources(ROOT, "android"))}
    missing = [k for k in used if not cat.get(k)]
    unused = [k for k in cat if k not in used]
    bad = [k for k, v in cat.items() if v and sorted(PLACEHOLDER.findall(k)) != sorted(PLACEHOLDER.findall(v))]
    interp = [k for k in used if "\\(" in k or re.search(r"\$[{a-zA-Z_]", k)]
    for k in interp: print(f"Clé avec interpolation (utiliser {{0}}) : {used[k]} : {k!r}")
    for k in missing: print(f"À traduire : {used[k]} : {k!r}")
    for k in bad: print(f"Valeurs {{n}} différentes : {k!r} → {cat[k]!r}")
    for k in unused: print(f"Inutilisé : {k!r}")
    print(f"{len(used)} textes dans le code, {len(cat)} dans le catalogue : {len(missing)} à traduire, "
          f"{len(bad)} incohérents, {len(unused)} inutilisés.")
    return 1 if missing or bad or interp else 0


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    cat = load()
    if cmd == "verifier":
        sys.exit(check(cat))
    elif cmd == "completer":
        used = {**keys_in(sources(ROOT, "ios")), **keys_in(sources(ROOT, "android"))}
        new = [k for k in used if k not in cat]
        for k in new: cat[k] = ""
        save(cat)
        print(f"{len(new)} textes ajoutés au catalogue (traduction à remplir).")
    elif cmd == "generer":
        generate(ROOT, cat)
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
