#ifndef LFS_DOC_PARSER_H
#define LFS_DOC_PARSER_H

#include <stddef.h>
#include <stdint.h>

typedef enum {
    DOC_FMT_PLAIN = 0,
    DOC_FMT_MARKDOWN,
    DOC_FMT_DOCX,
    DOC_FMT_ODT,
    DOC_FMT_RTF,
    DOC_FMT_DOC_BINARY
} doc_format_t;

doc_format_t doc_detect_format(const char *path);
const char *doc_format_label(doc_format_t fmt);

int doc_extract_xml_text(const char *xml, size_t len, doc_format_t fmt,
                         char **out_text, size_t *out_len);
int doc_extract_rtf_text(const char *rtf, size_t len,
                         char **out_text, size_t *out_len);
int doc_extract_legacy_doc_text(const uint8_t *buf, size_t len,
                                char **out_text, size_t *out_len);

#endif
