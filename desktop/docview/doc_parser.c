#include "doc_parser.h"

#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

typedef struct {
    char *data;
    size_t len;
    size_t cap;
} strbuf_t;

static int sb_reserve(strbuf_t *sb, size_t extra) {
    if (sb->len + extra + 1 <= sb->cap) return 0;
    size_t ncap = sb->cap ? sb->cap * 2 : 1024;
    while (ncap < sb->len + extra + 1) ncap *= 2;
    char *p = realloc(sb->data, ncap);
    if (!p) return -1;
    sb->data = p;
    sb->cap = ncap;
    return 0;
}

static int sb_append_ch(strbuf_t *sb, char c) {
    if (sb_reserve(sb, 1) != 0) return -1;
    sb->data[sb->len++] = c;
    sb->data[sb->len] = '\0';
    return 0;
}

static int sb_append_str(strbuf_t *sb, const char *s, size_t n) {
    if (n == 0) return 0;
    if (sb_reserve(sb, n) != 0) return -1;
    memcpy(sb->data + sb->len, s, n);
    sb->len += n;
    sb->data[sb->len] = '\0';
    return 0;
}

static int sb_append_utf8(strbuf_t *sb, uint32_t cp) {
    char tmp[4];
    size_t n = 0;
    if (cp <= 0x7F) {
        tmp[n++] = (char)cp;
    } else if (cp <= 0x7FF) {
        tmp[n++] = (char)(0xC0 | (cp >> 6));
        tmp[n++] = (char)(0x80 | (cp & 0x3F));
    } else if (cp <= 0xFFFF) {
        tmp[n++] = (char)(0xE0 | (cp >> 12));
        tmp[n++] = (char)(0x80 | ((cp >> 6) & 0x3F));
        tmp[n++] = (char)(0x80 | (cp & 0x3F));
    } else if (cp <= 0x10FFFF) {
        tmp[n++] = (char)(0xF0 | (cp >> 18));
        tmp[n++] = (char)(0x80 | ((cp >> 12) & 0x3F));
        tmp[n++] = (char)(0x80 | ((cp >> 6) & 0x3F));
        tmp[n++] = (char)(0x80 | (cp & 0x3F));
    }
    return sb_append_str(sb, tmp, n);
}

doc_format_t doc_detect_format(const char *path) {
    if (!path) return DOC_FMT_PLAIN;
    const char *dot = strrchr(path, '.');
    if (!dot) return DOC_FMT_PLAIN;
    if (strcasecmp(dot, ".docx") == 0) return DOC_FMT_DOCX;
    if (strcasecmp(dot, ".odt") == 0) return DOC_FMT_ODT;
    if (strcasecmp(dot, ".rtf") == 0) return DOC_FMT_RTF;
    if (strcasecmp(dot, ".doc") == 0) return DOC_FMT_DOC_BINARY;
    if (strcasecmp(dot, ".md") == 0 || strcasecmp(dot, ".markdown") == 0)
        return DOC_FMT_MARKDOWN;
    return DOC_FMT_PLAIN;
}

const char *doc_format_label(doc_format_t fmt) {
    switch (fmt) {
        case DOC_FMT_DOCX:       return "Word Document (.docx)";
        case DOC_FMT_ODT:        return "OpenDocument Text (.odt)";
        case DOC_FMT_RTF:        return "Rich Text (.rtf)";
        case DOC_FMT_DOC_BINARY: return "Legacy Word (.doc)";
        case DOC_FMT_MARKDOWN:   return "Markdown (.md)";
        default:                 return "Plain Text";
    }
}

static size_t append_decoded_entity(strbuf_t *sb, const char *s, size_t rem) {
    size_t semi = 0;
    while (semi < rem && semi < 16 && s[semi] != ';') semi++;
    if (semi >= rem || s[semi] != ';') {
        sb_append_ch(sb, '&');
        return 1;
    }
    if (semi == 4 && memcmp(s, "&amp;", 5) == 0) { sb_append_ch(sb, '&'); return 5; }
    if (semi == 3 && memcmp(s, "&lt;", 4) == 0) { sb_append_ch(sb, '<'); return 4; }
    if (semi == 3 && memcmp(s, "&gt;", 4) == 0) { sb_append_ch(sb, '>'); return 4; }
    if (semi == 5 && memcmp(s, "&quot;", 6) == 0) { sb_append_ch(sb, '"'); return 6; }
    if (semi == 5 && memcmp(s, "&apos;", 6) == 0) { sb_append_ch(sb, '\''); return 6; }
    if (semi == 5 && memcmp(s, "&nbsp;", 6) == 0) { sb_append_ch(sb, ' '); return 6; }
    if (semi >= 3 && s[1] == '#') {
        uint32_t cp = 0;
        int base = (s[2] == 'x' || s[2] == 'X') ? 16 : 10;
        size_t idx = (base == 16) ? 3 : 2;
        int ok = idx < semi;
        for (; idx < semi; idx++) {
            unsigned char c = (unsigned char)s[idx];
            if (base == 16 && isxdigit(c)) {
                cp = cp * 16 + (isdigit(c) ? c - '0' : (tolower(c) - 'a' + 10));
            } else if (base == 10 && isdigit(c)) {
                cp = cp * 10 + (c - '0');
            } else {
                ok = 0;
                break;
            }
        }
        if (ok && cp > 0) {
            sb_append_utf8(sb, cp);
            return semi + 1;
        }
    }
    sb_append_ch(sb, '&');
    return 1;
}

