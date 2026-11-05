"""Generate the study-notes PDFs used as the "prompt complexity" factor (1, 10 and 50 pages).

Writes loadgen/notes/notes_<pages>p.pdf. Standard library only: the PDF is assembled by hand
with one Helvetica text stream per page, which pypdf (used by the backend) extracts as plain text.
Text is generated from a fixed seed, so every run uploads identical files.

    python3 loadgen/make_notes_pdf.py            # 1, 10 and 50 pages
    python3 loadgen/make_notes_pdf.py 5 20       # custom page counts
"""
import os
import random
import sys

LINES_PER_PAGE = 48
WORDS_PER_LINE = 13
RANDOM_SEED = 533
OUTPUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "notes")
DEFAULT_PAGE_COUNTS = (1, 10, 50)

TOPICS = ("cell membrane", "enzyme kinetics", "glycolysis", "the Krebs cycle", "oxidative phosphorylation",
          "photosynthesis", "DNA replication", "transcription", "translation", "mitosis", "meiosis",
          "natural selection", "osmosis", "active transport", "signal transduction", "homeostasis")
VERBS = ("regulates", "depends on", "produces", "is inhibited by", "converts", "requires", "transports",
         "is catalysed by", "releases", "stores")
OBJECTS = ("ATP", "glucose", "oxygen", "carbon dioxide", "NADH", "amino acids", "a concentration gradient",
           "ribosomes", "the nucleus", "hydrogen ions", "membrane proteins", "messenger RNA")


def make_line(rng):
    """Return one line of plausible biology notes, about WORDS_PER_LINE words long."""
    words = []
    while len(words) < WORDS_PER_LINE:
        words += f"{rng.choice(TOPICS).capitalize()} {rng.choice(VERBS)} {rng.choice(OBJECTS)}.".split()
    return " ".join(words[:WORDS_PER_LINE])


def page_stream(lines):
    """Build the PDF content stream that draws the given lines top to bottom."""
    assert 0 < len(lines) <= LINES_PER_PAGE
    escaped = [line.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)") for line in lines]
    body = " T*\n".join(f"({line}) Tj" for line in escaped)
    return f"BT /F1 10 Tf 14 TL 50 760 Td\n{body}\nET".encode("latin-1")


def build_pdf(page_count, rng):
    """Return the bytes of a valid PDF with page_count pages of notes."""
    assert page_count > 0
    # Object numbers: 1 catalog, 2 page tree, 3 font, then a (page, content) pair per page
    page_ids = [4 + 2 * i for i in range(page_count)]
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        f"<< /Type /Pages /Kids [{' '.join(f'{n} 0 R' for n in page_ids)}] /Count {page_count} >>".encode(),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
    ]
    for page_id in page_ids:
        stream = page_stream([make_line(rng) for _ in range(LINES_PER_PAGE)])
        objects.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
                       f"/Resources << /Font << /F1 3 0 R >> >> /Contents {page_id + 1} 0 R >>".encode())
        objects.append(b"<< /Length %d >>\nstream\n%s\nendstream" % (len(stream), stream))

    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += b"%d 0 obj\n%s\nendobj\n" % (number, body)
    xref_start = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)
    out += b"".join(b"%010d 00000 n \n" % offset for offset in offsets)
    out += b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref_start)
    return bytes(out)


def main(args):
    """Write one PDF per requested page count."""
    page_counts = [int(arg) for arg in args] or list(DEFAULT_PAGE_COUNTS)
    if any(count <= 0 for count in page_counts):
        sys.exit("page counts must be positive integers")
    os.makedirs(OUTPUT_DIR, exist_ok=True)
    for count in page_counts:
        path = os.path.join(OUTPUT_DIR, f"notes_{count}p.pdf")
        with open(path, "wb") as f:
            f.write(build_pdf(count, random.Random(RANDOM_SEED)))
        print(f"wrote {path}")


if __name__ == "__main__":
    main(sys.argv[1:])
