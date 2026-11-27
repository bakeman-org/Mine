static WPEModifiers input_modifiers(uint32_t flags) {
    return (flags & MINE_WEB_SHIFT ? WPE_MODIFIER_KEYBOARD_SHIFT : 0) |
        (flags & MINE_WEB_CONTROL ? WPE_MODIFIER_KEYBOARD_CONTROL : 0) |
        (flags & MINE_WEB_OPTION ? WPE_MODIFIER_KEYBOARD_ALT : 0) |
        (flags & MINE_WEB_COMMAND ? WPE_MODIFIER_KEYBOARD_META : 0) |
        (flags & MINE_WEB_CAPS_LOCK ? WPE_MODIFIER_KEYBOARD_CAPS_LOCK : 0);
}
static void input_focus(Session *session,gboolean focused) {
    if(session->focused==focused)return;
    WPEView *view=webkit_web_view_get_wpe_view(session->view);
    if(focused)wpe_view_focus_in(view);else wpe_view_focus_out(view);
    session->focused=focused;if(!focused)session->buttons=0;
}
static uint32_t input_time(uint32_t time){return time?time:(uint32_t)(g_get_monotonic_time()/1000);}
static gboolean pointer_input(Session *session,const char *bytes,uint32_t length) {
    struct mine_web_pointer_event value;if(length!=sizeof(value))return FALSE;memcpy(&value,bytes,sizeof(value));
    if(!isfinite(value.x)||!isfinite(value.y)||value.action>MINE_WEB_POINTER_LEAVE||value.button>4||value.reserved)return FALSE;
    WPEView *view=webkit_web_view_get_wpe_view(session->view);
    WPEEventType type=value.action==MINE_WEB_POINTER_DOWN?WPE_EVENT_POINTER_DOWN:
        value.action==MINE_WEB_POINTER_UP?WPE_EVENT_POINTER_UP:value.action==MINE_WEB_POINTER_ENTER?WPE_EVENT_POINTER_ENTER:
        value.action==MINE_WEB_POINTER_LEAVE?WPE_EVENT_POINTER_LEAVE:WPE_EVENT_POINTER_MOVE;
    WPEModifiers state=input_modifiers(value.modifiers)|session->buttons;WPEEvent *event;
    if(type==WPE_EVENT_POINTER_DOWN||type==WPE_EVENT_POINTER_UP) {
        if(type==WPE_EVENT_POINTER_DOWN)input_focus(session,TRUE);
        unsigned button=value.button==0?1:value.button==1?3:value.button==2?2:value.button+1;
        unsigned mask=WPE_MODIFIER_POINTER_BUTTON1<<(button-1);
        if(type==WPE_EVENT_POINTER_DOWN){session->buttons|=mask;state|=mask;}
        else{session->buttons&=~mask;state&=~mask;}
        event=wpe_event_pointer_button_new(type,view,WPE_INPUT_SOURCE_MOUSE,input_time(value.time_ms),state,
            button,value.x,value.y,type==WPE_EVENT_POINTER_DOWN?value.click_count:0);
    }else event=wpe_event_pointer_move_new(type,view,WPE_INPUT_SOURCE_MOUSE,input_time(value.time_ms),state,value.x,value.y,session->pointer_valid?value.x-session->pointer_x:0,session->pointer_valid?value.y-session->pointer_y:0);
    session->pointer_x=value.x;session->pointer_y=value.y;session->pointer_valid=type!=WPE_EVENT_POINTER_LEAVE;
    if(!event)return FALSE;
    wpe_view_event(view,event);wpe_event_unref(event);
    if(type==WPE_EVENT_POINTER_UP&&value.button==0)synchronize_input(session,1);
    return TRUE;
}
static guint key_value(uint32_t code, const char *text, uint32_t length) {
    switch (code) {
    case 36: return XKB_KEY_Return; case 48: return XKB_KEY_Tab;
    case 51: return XKB_KEY_BackSpace; case 53: return XKB_KEY_Escape;
    case 76: return XKB_KEY_KP_Enter; case 114: return XKB_KEY_Insert;
    case 115: return XKB_KEY_Home; case 116: return XKB_KEY_Page_Up;
    case 117: return XKB_KEY_Delete; case 119: return XKB_KEY_End;
    case 121: return XKB_KEY_Page_Down; case 123: return XKB_KEY_Left;
    case 124: return XKB_KEY_Right; case 125: return XKB_KEY_Down; case 126: return XKB_KEY_Up;
    case 122: return XKB_KEY_F1; case 120: return XKB_KEY_F2; case 99: return XKB_KEY_F3;
    case 118: return XKB_KEY_F4; case 96: return XKB_KEY_F5; case 97: return XKB_KEY_F6;
    case 98: return XKB_KEY_F7; case 100: return XKB_KEY_F8; case 101: return XKB_KEY_F9;
    case 109: return XKB_KEY_F10; case 103: return XKB_KEY_F11; case 111: return XKB_KEY_F12;
    case 54: return XKB_KEY_Meta_R; case 55: return XKB_KEY_Meta_L;
    case 56: return XKB_KEY_Shift_L; case 60: return XKB_KEY_Shift_R;
    case 57: return XKB_KEY_Caps_Lock; case 58: return XKB_KEY_Alt_L; case 61: return XKB_KEY_Alt_R;
    case 59: return XKB_KEY_Control_L; case 62: return XKB_KEY_Control_R;
    default: return length ? xkb_utf32_to_keysym(g_utf8_get_char(text)) : XKB_KEY_VoidSymbol;
    }
}