static int tag_matches(const char *tag, size_t tag_len, const char *name) {
    size_t nlen = strlen(name);
    return tag_len == nlen && memcmp(tag, name, nlen) == 0;
}

int doc_extract_xml_text(const char *xml, size_t len, doc_format_t fmt,
                         char **out_text, size_t *out_len) {
    if (!xml || !out_text) return -1;
    strbuf_t sb = {0};
    sb_reserve(&sb, 1024);
    sb.data[0] = '\0';

    int collect_text = 0;
    int first_cell = 1;
    size_t i = 0;

    while (i < len) {
        if (xml[i] == '<') {
            size_t start = i + 1;
            size_t end = start;
            char quote = 0;
            while (end < len) {
                if (quote) {
                    if (xml[end] == quote) quote = 0;
                } else {
                    if (xml[end] == '"' || xml[end] == '\'') quote = xml[end];
                    else if (xml[end] == '>') break;
                }
                end++;
            }
            if (end >= len) break;

            int is_close = (start < end && xml[start] == '/');
            int is_self_close = (end > start && xml[end - 1] == '/');
            size_t nstart = is_close ? start + 1 : start;
            size_t nend = nstart;
            while (nend < end && !isspace((unsigned char)xml[nend]) && xml[nend] != '/') {
                nend++;
            }
            const char *tname = xml + nstart;
            size_t tlen = nend - nstart;

            if (fmt == DOC_FMT_DOCX) {
                if (tag_matches(tname, tlen, "w:t") || tag_matches(tname, tlen, "w:delText")) {
                    if (!is_close && !is_self_close) collect_text = 1;
                    else if (is_close) collect_text = 0;
                } else if (tag_matches(tname, tlen, "w:tab")) {
                    sb_append_ch(&sb, '\t');
                } else if (tag_matches(tname, tlen, "w:br") || tag_matches(tname, tlen, "w:cr")) {
                    sb_append_ch(&sb, '\n');
                } else if (tag_matches(tname, tlen, "w:tr")) {
                    if (!is_close) first_cell = 1;
                    else if (sb.len > 0 && sb.data[sb.len - 1] != '\n') sb_append_ch(&sb, '\n');
                } else if (tag_matches(tname, tlen, "w:tc")) {
                    if (!is_close) {
                        if (!first_cell) sb_append_ch(&sb, '\t');
                        first_cell = 0;
                    }
                } else if (tag_matches(tname, tlen, "w:p") && is_close) {
                    if (sb.len > 0 && sb.data[sb.len - 1] != '\n') sb_append_ch(&sb, '\n');
                }
            } else {
                /* ODT content.xml */
                if (tag_matches(tname, tlen, "text:p") || tag_matches(tname, tlen, "text:h")) {
                    if (!is_close && !is_self_close) {
                        collect_text++;
                    } else if (is_close) {
                        if (collect_text > 0) collect_text--;
                        if (sb.len > 0 && sb.data[sb.len - 1] != '\n') sb_append_ch(&sb, '\n');
                    } else if (is_self_close) {
                        sb_append_ch(&sb, '\n');
                    }
                } else if (tag_matches(tname, tlen, "text:tab")) {
                    sb_append_ch(&sb, '\t');
                } else if (tag_matches(tname, tlen, "text:line-break")) {
                    sb_append_ch(&sb, '\n');
                } else if (tag_matches(tname, tlen, "text:s")) {
                    sb_append_ch(&sb, ' ');
                }
            }
            i = end + 1;
            continue;
        }

        if (collect_text > 0) {
            if (xml[i] == '&') {
                i += append_decoded_entity(&sb, xml + i, len - i);
                continue;
            }
            if (fmt == DOC_FMT_ODT && (xml[i] == '\n' || xml[i] == '\r')) {
                i++;
                continue;
            }
            sb_append_ch(&sb, xml[i]);
        }
        i++;
    }

    *out_text = sb.data;
    if (out_len) *out_len = sb.len;
    return 0;
}

typedef struct {
    int uc;
    int skip_group;
} rtf_state_t;

