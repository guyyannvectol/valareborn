[CCode (cname = "vr_view")]
public unowned string counter_view () {
    return "<button type=\"button\" data-vr-event=\"1\">Incrémenter</button> "
        + "<output data-vr-state>{{state}}</output>";
}

[CCode (cname = "vr_dispatch")]
public int counter_dispatch (int state, int event_id) {
    if (event_id == 1 && state < 2147483647)
        return state + 1;
    return state;
}
