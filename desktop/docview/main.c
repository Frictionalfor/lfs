#include "doc_parser.h"

#include <archive.h>
#include <archive_entry.h>
#include <gtk/gtk.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    GtkWidget *window;
    GtkWidget *text_view;
    GtkWidget *status_label;
    GtkWidget *search_bar;
    GtkWidget *search_entry;
    GtkTextBuffer *buffer;
    PangoFontDescription *font_desc;
    int font_size;
    char current_path[1024];
} doc_app_t;

static int read_entire_file(const char *path, uint8_t **out_buf, size_t *out_len) {
    FILE *fp = fopen(path, "rb");
    if (!fp) return -1;
    if (fseek(fp, 0, SEEK_END) != 0) { fclose(fp); return -1; }
    long sz = ftell(fp);
    if (sz < 0) { fclose(fp); return -1; }
    rewind(fp);
    uint8_t *buf = malloc((size_t)sz + 1);
    if (!buf) { fclose(fp); return -1; }
    size_t got = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);
    buf[got] = '\0';
    *out_buf = buf;
    *out_len = got;
    return 0;
}

static int read_zip_member(const char *zip_path, const char *member_name,
                           char **out_buf, size_t *out_len) {
    struct archive *a = archive_read_new();
    struct archive_entry *entry = NULL;
    archive_read_support_format_zip(a);
    archive_read_support_filter_all(a);
    if (archive_read_open_filename(a, zip_path, 16384) != ARCHIVE_OK) {
        archive_read_free(a);
        return -1;
    }

    int found = -1;
    while (archive_read_next_header(a, &entry) == ARCHIVE_OK) {
        const char *name = archive_entry_pathname(entry);
        if (name && strcmp(name, member_name) == 0) {
            int64_t size = archive_entry_size(entry);
            size_t cap = (size > 0 && size < 32 * 1024 * 1024) ? (size_t)size : 65536;
            size_t len = 0;
            char *buf = malloc(cap + 1);
            if (!buf) break;
            for (;;) {
                if (len + 16384 + 1 > cap) {
                    cap *= 2;
                    char *nb = realloc(buf, cap + 1);
                    if (!nb) { free(buf); buf = NULL; break; }
                    buf = nb;
                }
                la_ssize_t r = archive_read_data(a, buf + len, cap - len);
                if (r < 0) { free(buf); buf = NULL; break; }
                if (r == 0) break;
                len += (size_t)r;
            }
            if (buf) {
                buf[len] = '\0';
                *out_buf = buf;
                *out_len = len;
                found = 0;
            }
            break;
        }
        archive_read_data_skip(a);
    }

    archive_read_free(a);
    return found;
}

static void load_document(doc_app_t *app, const char *path) {
    if (!path || !*path) return;
    doc_format_t fmt = doc_detect_format(path);
    char *text = NULL;
    size_t text_len = 0;

    if (fmt == DOC_FMT_DOCX || fmt == DOC_FMT_ODT) {
        const char *member = (fmt == DOC_FMT_DOCX) ? "word/document.xml" : "content.xml";
        char *xml = NULL;
        size_t xml_len = 0;
        if (read_zip_member(path, member, &xml, &xml_len) == 0) {
            doc_extract_xml_text(xml, xml_len, fmt, &text, &text_len);
            free(xml);
        }
    } else if (fmt == DOC_FMT_RTF) {
        uint8_t *raw = NULL;
        size_t raw_len = 0;
        if (read_entire_file(path, &raw, &raw_len) == 0) {
            doc_extract_rtf_text((const char *)raw, raw_len, &text, &text_len);
            free(raw);
        }
    } else if (fmt == DOC_FMT_DOC_BINARY) {
        uint8_t *raw = NULL;
        size_t raw_len = 0;
        if (read_entire_file(path, &raw, &raw_len) == 0) {
            doc_extract_legacy_doc_text(raw, raw_len, &text, &text_len);
            free(raw);
        }
    } else {
        uint8_t *raw = NULL;
        size_t raw_len = 0;
        if (read_entire_file(path, &raw, &raw_len) == 0) {
            text = (char *)raw;
            text_len = raw_len;
        }
    }

    if (!text) {
        char msg[1280];
        snprintf(msg, sizeof(msg), "Unable to read document: %s", path);
        gtk_text_buffer_set_text(app->buffer, msg, -1);
        gtk_label_set_text(GTK_LABEL(app->status_label), "Error reading file");
        return;
    }

    if (!g_utf8_validate(text, (gssize)text_len, NULL)) {
        gchar *valid = g_utf8_make_valid(text, (gssize)text_len);
        gtk_text_buffer_set_text(app->buffer, valid, -1);
        g_free(valid);
    } else {
        gtk_text_buffer_set_text(app->buffer, text, (gint)text_len);
    }
    free(text);

    snprintf(app->current_path, sizeof(app->current_path), "%s", path);
    const char *base = strrchr(path, '/');
    base = base ? base + 1 : path;
    char title[1152];
    snprintf(title, sizeof(title), "%s - Inator Document Viewer", base);
    gtk_window_set_title(GTK_WINDOW(app->window), title);

    gint lines = gtk_text_buffer_get_line_count(app->buffer);
    char status[256];
    snprintf(status, sizeof(status), "%s  |  %d lines", doc_format_label(fmt), lines);
    gtk_label_set_text(GTK_LABEL(app->status_label), status);
}