static gboolean key_input(Session *session,const char *bytes,uint32_t length) {
    struct mine_web_key_event value;if(length<sizeof(value))return FALSE;memcpy(&value,bytes,sizeof(value));
    const char *text=bytes+sizeof(value);if(value.pressed>1||value.text_length!=length-sizeof(value)||!g_utf8_validate(text,value.text_length,NULL))return FALSE;
    guint keyval=key_value(value.key_code,text,value.text_length);if(keyval==XKB_KEY_VoidSymbol)return TRUE;
    input_focus(session,TRUE);WPEView *view=webkit_web_view_get_wpe_view(session->view);
    WPEKeymap *keymap=wpe_display_get_keymap(wpe_view_get_display(view));WPEKeymapEntry *entries=NULL;guint count=0,keycode=0;
    if(keymap&&wpe_keymap_get_entries_for_keyval(keymap,keyval,&entries,&count)&&count)keycode=entries[0].keycode;g_free(entries);
    WPEEvent *event=wpe_event_keyboard_new(value.pressed?WPE_EVENT_KEYBOARD_KEY_DOWN:WPE_EVENT_KEYBOARD_KEY_UP,
        view,WPE_INPUT_SOURCE_KEYBOARD,input_time(value.time_ms),input_modifiers(value.modifiers),keycode,keyval);
    if(!event)return FALSE;wpe_event_set_user_data(event,g_strndup(text,value.text_length),g_free);wpe_view_event(view,event);wpe_event_unref(event);
    if(!value.pressed&&value.key_code==48)synchronize_input(session,2);return TRUE;
}
static gboolean scroll_input(Session *session,const char *bytes,uint32_t length) {
    struct mine_web_scroll_event value;if(length!=sizeof(value))return FALSE;memcpy(&value,bytes,sizeof(value));
    if(!isfinite(value.x)||!isfinite(value.y)||!isfinite(value.delta_x)||!isfinite(value.delta_y))return FALSE;
    WPEView *view=webkit_web_view_get_wpe_view(session->view);
    // WPE's platform factory scales precise mouse/touchpad units by 2.5;
    // NSEvent already supplies pixels. Its native sign matches NSEvent.
    double divisor=value.precise?2.5:1;
    WPEEvent *event=wpe_event_scroll_new(view,value.precise?WPE_INPUT_SOURCE_TOUCHPAD:WPE_INPUT_SOURCE_MOUSE,
        input_time(value.time_ms),input_modifiers(value.modifiers)|session->buttons,value.delta_x/divisor,value.delta_y/divisor,
        value.precise!=0,value.stopped!=0,value.x,value.y);
    if(!event)return FALSE;wpe_view_event(view,event);wpe_event_unref(event);return TRUE;
}
