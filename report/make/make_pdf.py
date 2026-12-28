"""Turns lab-report.md into lab-report.pdf with an invisible Chrome. It only knows the Markdown that the report uses.

Usage: python make_pdf.py <folder with lab-report.md>
"""
import html, re, subprocess, sys, tempfile
from pathlib import Path

folder = Path(sys.argv[1]).resolve()
CSS = """
@page { size: A4; margin: 14mm 16mm 15mm; @bottom-center { content: counter(page) " / " counter(pages); font: 8pt Helvetica, Arial, sans-serif; color: #777; } }
* { box-sizing: border-box; }
body { font: 9.7pt/1.42 "Helvetica Neue", Helvetica, Arial, sans-serif; color: #191919; margin: 0; }
h1 { font-size: 19pt; line-height: 1.15; margin: 0 0 1.5mm; }
h1 + p { color: #555; margin: 0 0 3mm; font-size: 9pt; }
h2 { font-size: 12.5pt; margin: 4.6mm 0 1.6mm; break-after: avoid; }
p { margin: 0 0 2.1mm; }
ul, ol { margin: 0 0 2mm; padding-left: 5mm; } li { margin: 0 0 0.9mm; }
figure { margin: 1.6mm 0 2.8mm; break-inside: avoid; text-align: center; }
figure img { width: 100%; display: block; margin: 0 auto; }
figcaption { font-size: 8.4pt; line-height: 1.35; color: #444; margin-top: 1.2mm; text-align: left; }
table { border-collapse: collapse; width: 100%; margin: 1.2mm 0 3mm; font-size: 8.8pt; line-height: 1.35; break-inside: avoid; }
th, td { border-bottom: 0.6pt solid #cfcfcf; padding: 1mm 2mm 1mm 0; text-align: left; vertical-align: top; }
th { border-bottom: 1pt solid #191919; }
code { font: 0.92em Menlo, monospace; background: #f3f3f1; padding: 0 0.6mm; border-radius: 0.6mm; }
a { color: #1f5fb0; }
"""

def inline(s):
    s = html.escape(s, quote=False)
    s = re.sub(r" {2,}\n", "<br>", s)
    s = re.sub(r"(\d) (ms|FPS|MB|MHz|Hz|Mbit/s|bits|clocks|cubes|triangles|pixels)\b", "\\1\u00a0\\2", s)   # a number and its unit stay on one line
    s = re.sub(r"(\d) × (\d)", "\\1\u00a0×\u00a0\\2", s)
    s = re.sub(r"`([^`]+)`", r"<code>\1</code>", s)
    s = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", s)
    s = re.sub(r"(?<![*\w])\*([^*]+)\*(?![*\w])", r"<em>\1</em>", s)
    return re.sub(r"\[([^\]]+)\]\(([^)]+)\)", r'<a href="\2">\1</a>', s)

def convert(text):
    blocks = [b for b in re.split(r"\n\s*\n", text.strip())]; out = []; i = 0
    while i < len(blocks):
        b = blocks[i].strip()
        if m := re.match(r"(#+) (.*)", b): out.append(f'<h{len(m[1])} id="s{m[2][0]}">{inline(m[2])}</h{len(m[1])}>')
        elif m := re.fullmatch(r"!\[([^\]]*)\]\(([^)]+)\)", b):
            cap = ""
            if i + 1 < len(blocks) and re.match(r"\*Figure \d", blocks[i+1].strip()):
                i += 1; cap = "<figcaption>" + inline(blocks[i].strip()[1:-1]) + "</figcaption>"
            name = Path(m[2]).stem
            out.append(f'<figure class="{name}"><img src="{m[2]}" alt="{html.escape(m[1])}">{cap}</figure>')
        elif b.startswith("|"):
            rows = [[c.strip() for c in l.strip().strip("|").split("|")] for l in b.split("\n")]
            t = "<tr>" + "".join(f"<th>{inline(c)}</th>" for c in rows[0]) + "</tr>"
            t += "".join("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>" for r in rows[2:])
            out.append(f"<table>{t}</table>")
        elif re.match(r"- ", b): out.append("<ul>" + "".join(f"<li>{inline(x)}</li>" for x in re.split(r"\n?- ", b)[1:]) + "</ul>")
        elif re.match(r"1\. ", b): out.append("<ol>" + "".join(f"<li>{inline(x)}</li>" for x in re.split(r"(?:^|\n)\d+\. ", b)[1:]) + "</ol>")
        elif b.startswith("<"): out.append(b)
        else: out.append(f"<p>{inline(b)}</p>")
        i += 1
    return "\n".join(out)

text = (folder / "lab-report.md").read_text()
extra = (Path(__file__).parent / "extra.css"); css = CSS + (extra.read_text() if extra.exists() else "")
title = re.match(r"# (.*)", text)[1]
page = folder / ".lab-report.html"
page.write_text(f'<!doctype html><html lang="en"><head><meta charset="utf-8"><title>{html.escape(title)}</title><style>{css}</style></head><body>{convert(text)}</body></html>')
with tempfile.TemporaryDirectory() as profile:
    subprocess.run(["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "--headless=new", "--disable-gpu", "--no-first-run", f"--user-data-dir={profile}",
                    "--no-pdf-header-footer", f"--print-to-pdf={folder / 'lab-report.pdf'}", page.as_uri()], check=True, capture_output=True, timeout=60)
page.unlink()
print("created", folder / "lab-report.pdf")