static void apply_font_size(doc_app_t *app) {
    char desc[64];
    snprintf(desc, sizeof(desc), "DejaVu Sans %d", app->font_size);
    if (app->font_desc) pango_font_description_free(app->font_desc);
    app->font_desc = pango_font_description_from_string(desc);
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    gtk_widget_override_font(app->text_view, app->font_desc);
    G_GNUC_END_IGNORE_DEPRECATIONS
}

static void on_open_clicked(GtkButton *btn, gpointer userdata) {
    (void)btn;
    doc_app_t *app = userdata;
    GtkWidget *dlg = gtk_file_chooser_dialog_new(
        "Open Document", GTK_WINDOW(app->window), GTK_FILE_CHOOSER_ACTION_OPEN,
        "_Cancel", GTK_RESPONSE_CANCEL, "_Open", GTK_RESPONSE_ACCEPT, NULL);
    GtkFileFilter *flt = gtk_file_filter_new();
    gtk_file_filter_set_name(flt, "Documents (.docx, .odt, .doc, .rtf, .md, .txt)");
    gtk_file_filter_add_pattern(flt, "*.docx");
    gtk_file_filter_add_pattern(flt, "*.odt");
    gtk_file_filter_add_pattern(flt, "*.doc");
    gtk_file_filter_add_pattern(flt, "*.rtf");
    gtk_file_filter_add_pattern(flt, "*.md");
    gtk_file_filter_add_pattern(flt, "*.txt");
    gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(dlg), flt);
    if (gtk_dialog_run(GTK_DIALOG(dlg)) == GTK_RESPONSE_ACCEPT) {
        char *fname = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dlg));
        load_document(app, fname);
        g_free(fname);
    }
    gtk_widget_destroy(dlg);
}

static void on_zoom_in(GtkButton *btn, gpointer userdata) {
    (void)btn;
    doc_app_t *app = userdata;
    if (app->font_size < 28) { app->font_size += 2; apply_font_size(app); }
}

static void on_zoom_out(GtkButton *btn, gpointer userdata) {
    (void)btn;
    doc_app_t *app = userdata;
    if (app->font_size > 8) { app->font_size -= 2; apply_font_size(app); }
}

static void on_edit_nvim(GtkButton *btn, gpointer userdata) {
    (void)btn;
    doc_app_t *app = userdata;
    if (!app->current_path[0]) return;
    gchar *quoted = g_shell_quote(app->current_path);
    gchar *cmd = g_strdup_printf("lfs-open-app editor %s", quoted);
    g_spawn_command_line_async(cmd, NULL);
    g_free(cmd);
    g_free(quoted);
}

static void on_search_changed(GtkSearchEntry *entry, gpointer userdata) {
    doc_app_t *app = userdata;
    const char *needle = gtk_entry_get_text(GTK_ENTRY(entry));
    if (!needle || !*needle) return;
    GtkTextIter start, mstart, mend;
    gtk_text_buffer_get_start_iter(app->buffer, &start);
    if (gtk_text_iter_forward_search(&start, needle,
            GTK_TEXT_SEARCH_CASE_INSENSITIVE, &mstart, &mend, NULL)) {
        gtk_text_buffer_select_range(app->buffer, &mstart, &mend);
        gtk_text_view_scroll_to_iter(GTK_TEXT_VIEW(app->text_view), &mstart, 0.2, FALSE, 0.0, 0.0);
    }
}

static gboolean on_key_press(GtkWidget *w, GdkEventKey *ev, gpointer userdata) {
    (void)w;
    doc_app_t *app = userdata;
    if ((ev->state & GDK_CONTROL_MASK) && (ev->keyval == GDK_KEY_f || ev->keyval == GDK_KEY_F)) {
        gboolean shown = gtk_search_bar_get_search_mode(GTK_SEARCH_BAR(app->search_bar));
        gtk_search_bar_set_search_mode(GTK_SEARCH_BAR(app->search_bar), !shown);
        if (!shown) gtk_widget_grab_focus(app->search_entry);
        return TRUE;
    }
    if ((ev->state & GDK_CONTROL_MASK) && (ev->keyval == GDK_KEY_q || ev->keyval == GDK_KEY_Q)) {
        gtk_main_quit();
        return TRUE;
    }
    return FALSE;
}

