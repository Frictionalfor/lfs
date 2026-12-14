#include "doc_parser.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(void) {
    assert(doc_detect_format("report.docx") == DOC_FMT_DOCX);
    assert(doc_detect_format("/tmp/notes.ODT") == DOC_FMT_ODT);
    assert(doc_detect_format("letter.rtf") == DOC_FMT_RTF);
    assert(doc_detect_format("legacy.doc") == DOC_FMT_DOC_BINARY);
    assert(doc_detect_format("README.md") == DOC_FMT_MARKDOWN);
    assert(doc_detect_format("notes.txt") == DOC_FMT_PLAIN);

    /* DOCX XML extraction */
    const char *docx_xml =
        "<w:document><w:body>"
        "<w:p><w:r><w:t>Hello &amp; Welcome</w:t></w:r></w:p>"
        "<w:p><w:r><w:t>Line&#x20;two</w:t></w:r></w:p>"
        "</w:body></w:document>";
    char *out = NULL;
    size_t len = 0;
    assert(doc_extract_xml_text(docx_xml, strlen(docx_xml), DOC_FMT_DOCX, &out, &len) == 0);
    assert(strcmp(out, "Hello & Welcome\nLine two\n") == 0);
    free(out);

    /* ODT XML extraction */
    const char *odt_xml =
        "<office:document-content><office:body><office:text>"
        "<text:h text:outline-level=\"1\">Title</text:h>"
        "<text:p>Item 1<text:tab/>Done &lt;ok&gt;</text:p>"
        "</office:text></office:body></office:document-content>";
    out = NULL;
    assert(doc_extract_xml_text(odt_xml, strlen(odt_xml), DOC_FMT_ODT, &out, &len) == 0);
    assert(strcmp(out, "Title\nItem 1\tDone <ok>\n") == 0);
    free(out);

    /* RTF extraction */
    const char *rtf =
        "{\\rtf1\\ansi{\\fonttbl{\\f0 Sans;}}Heading\\par Second\\~line\\u8212?dash}";
    out = NULL;
    assert(doc_extract_rtf_text(rtf, strlen(rtf), &out, &len) == 0);
    assert(strcmp(out, "Heading\nSecond line\xe2\x80\x94" "dash") == 0);
    free(out);

    /* Legacy DOC ASCII block extraction */
    const uint8_t bin_doc[] = {
        0xD0, 0xCF, 0x11, 0xE0, 0x00, 0x01,
        'I', 'n', 'a', 't', 'o', 'r', ' ', 'D', 'o', 'c', 0x00, 0x02,
        'x', 'y' /* too short (< 6) */
    };
    out = NULL;
    assert(doc_extract_legacy_doc_text(bin_doc, sizeof(bin_doc), &out, &len) == 0);
    assert(strcmp(out, "Inator Doc\n") == 0);
    free(out);

    printf("test_doc_parser: PASS\n");
    return 0;
}
