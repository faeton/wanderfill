"""Write Sources/WanderModel/Plan/PageTemplates.swift: the two review pages of the Python
package (`src/wanderfill/plan/*_page.html`), as Swift raw string literals.

A list's page is the template with the list in it (`manifest.fill_page`), and Swift has to
write the same bytes. The literal is the file's text exactly; `PageTemplateTests` compares
the two, so a page changed in Python and not embedded again fails the suite.

Run from swift/ after a page changes:

    python3 Tools/embed-pages.py
"""

from __future__ import annotations

from pathlib import Path

SWIFT = Path(__file__).resolve().parents[1]
PLAN = SWIFT.parent / "src" / "wanderfill" / "plan"
OUT = SWIFT / "Sources" / "WanderModel" / "Plan" / "PageTemplates.swift"
PAGES = (("review", "review_page.html"), ("trips", "trips_page.html"))


def literal(text: str) -> str:
    if "\r" in text:
        raise SystemExit("a page with a carriage return: a Swift literal would lose it")
    hashes = "#"
    while f'"""{hashes}' in text or f"\\{hashes}" in text:
        hashes += "#"
    # The newline before the closing delimiter is not part of the text.
    return f'{hashes}"""\n{text}\n"""{hashes}'


def main() -> None:
    parts = [
        "// Written by Tools/embed-pages.py from src/wanderfill/plan/*_page.html. Do not edit:\n"
        "// change the page there and run the script again.\n\n"
        "/// The pages a list is shown on, as `manifest.fill_page` reads them.\n"
        "public enum PageTemplate {\n"
    ]
    for name, file in PAGES:
        text = (PLAN / file).read_text(encoding="utf-8")
        parts.append(f"    /// `{file}`\n    public static let {name} = {literal(text)}\n\n")
    parts[-1] = parts[-1].rstrip("\n") + "\n"
    parts.append("}\n")
    OUT.write_text("".join(parts), encoding="utf-8")


if __name__ == "__main__":
    main()
