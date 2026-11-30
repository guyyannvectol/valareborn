// Portable Vala: one record per line, with a one-byte slot key followed by its label.
private const string LIST_SLOTS = "0123456789abcdef";
private const int LIST_LABEL_BYTES = 512;

[CCode (cname = "strndup", cheader_filename = "string.h")]
private extern string copy_list_bytes (string text, size_t count);

private unowned string list_tail (string text, int offset) {
    return (string) ((char*) text + offset);
}

public bool vr_text_validate (string state) {
    uint slots = 0;
    for (unowned string row = state; row.length != 0;) {
        unowned string? slot = Posix.strchr (LIST_SLOTS, ((char*) row)[0]);
        if (slot == null)
            return false;
        uint bit = 1U << (LIST_SLOTS.length - slot.length);
        int size = (int) Posix.strcspn (row, "\r\n");
        if ((slots & bit) != 0 || size < 2 || size > LIST_LABEL_BYTES + 1
            || ((char*) row)[size] != '\n')
            return false;
        slots |= bit;
        row = list_tail (row, size + 1);
    }
    return true;
}

public string? vr_text_dispatch (string state, int event_id, string payload) {
    switch (event_id) {
        case 1:
            if (payload.length == 0 || payload.length > LIST_LABEL_BYTES
                || Posix.strpbrk (payload, "\r\n") != null)
                return null;
            // Existing items keep their keys when another item is removed.
            for (int slot = 0; slot < LIST_SLOTS.length; slot++) {
                char key = ((char*) LIST_SLOTS)[slot];
                if (!list_has_slot (state, key))
                    return state + copy_list_bytes (list_tail (LIST_SLOTS, slot), 1) + payload + "\n";
            }
            break;
        case 2:
            if (payload.length != 1)
                return null;
            int offset = 0;
            for (unowned string row = state; row.length != 0; row = list_tail (state, offset)) {
                int size = 1 + (int) Posix.strcspn (row, "\n");
                if (((char*) row)[0] == ((char*) payload)[0])
                    return copy_list_bytes (state, offset) + list_tail (row, size);
                offset += size;
            }
            break;
    }
    return null;
}

private bool list_has_slot (string state, char key) {
    for (unowned string row = state; row.length != 0;) {
        if (((char*) row)[0] == key)
            return true;
        row = list_tail (row, 1 + (int) Posix.strcspn (row, "\n"));
    }
    return false;
}

private string escape_list_label (string label, int length) {
    string html = "";
    int offset = 0;
    while (offset < length) {
        unowned string suffix = list_tail (label, offset);
        // Escape for an HTML text node. Copy complete runs of UTF-8 bytes verbatim.
        int size = (int) Posix.strcspn (suffix, "&<>\n");
        html += copy_list_bytes (suffix, size);
        offset += size;
        if (offset == length)
            break;
        switch (((char*) label)[offset++]) {
            case '&': html += "&amp;"; break;
            case '<': html += "&lt;"; break;
            case '>': html += "&gt;"; break;
        }
    }
    return html;
}

public string vr_text_view (string state) {
    string items = "";
    int count = 0;
    for (unowned string row = state; row.length != 0;) {
        int size = (int) Posix.strcspn (row, "\n");
        string key = copy_list_bytes (row, 1);
        items += "<li><span>" + escape_list_label (list_tail (row, 1), size - 1)
            + "</span> <button type=\"button\" data-vr-event=\"2\" data-vr-payload=\"" + key
            + "\">Supprimer</button></li>";
        row = list_tail (row, size + 1);
        count++;
    }
    string html = "<ul>" + items + "</ul>";
    if (count == LIST_SLOTS.length)
        return html + "<p>Liste pleine (16 éléments). Supprimez un élément pour en ajouter.</p>";
    return html + "<form data-vr-event=\"1\"><label>Élément "
        + "<input type=\"text\" name=\"vr-payload\" data-vr-focus=\"entry\" maxlength=\"160\" required></label> "
        + "<button type=\"submit\">Ajouter</button></form>";
}