int main(int argc, char **argv) {
    gtk_init(&argc, &argv);

    doc_app_t app = {0};
    app.font_size = 12;

    app.window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_window_set_default_size(GTK_WINDOW(app.window), 820, 600);
    gtk_window_set_title(GTK_WINDOW(app.window), "Inator Document Viewer");
    g_signal_connect(app.window, "destroy", G_CALLBACK(gtk_main_quit), NULL);
    g_signal_connect(app.window, "key-press-event", G_CALLBACK(on_key_press), &app);

    GtkWidget *header = gtk_header_bar_new();
    gtk_header_bar_set_show_close_button(GTK_HEADER_BAR(header), TRUE);
    gtk_header_bar_set_title(GTK_HEADER_BAR(header), "Inator Document Viewer");
    gtk_window_set_titlebar(GTK_WINDOW(app.window), header);

    GtkWidget *btn_open = gtk_button_new_with_label("Open");
    GtkWidget *btn_zout = gtk_button_new_with_label("A-");
    GtkWidget *btn_zin  = gtk_button_new_with_label("A+");
    GtkWidget *btn_edit = gtk_button_new_with_label("NeoVim");
    g_signal_connect(btn_open, "clicked", G_CALLBACK(on_open_clicked), &app);
    g_signal_connect(btn_zout, "clicked", G_CALLBACK(on_zoom_out), &app);
    g_signal_connect(btn_zin,  "clicked", G_CALLBACK(on_zoom_in), &app);
    g_signal_connect(btn_edit, "clicked", G_CALLBACK(on_edit_nvim), &app);
    gtk_header_bar_pack_start(GTK_HEADER_BAR(header), btn_open);
    gtk_header_bar_pack_end(GTK_HEADER_BAR(header), btn_edit);
    gtk_header_bar_pack_end(GTK_HEADER_BAR(header), btn_zin);
    gtk_header_bar_pack_end(GTK_HEADER_BAR(header), btn_zout);

    GtkWidget *vbox = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    gtk_container_add(GTK_CONTAINER(app.window), vbox);

    app.search_bar = gtk_search_bar_new();
    app.search_entry = gtk_search_entry_new();
    gtk_container_add(GTK_CONTAINER(app.search_bar), app.search_entry);
    gtk_search_bar_connect_entry(GTK_SEARCH_BAR(app.search_bar), GTK_ENTRY(app.search_entry));
    g_signal_connect(app.search_entry, "search-changed", G_CALLBACK(on_search_changed), &app);
    gtk_box_pack_start(GTK_BOX(vbox), app.search_bar, FALSE, FALSE, 0);

    GtkWidget *scroll = gtk_scrolled_window_new(NULL, NULL);
    gtk_scrolled_window_set_policy(GTK_SCROLLED_WINDOW(scroll),
                                   GTK_POLICY_AUTOMATIC, GTK_POLICY_AUTOMATIC);
    gtk_box_pack_start(GTK_BOX(vbox), scroll, TRUE, TRUE, 0);

    app.text_view = gtk_text_view_new();
    gtk_text_view_set_editable(GTK_TEXT_VIEW(app.text_view), FALSE);
    gtk_text_view_set_wrap_mode(GTK_TEXT_VIEW(app.text_view), GTK_WRAP_WORD_CHAR);
    gtk_text_view_set_left_margin(GTK_TEXT_VIEW(app.text_view), 24);
    gtk_text_view_set_right_margin(GTK_TEXT_VIEW(app.text_view), 24);
    gtk_text_view_set_top_margin(GTK_TEXT_VIEW(app.text_view), 16);
    gtk_text_view_set_bottom_margin(GTK_TEXT_VIEW(app.text_view), 16);
    app.buffer = gtk_text_view_get_buffer(GTK_TEXT_VIEW(app.text_view));
    apply_font_size(&app);
    gtk_container_add(GTK_CONTAINER(scroll), app.text_view);

    app.status_label = gtk_label_new("Open a .docx, .odt, .doc, .rtf, .md, or .txt document");
    gtk_widget_set_halign(app.status_label, GTK_ALIGN_START);
    gtk_widget_set_margin_start(app.status_label, 12);
    gtk_widget_set_margin_top(app.status_label, 4);
    gtk_widget_set_margin_bottom(app.status_label, 4);
    gtk_box_pack_start(GTK_BOX(vbox), app.status_label, FALSE, FALSE, 0);

    if (argc > 1) {
        load_document(&app, argv[1]);
    } else {
        gtk_text_buffer_set_text(
            app.buffer,
            "Inator Document Viewer\n\n"
            "Click Open in the header bar or pass a file path to view:\n"
            "  - Word documents (.docx, .doc)\n"
            "  - OpenDocument text (.odt)\n"
            "  - Rich Text (.rtf)\n"
            "  - Markdown & plain text (.md, .txt)\n",
            -1);
    }

    gtk_widget_show_all(app.window);
    gtk_main();
    if (app.font_desc) pango_font_description_free(app.font_desc);
    return 0;
}