int doc_extract_rtf_text(const char *rtf, size_t len,
                         char **out_text, size_t *out_len) {
    if (!rtf || !out_text) return -1;
    strbuf_t sb = {0};
    sb_reserve(&sb, 1024);
    sb.data[0] = '\0';

    rtf_state_t stack[64];
    int depth = 0;
    stack[0].uc = 1;
    stack[0].skip_group = 0;

    int skip_chars = 0;
    size_t i = 0;

    while (i < len) {
        char c = rtf[i];
        if (c == '{') {
            if (depth + 1 < 64) {
                stack[depth + 1] = stack[depth];
                depth++;
            }
            i++;
        } else if (c == '}') {
            if (depth > 0) depth--;
            skip_chars = 0;
            i++;
        } else if (c == '\\') {
            i++;
            if (i >= len) break;
            char nc = rtf[i];
            if (nc == '*' && depth > 0) {
                stack[depth].skip_group = 1;
                i++;
            } else if (nc == '\\' || nc == '{' || nc == '}') {
                if (!stack[depth].skip_group) sb_append_ch(&sb, nc);
                i++;
            } else if (nc == '\'') {
                i++;
                if (i + 1 < len && isxdigit((unsigned char)rtf[i]) && isxdigit((unsigned char)rtf[i + 1])) {
                    unsigned int v = 0;
                    for (int k = 0; k < 2; k++) {
                        unsigned char h = (unsigned char)rtf[i + k];
                        v = v * 16 + (isdigit(h) ? h - '0' : (tolower(h) - 'a' + 10));
                    }
                    i += 2;
                    if (!stack[depth].skip_group) {
                        if (skip_chars > 0) skip_chars--;
                        else sb_append_utf8(&sb, v);
                    }
                }
            } else if (nc == '~') {
                if (!stack[depth].skip_group) sb_append_ch(&sb, ' ');
                i++;
            } else if (nc == '\n' || nc == '\r') {
                if (!stack[depth].skip_group) sb_append_ch(&sb, '\n');
                i++;
            } else if (isalpha((unsigned char)nc)) {
                size_t wstart = i;
                while (i < len && isalpha((unsigned char)rtf[i])) i++;
                size_t wlen = i - wstart;
                int has_param = 0;
                long param = 0;
                int neg = 1;
                if (i < len && (rtf[i] == '-' || isdigit((unsigned char)rtf[i]))) {
                    has_param = 1;
                    if (rtf[i] == '-') { neg = -1; i++; }
                    while (i < len && isdigit((unsigned char)rtf[i])) {
                        param = param * 10 + (rtf[i] - '0');
                        i++;
                    }
                    param *= neg;
                }
                if (i < len && rtf[i] == ' ') i++;

                const char *w = rtf + wstart;
                if (wlen == 7 && memcmp(w, "fonttbl", 7) == 0) stack[depth].skip_group = 1;
                else if (wlen == 8 && memcmp(w, "colortbl", 8) == 0) stack[depth].skip_group = 1;
                else if (wlen == 10 && memcmp(w, "stylesheet", 10) == 0) stack[depth].skip_group = 1;
                else if (wlen == 4 && memcmp(w, "info", 4) == 0) stack[depth].skip_group = 1;
                else if (wlen == 4 && memcmp(w, "pict", 4) == 0) stack[depth].skip_group = 1;
                else if (wlen == 6 && memcmp(w, "object", 6) == 0) stack[depth].skip_group = 1;
                else if (wlen == 2 && memcmp(w, "uc", 2) == 0 && has_param) {
                    stack[depth].uc = (int)param;
                } else if (!stack[depth].skip_group) {
                    if ((wlen == 3 && memcmp(w, "par", 3) == 0) ||
                        (wlen == 4 && memcmp(w, "line", 4) == 0)) {
                        sb_append_ch(&sb, '\n');
                    } else if (wlen == 3 && memcmp(w, "tab", 3) == 0) {
                        sb_append_ch(&sb, '\t');
                    } else if (wlen == 1 && w[0] == 'u' && has_param) {
                        uint32_t cp = (param < 0) ? (uint32_t)(param + 65536) : (uint32_t)param;
                        sb_append_utf8(&sb, cp);
                        skip_chars = stack[depth].uc;
                    }
                }
            } else {
                i++;
            }
        } else if (c == '\r' || c == '\n') {
            i++;
        } else {
            if (!stack[depth].skip_group) {
                if (skip_chars > 0) skip_chars--;
                else sb_append_ch(&sb, c);
            }
            i++;
        }
    }

    *out_text = sb.data;
    if (out_len) *out_len = sb.len;
    return 0;
}

int doc_extract_legacy_doc_text(const uint8_t *buf, size_t len,
                                char **out_text, size_t *out_len) {
    if (!buf || !out_text) return -1;
    strbuf_t sb = {0};
    sb_reserve(&sb, 1024);
    sb.data[0] = '\0';

    size_t i = 0;
    while (i < len) {
        if ((buf[i] >= 0x20 && buf[i] <= 0x7E) || buf[i] == '\t') {
            size_t run = i;
            while (run < len && ((buf[run] >= 0x20 && buf[run] <= 0x7E) ||
                                 buf[run] == '\t' || buf[run] == '\r' || buf[run] == '\n')) {
                run++;
            }
            if (run - i >= 6) {
                for (size_t k = i; k < run; k++) {
                    if (buf[k] == '\r') sb_append_ch(&sb, '\n');
                    else sb_append_ch(&sb, (char)buf[k]);
                }
                if (sb.len > 0 && sb.data[sb.len - 1] != '\n') sb_append_ch(&sb, '\n');
            }
            i = run + 1;
        } else {
            i++;
        }
    }

    *out_text = sb.data;
    if (out_len) *out_len = sb.len;
    return 0;
}
