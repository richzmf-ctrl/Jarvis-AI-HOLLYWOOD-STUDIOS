"""Generates the EPUB and DOCX test fixtures (deflate-compressed ZIPs). Original sample text, no third-party content."""
import sys, zipfile, os
out = sys.argv[1]
chapters = [
 ("Chapter One", "Beau hit the water before the sun was up. The pool was his; nobody expected anything from him there. " * 6),
 ("Chapter Two", "Oliver Fowler, the team captain, was waiting on the deck with two cups of coffee and a grin. " * 8),
 ("Chapter Three", "The relay handover failed again. &quot;You leave early,&quot; Oliver said. Beau did not answer. " * 5),
]
with zipfile.ZipFile(os.path.join(out, "sample.epub"), "w") as z:
    z.writestr(zipfile.ZipInfo("mimetype"), "application/epub+zip", compress_type=zipfile.ZIP_STORED)
    z.writestr("META-INF/container.xml", '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>', compress_type=zipfile.ZIP_DEFLATED)
    manifest = "".join(f'<item id="c{i}" href="ch{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(len(chapters)))
    spine = "".join(f'<itemref idref="c{i}"/>' for i in range(len(chapters)))
    z.writestr("OEBPS/content.opf", f'<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata/><manifest>{manifest}</manifest><spine>{spine}</spine></package>', compress_type=zipfile.ZIP_DEFLATED)
    for i, (t, body) in enumerate(chapters):
        z.writestr(f"OEBPS/ch{i}.xhtml", f'<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>{t}</title></head><body><h1>{t}</h1><p>{body}</p><p>Snow fell on the campus.</p></body></html>', compress_type=zipfile.ZIP_DEFLATED)
paras = ["INT. AQUATIC CENTER - NIGHT", "", "Beau swims alone.", "", "OLIVER", "You're early.", "", "BEAU", "You're in my lane."]
body = "".join(f"<w:p><w:r><w:t>{p}</w:t></w:r></w:p>" for p in paras)
with zipfile.ZipFile(os.path.join(out, "sample.docx"), "w", compression=zipfile.ZIP_DEFLATED) as z:
    z.writestr("[Content_Types].xml", '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>')
    z.writestr("word/document.xml", f'<?xml version="1.0"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>{body}</w:body></w:document>')
print("fixtures written")
