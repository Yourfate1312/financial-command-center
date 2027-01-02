#!/usr/bin/env python3
"""Dashboard — open a password-protected statement PDF and print its text, for the statement watcher.

Nothing is stored. For a name+DOB password (Kotak, CSB) pass --name and the 366 day/month
combinations are tried locally until the PDF opens; no date of birth is kept. For a fixed password
(PAN, CRN) pass --password, used once and never written anywhere. Reads the PDF from a path the
watcher already downloaded to the session scratchpad.

Usage:
  python3 -I scripts/open_pdf.py FILE.pdf --name Jainiel --case lower   # tries <first4><DDMM>, Kotak style
  python3 -I scripts/open_pdf.py FILE.pdf --name JAINIEL --case upper   # CSB style (caps)
  python3 -I scripts/open_pdf.py FILE.pdf --key-env                     # uses the STATEMENT_PDF_KEY environment variable
  python3 -I scripts/open_pdf.py FILE.pdf --password ABCDE1234F         # PAN / CRN (used once, not stored)
With --key-env the key is never printed, and it is masked if the statement text contains it. Exit 3: variable not set.
Prints the extracted text (truncated) to stdout, and on the first line: OPENED pw-kind.
"""
import argparse, os, re, sys
from pypdf import PdfReader


def text_of(path):
    r = PdfReader(path)
    return r, "".join((p.extract_text() or "") for p in r.pages)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("file")
    ap.add_argument("--name")
    ap.add_argument("--case", choices=["lower", "upper"], default="lower")
    ap.add_argument("--password")
    ap.add_argument("--key-env", action="store_true")
    ap.add_argument("--max-chars", type=int, default=20000)
    a = ap.parse_args()
    r = PdfReader(a.file)
    if not r.is_encrypted:
        print("OPENED not-encrypted")
        print("".join((p.extract_text() or "") for p in r.pages)[:a.max_chars]); return
    if a.key_env:
        key = os.environ.get("STATEMENT_PDF_KEY", "").strip().upper()
        if not key:
            print("STATEMENT_PDF_KEY is not set in this session.", file=sys.stderr); sys.exit(3)
        if r.decrypt(key) == 0:
            sys.exit("The saved key did not open the PDF.")
        text = "".join((p.extract_text() or "") for p in r.pages)
        print("OPENED saved-key")
        print(re.sub(r"\s*".join(map(re.escape, key)), "[masked]", text, flags=re.I)[:a.max_chars]); return
    if a.password:
        if r.decrypt(a.password) == 0:
            sys.exit("Password did not open the PDF.")
        print("OPENED fixed-password")
        print("".join((p.extract_text() or "") for p in r.pages)[:a.max_chars]); return
    if not a.name:
        sys.exit("Encrypted PDF needs --name (name+DOB) or --password.")
    first4 = "".join(c for c in a.name if c.isalnum())[:4]
    first4 = first4.upper() if a.case == "upper" else first4.lower()
    from calendar import monthrange
    for mth in range(1, 13):
        for day in range(1, monthrange(2024, mth)[1] + 1):
            pw = f"{first4}{day:02d}{mth:02d}"
            try:
                if r.decrypt(pw) != 0:
                    print(f"OPENED name+DOB ({first4}+DDMM)")
                    print("".join((p.extract_text() or "") for p in r.pages)[:a.max_chars]); return
            except Exception:  # noqa: BLE001
                pass
    sys.exit("No name+DOB combination opened the PDF (check the name spelling, or it may use a different password).")


if __name__ == "__main__":
    main()
