#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise the same persistent Spotlight catalog from separate Mine guests."""
import argparse
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import zlib

from mdquery_office import check_office


def run(command, kind, path, predicate, env):
    result = subprocess.run([*command, kind, str(path), predicate], env=env,
                            capture_output=True, text=True, timeout=20)
    if result.returncode:
        raise AssertionError(f"{kind}: {result.returncode}\n{result.stdout}{result.stderr}")
    return {Path(line.split("\t")[0]): int(line.split("\t")[1])
            for line in result.stdout.splitlines()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("mine", "runtime", "probe"):
        parser.add_argument("--" + name, required=True, type=Path)
    parser.add_argument("--arch", choices=("x86_64", "arm64"))
    parser.add_argument("--other-probe", type=Path)
    parser.add_argument("--other-arch", choices=("x86_64", "arm64"))
    parser.add_argument("--pdf-probe", type=Path)
    args = parser.parse_args()

    def command(probe, arch):
        base = [str(args.mine.resolve()), "run"]
        if arch:
            base += ["--arch", arch]
        return base + ["--runtime", str(args.runtime.resolve()), str(probe.resolve())]

    seed = command(args.probe, args.arch)
    query = command(args.other_probe or args.probe, args.other_arch or args.arch)
    predicate = "kMDItemFSName == '*.mine-catalog'"
    with tempfile.TemporaryDirectory(prefix="mine-mdquery-catalog-") as scratch:
        root = Path(scratch)
        home, cache, directory = root / "home", root / "cache", root / "documents"
        home.mkdir()
        cache.mkdir()
        directory.mkdir()
        env = dict(os.environ, HOME=str(home), XDG_CACHE_HOME=str(cache))
        first = directory / "first.mine-catalog"
        deep = directory / "nested"
        deep.mkdir()
        old = deep / "old.mine-catalog"
        first.write_bytes(b"four")
        old.write_bytes(b"old")
        hidden = directory / ".hidden.mine-catalog"
        hidden.touch()
        package = directory / "Skip.app"
        package.mkdir()
        (package / "excluded.mine-catalog").touch()
        (directory / "link").symlink_to(deep)
        assert run(query,"local",directory,predicate,env) == {}
        assert run(seed,"explicit",directory,predicate,env) == {first:4,old:3}

        catalog = cache / "mine/org.mine.Spotlight/catalog-v1.sqlite3"
        assert catalog.is_file(), catalog
        with sqlite3.connect(catalog) as db:
            assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
            assert db.execute("SELECT local FROM roots WHERE path=?", (str(directory),)).fetchone() == (1,)
            saved = dict(db.execute("SELECT path,stamp FROM directories"))
            assert str(directory) in saved and str(deep) in saved and str(package) not in saved
        assert run(query,"local",directory,predicate,env) == {first:4,old:3}
        assert run(query,"network",directory,predicate,env) == {}

        before_directory = directory.stat()
        first.write_bytes(b"edited in place between processes")
        after_directory = directory.stat()
        assert before_directory.st_mtime_ns == after_directory.st_mtime_ns
        assert run(query,"all",directory,predicate + " && kMDItemFSSize > 20",env) == {first:33}
        old.unlink()
        new = deep / "new.mine-catalog"
        new.write_bytes(b"replacement")
        assert run(query,"local",directory,predicate,env) == {first:33,new:11}
        with sqlite3.connect(catalog) as db:
            refreshed = dict(db.execute("SELECT path,stamp FROM directories"))
            assert refreshed[str(directory)] == saved[str(directory)]
            assert refreshed[str(deep)] != saved[str(deep)]
        new.unlink()
        deep.rmdir()
        assert run(query,"local",directory,predicate,env) == {first:33}
        unusable = root / "cache-file"
        unusable.touch()
        assert run(query,"explicit",directory,predicate,dict(env,XDG_CACHE_HOME=str(unusable))) == {first:33}
        check_content(seed, query, directory, cache, env, unusable)
        pdfkit = command(args.pdf_probe, args.arch) if args.pdf_probe else None
        check_pdf(seed, query, directory, env, pdfkit)

        def office_search(command, scope):
            def search(needle, flags=""):
                return run(command, scope, directory, f"kMDItemTextContent == '*{needle}*'{flags}", env)
            return search

        check_office(office_search(seed, "explicit"), office_search(query, "local"), directory, cache)
    print("MDQuery reused the persistent catalog across processes and reconciled offline names and content changes")


def check_content(seed, query, directory, cache, env, unusable):
    def text(needle, modifiers=""):
        return f"kMDItemTextContent == '*{needle}*'{modifiers}"

    plain = directory / "report.md"
    plain.write_bytes(b"Status:\nNeedle42 complete\n")
    miss = directory / "different.txt"
    miss.write_bytes(b"Status: Needle41 complete\n")
    html = directory / "article.html"
    html.write_text("<html><head><script>Needle42</script></head><body>"
                    "<p>Needle<b>42</b> &amp; friends</p><div hidden>Secret42</div>"
                    "<style>Secret42</style><!--Secret42--></body></html>", encoding="utf-8")
    international = directory / "international.txt"
    international.write_text("星光报告和 café", encoding="utf-16")
    (directory / "invalid.txt").write_bytes(b"Needle42\x00\xff")
    (directory / "large.txt").write_bytes(b"Needle42" + b"x" * (2 * 1024 * 1024))
    (directory / "other.dat").write_bytes(b"Needle42")
    (directory / "alias.txt").symlink_to(plain)
    os.mkfifo(directory / "pipe.txt")
    expected = {plain: plain.stat().st_size, html: html.stat().st_size}
    assert run(seed,"explicit",directory,text("Needle42"),env) == expected
    assert run(query,"local",directory,text("Needle42"),env) == expected
    assert run(query,"local",directory,text("needle42"),env) == {}
    assert run(query,"local",directory,text("needle42","c"),env) == expected
    assert run(query,"local",directory,text("Secret42"),env) == {}
    assert set(run(query,"local",directory,text("& friends"),env)) == {html}
    assert set(run(query,"local",directory,text("42"),env)) == {plain, html}
    assert set(run(query,"local",directory,text("星光报告"),env)) == {international}
    assert set(run(query,"local",directory,text("CAFE","cd"),env)) == {international}
    assert set(run(query,"local",directory,text("Needle42") + " && kMDItemFSName == '*.md'",env)) == {plain}
    assert run(query,"explicit",directory,text("Needle42"),dict(env,XDG_CACHE_HOME=str(unusable))) == expected

    index = cache / "mine/org.mine.Spotlight/content-v1.sqlite3"
    assert index.is_file(), index
    dir_stamp = directory.stat().st_mtime_ns
    file_stamp = plain.stat()
    plain.write_bytes(plain.read_bytes().replace(b"Needle42",b"Needle43"))
    os.utime(plain, ns=(file_stamp.st_atime_ns, file_stamp.st_mtime_ns))
    assert plain.stat().st_size == file_stamp.st_size
    assert directory.stat().st_mtime_ns == dir_stamp
    assert set(run(query,"local",directory,text("Needle42"),env)) == {html}
    assert set(run(seed,"local",directory,text("Needle43"),env)) == {plain}
    with sqlite3.connect(index) as db:
        assert db.execute("PRAGMA integrity_check").fetchone() == ("ok",)
        db.execute("INSERT INTO postings(postings,rank) VALUES('integrity-check',1)")
        indexed = db.execute("SELECT path FROM documents JOIN postings ON documents.id=postings.rowid "
                             "WHERE postings MATCH ?", ('"Needle42"',))
        assert [Path(row[0]) for row in indexed] == [html]
    html.unlink()
    assert run(query,"local",directory,text("Needle42"),env) == {}
    print("MDQuery searched decoded text and HTML with persistent FTS5, attribute privacy and offline invalidation")


def pdf_fixture(token):
    pages = [b"BT /F1 12 Tf 20 100 Td (First page) Tj ET",
             b"1 0 0 rg 15 15 20 20 re f",
             b"BT /F1 12 Tf 20 100 Td (Cr\\350me Caf\\351 " + token + b") Tj ET"]
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>",
               b"<< /Type /Pages /Count 3 /Kids [3 0 R 4 0 R 5 0 R] >>"]
    for stream in (6,7,8):
        objects.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 144] /Contents {stream} 0 R "
                       "/Resources << /Font << /F1 9 0 R >> >> >>".encode())
    for page in pages:
        compressed = zlib.compress(page)
        objects.append(f"<< /Length {len(compressed)} /Filter /FlateDecode >>\nstream\n".encode()
                       + compressed + b"\nendstream")
    objects.extend([b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
                    b"<< /Title (PDFMetadataBait) >>"])
    output = bytearray(b"%PDF-1.4\n")
    offsets = []
    for index, obj in enumerate(objects, start=1):
        offsets.append(len(output))
        output.extend(f"{index} 0 obj\n".encode() + obj + b"\nendobj\n")
    xref = len(output)
    output.extend(f"xref\n0 {len(objects)+1}\n0000000000 65535 f \n".encode())
    for offset in offsets:
        output.extend(f"{offset:010d} 00000 n \n".encode())
    output.extend(f"trailer\n<< /Size {len(objects)+1} /Root 1 0 R /Info 10 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode())
    return output


def check_pdf(seed, query, directory, env, pdfkit):
    def text(needle, modifiers=""):
        return f"kMDItemTextContent == '*{needle}*'{modifiers}"

    pdf = directory / "actual.pdf"
    pdf.write_bytes(pdf_fixture(b"SecondPageToken24"))
    if pdfkit:
        result = subprocess.run([*pdfkit, str(pdf)], env=env, capture_output=True, text=True, timeout=20)
        assert result.returncode == 0, (result.returncode, result.stdout, result.stderr)
        print(result.stdout.rstrip())
    assert set(run(seed,"explicit",directory,text("SecondPageToken24"),env)) == {pdf}
    assert set(run(query,"local",directory,text("creme cafe","cd"),env)) == {pdf}
    assert run(query,"local",directory,text("PDFMetadataBait"),env) == {}
    stamp = directory.stat().st_mtime_ns
    pdf.write_bytes(pdf_fixture(b"SecondPageToken25"))
    assert directory.stat().st_mtime_ns == stamp
    assert run(query,"local",directory,text("SecondPageToken24"),env) == {}
    assert set(run(seed,"local",directory,text("SecondPageToken25"),env)) == {pdf}
    print("MDQuery indexed actual compressed PDF page text and invalidated the body after an edit")


if __name__ == "__main__":
    main()
