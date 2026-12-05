// SPDX-License-Identifier: MIT -- X11 desktop backend.
#include "backend.hpp"
#include "x11.hpp"
#include "window_gl.hpp"
#include "screen_window.hpp"
#include "../../sdk/include/mine/window_abi.h"
#include "../../sdk/include/mine/display_abi.h"
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/cursorfont.h>
#include <X11/extensions/Xrandr.h>
#include <algorithm>
#include <array>
#include <bitset>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <deque>
#include <linux/input-event-codes.h>
#include <map>
#include <memory>
#include <mutex>
#include <poll.h>
#include <unordered_map>
#include <vector>

namespace mine {
namespace {
struct Window {
    int64_t number = 0;
    ::Window xid = 0;
    int64_t parent = 0;
    int x = 0, y = 0, width = 0, height = 0, scale = 1;
    bool closing = false, fullscreen = false, maximized = false, ignoresMouse = false;
    bool popup = false, configurePending = false, grabRequested = false;
    bool child = false, seenConfigure = false, redrawRequested = false;
    int32_t minWidth = 0, minHeight = 0, maxWidth = 0, maxHeight = 0;
    uint64_t lastSerial = 0;
    // The server may drop a window's contents at any time, and the guest is
    // never asked to repaint, so the frame it last submitted is kept here.
    std::vector<uint32_t> frame;
    int32_t frameWidth = 0, frameHeight = 0;
};

struct State {
    std::mutex mutex;
    ::Display *display = nullptr;
    int screen = 0;
    ::Window root = 0;
    Atom deleteWindow = 0, state = 0, stateFullscreen = 0, stateMaxV = 0, stateMaxH = 0;
    std::map<int64_t, std::unique_ptr<Window>> windows;
    std::deque<mine_window_event> events;
    std::bitset<256> virtualKeys;
    std::map<KeyCode, unsigned> keyMap;
    uint32_t modifiers = 0;
    double x = 0, y = 0, dx = 0, dy = 0;
    int64_t pointerWindow = 0, keyboardWindow = 0;
    int64_t grabWindow = 0;
    unsigned lastButton = 0;
    std::vector<uint8_t> activationToken;
    struct Drawable {
        int64_t parent = 0;
        bool borrowed = false;
    };
    std::unordered_map<::Window, Drawable> drawables;
};

State state;

double host_time() {
    timespec ts{};
    clock_gettime(CLOCK_MONOTONIC_RAW, &ts);
    return double(ts.tv_sec) * 1e9 + double(ts.tv_nsec);
}

bool connect() {
    if (state.display)
        return true;
    state.display = XOpenDisplay(nullptr);
    if (!state.display)
        return false;
    state.screen = DefaultScreen(state.display);
    state.root = RootWindow(state.display, state.screen);
    state.deleteWindow = XInternAtom(state.display, "WM_DELETE_WINDOW", False);
    state.state = XInternAtom(state.display, "_NET_WM_STATE", False);
    state.stateFullscreen = XInternAtom(state.display, "_NET_WM_STATE_FULLSCREEN", False);
    state.stateMaxV = XInternAtom(state.display, "_NET_WM_STATE_MAXIMIZED_VERT", False);
    state.stateMaxH = XInternAtom(state.display, "_NET_WM_STATE_MAXIMIZED_HORZ", False);
    return true;
}

Window *find(int64_t number) {
    auto it = state.windows.find(number);
    return it == state.windows.end() ? nullptr : it->second.get();
}

Window *findXid(::Window xid) {
    for (auto &[number, window] : state.windows)
        if (window->xid == xid)
            return window.get();
    return nullptr;
}

void weaveState(Window &window, Atom atom, bool enabled) {
    XEvent event{};
    event.type = ClientMessage;
    event.xclient.window = window.xid;
    event.xclient.message_type = state.state;
    event.xclient.format = 32;
    event.xclient.data.l[0] = enabled ? 1 : 0;
    event.xclient.data.l[1] = long(atom);
    event.xclient.data.l[2] = 0;
    event.xclient.data.l[3] = 0;
    event.xclient.data.l[4] = 0;
    XSendEvent(state.display, state.root, False,
               SubstructureRedirectMask | SubstructureNotifyMask, &event);
    XFlush(state.display);
}

void queue(Window *window, uint32_t kind) {
    if (!window)
        return;
    mine_window_event event{};
    event.window = window->number;
    event.kind = kind;
    event.modifiers = state.modifiers;
    event.x = state.x;
    event.y = state.y;
    event.time = host_time();
    state.events.push_back(event);
}

unsigned virtualKey(unsigned code) {
    static constexpr uint16_t codes[] = {
        0xffff, 53, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24, 51, 48, 12,
        13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 36, 59, 0, 1, 2, 3,
        5, 4, 38, 40, 37, 41, 39, 50, 56, 42, 6, 7, 8, 9, 11, 45, 46,
        43, 47, 44, 60, 67, 58, 49, 57, 122, 120, 99, 118, 96, 97, 98, 100, 101,
        109, 71, 107, 89, 91, 92, 78, 86, 87, 88, 69, 83, 84, 85, 82, 65};
    if (code < std::size(codes))
        return codes[code];
    switch (code) {
    case KEY_102ND: return 10;
    case KEY_LEFTMETA: return 55;
    case KEY_RIGHTMETA: return 55;
    default: return 0xffff;
    }
}

uint32_t modifierMask(unsigned stateBits) {
    uint32_t result = 0;
    if (stateBits & (ShiftMask | LockMask)) result |= 1u << 17;
    if (stateBits & ControlMask) result |= 1u << 18;
    if (stateBits & Mod1Mask) result |= 1u << 19;
    if (stateBits & Mod4Mask) result |= 1u << 20;
    return result;
}

void keyEvent(XKeyEvent &event, bool pressed) {
    auto *window = findXid(event.window);
    unsigned code = event.keycode > 8 ? event.keycode - 8 : 0;
    auto key = virtualKey(code);
    state.keyMap[event.keycode] = key;
    if (key < state.virtualKeys.size())
        state.virtualKeys.set(key, pressed);
    uint32_t modifiers = modifierMask(event.state);
    mine_window_event converted{};
    converted.window = window ? window->number : state.keyboardWindow;
    converted.kind = MINE_WIN_KEY;
    converted.code = key;
    converted.pressed = pressed;
    converted.modifiers = modifiers;
    converted.time = host_time();
    if (pressed) {
        char text[64]{};
        KeySym symbol = 0;
        XLookupString(&event, text, sizeof(text) - 1, &symbol, nullptr);
        std::snprintf(converted.characters, sizeof(converted.characters), "%s", text);
        std::snprintf(converted.plain, sizeof(converted.plain), "%s", text);
    }
    bool modifier = code == KEY_LEFTSHIFT || code == KEY_RIGHTSHIFT || code == KEY_LEFTCTRL ||
                    code == KEY_RIGHTCTRL || code == KEY_CAPSLOCK || code == KEY_LEFTALT ||
                    code == KEY_RIGHTALT || code == KEY_LEFTMETA || code == KEY_RIGHTMETA;
    if (modifier) {
        state.modifiers = modifiers;
        converted.kind = MINE_WIN_MODIFIERS;
    }
    state.events.push_back(converted);
}

bool windowOrigin(::Window xid, int &x, int &y) {
    ::Window child = 0;
    return XTranslateCoordinates(state.display, xid, state.root, 0, 0, &x, &y, &child) != 0;
}

void retargetPopups(const Window &owner) {
    int originX = 0, originY = 0;
    if (!windowOrigin(owner.xid, originX, originY))
        return;
    for (auto &[number, popup] : state.windows)
        if (popup->popup && popup->parent == owner.number)
            XMoveWindow(state.display, popup->xid, originX + popup->x, originY + popup->y);
    XFlush(state.display);
}

void grabPointer(Window &window) {
    if (state.grabWindow)
        return;
    if (XGrabPointer(state.display, window.xid, True,
                     ButtonPressMask | ButtonReleaseMask | PointerMotionMask | EnterWindowMask |
                         LeaveWindowMask,
                     GrabModeAsync, GrabModeAsync, None, None, CurrentTime) == GrabSuccess)
        state.grabWindow = window.number;
}

void monitorBounds(int x, int y, int &originX, int &originY, int &width, int &height) {
    originX = 0;
    originY = 0;
    width = DisplayWidth(state.display, state.screen);
    height = DisplayHeight(state.display, state.screen);
    int count = 0;
    XRRMonitorInfo *monitors = XRRGetMonitors(state.display, state.root, False, &count);
    for (int i = 0; monitors && i < count; ++i)
        if (x >= monitors[i].x && y >= monitors[i].y && x < monitors[i].x + monitors[i].width &&
            y < monitors[i].y + monitors[i].height) {
            originX = monitors[i].x;
            originY = monitors[i].y;
            width = monitors[i].width;
            height = monitors[i].height;
            break;
        }
    if (monitors)
        XRRFreeMonitors(monitors);
}

void uploadImage(::Window xid, int32_t width, int32_t height, const uint32_t *pixels) {
    XImage *image = XCreateImage(state.display, DefaultVisual(state.display, state.screen),
                                 unsigned(DefaultDepth(state.display, state.screen)), ZPixmap, 0,
                                 const_cast<char *>(reinterpret_cast<const char *>(pixels)),
                                 unsigned(width), unsigned(height), 32, 0);
    if (!image)
        return;
    image->byte_order = LSBFirst;
    image->bitmap_bit_order = LSBFirst;
    XPutImage(state.display, xid, DefaultGC(state.display, state.screen), image, 0, 0, 0, 0,
              unsigned(width), unsigned(height));
    image->data = nullptr;
    XDestroyImage(image);
}

// Damage is repainted from the retained frame. Windows drawn straight into
// their GPU surface never submit one, so for those the guest is asked to draw.
void repaintFrame(Window &window) {
    if (!window.frame.empty() && window.frameWidth > 0 && window.frameHeight > 0) {
        uploadImage(window.xid, window.frameWidth, window.frameHeight, window.frame.data());
        XFlush(state.display);
        return;
    }
    if (window.redrawRequested)
        return;
    window.redrawRequested = true;
    queue(&window, MINE_WIN_REDRAW);
}

void process(XEvent &event) {
    switch (event.type) {
    case ConfigureNotify: {
        auto *window = findXid(event.xconfigure.window);
        if (!window)
            return;
        int x = event.xconfigure.x, y = event.xconfigure.y;
        if (window->popup) {
            int originX = 0, originY = 0;
            auto *owner = find(window->parent);
            if (!owner || !windowOrigin(owner->xid, originX, originY))
                return;
            x -= originX;
            y -= originY;
            if (!window->configurePending && x == window->x && y == window->y &&
                event.xconfigure.width == window->width &&
                event.xconfigure.height == window->height) {
                retargetPopups(*window);
                return;
            }
        }
        // Size changes are what the guest reacts to; position-only
        // reconfigures (a WM dragging a floated frame around) used to trigger
        // a full relayout and repaint per step, flickering badly.
        const bool sizeChanged = !window->seenConfigure ||
                                 event.xconfigure.width != window->width ||
                                 event.xconfigure.height != window->height;
        window->seenConfigure = true;
        window->x = x;
        window->y = y;
        window->width = event.xconfigure.width;
        window->height = event.xconfigure.height;
        window->configurePending = false;
        retargetPopups(*window);
        if (!sizeChanged)
            break;
        mine_window_event converted{};
        converted.window = window->number;
        converted.kind = MINE_WIN_RESIZE;
        converted.width = window->width;
        converted.height = window->height;
        if (window->popup) {
            converted.flags = MINE_WINDOW_FLAG_POPUP;
            converted.x = x;
            converted.y = y;
        }
        converted.time = host_time();
        state.events.push_back(converted);
        break;
    }
    case ClientMessage:
        if (event.xclient.data.l[0] == long(state.deleteWindow))
            if (auto *window = findXid(event.xclient.window))
                queue(window, MINE_WIN_CLOSE);
        break;
    case Expose:
        // Only the last event of a burst describes the damage that survives,
        // repainting every one of them would upload the same frame repeatedly.
        if (event.xexpose.count == 0)
            if (auto *window = findXid(event.xexpose.window))
                repaintFrame(*window);
        break;
    case DestroyNotify:
        break;
    case MapNotify:
        if (auto *window = findXid(event.xmap.window))
            if (window->popup && window->grabRequested) {
                window->grabRequested = false;
                grabPointer(*window);
            }
        break;
    case FocusIn:
    case FocusOut: {
        auto *window = findXid(event.xfocus.window);
        bool focused = event.type == FocusIn && window;
        state.keyboardWindow = focused ? window->number : 0;
        if (window) {
            queue(window, MINE_WIN_FOCUS);
            state.events.back().pressed = focused;
        }
        break;
    }
    case EnterNotify:
        if (auto *window = findXid(event.xcrossing.window)) {
            state.pointerWindow = window->number;
            state.x = event.xcrossing.x;
            state.y = event.xcrossing.y;
            queue(window, MINE_WIN_ENTER);
        }
        break;
    case LeaveNotify:
        if (auto *window = findXid(event.xcrossing.window)) {
            queue(window, MINE_WIN_LEAVE);
            state.pointerWindow = 0;
        }
        break;
    case MotionNotify: {
        auto *window = findXid(event.xmotion.window);
        if (!window)
            return;
        double nx = event.xmotion.x, ny = event.xmotion.y;
        state.dx += nx - state.x;
        state.dy += ny - state.y;
        state.x = nx;
        state.y = ny;
        mine_window_event converted{};
        converted.window = window->number;
        converted.kind = MINE_WIN_MOTION;
        converted.x = nx;
        converted.y = ny;
        converted.dx = state.dx;
        converted.dy = state.dy;
        converted.time = host_time();
        state.events.push_back(converted);
        state.dx = state.dy = 0;
        break;
    }
    case ButtonPress:
    case ButtonRelease: {
        auto *window = findXid(event.xbutton.window);
        if (!window)
            return;
        state.x = event.xbutton.x;
        state.y = event.xbutton.y;
        // Embedded children never receive WM keyboard focus; adopting focus on
        // click is what lets text fields inside them receive keys.
        if (event.type == ButtonPress && window->child) {
            XSetInputFocus(state.display, window->xid, RevertToParent, CurrentTime);
            XFlush(state.display);
        }
        if (event.xbutton.button == 4 || event.xbutton.button == 5) {
            mine_window_event converted{};
            converted.window = window->number;
            converted.kind = MINE_WIN_SCROLL;
            converted.dy = event.xbutton.button == 4 ? 1 : -1;
            converted.time = host_time();
            state.events.push_back(converted);
            break;
        }
        state.lastButton = event.xbutton.button;
        mine_window_event converted{};
        converted.window = window->number;
        converted.kind = MINE_WIN_BUTTON;
        converted.code = event.xbutton.button == Button1 ? 0
                         : event.xbutton.button == Button3 ? 1
                                                           : 2;
        converted.pressed = event.type == ButtonPress;
        converted.x = state.x;
        converted.y = state.y;
        converted.time = host_time();
        state.events.push_back(converted);
        if (converted.pressed)
            window->lastSerial++;
        break;
    }
    case KeyPress:
        keyEvent(event.xkey, true);
        break;
    case KeyRelease:
        keyEvent(event.xkey, false);
        break;
    default:
        break;
    }
}

int readEvents() {
    std::lock_guard guard(state.mutex);
    if (!connect())
        return -1;
    for (auto &entry : state.windows)
        entry.second->redrawRequested = false;
    while (XPending(state.display)) {
        XEvent event;
        XNextEvent(state.display, &event);
        process(event);
    }
    return 0;
}

int openWindow(int64_t number, int32_t width, int32_t height, const char *title) {
    if (width <= 0 || height <= 0 || number <= 0)
        return -1;
    std::lock_guard guard(state.mutex);
    if (!connect())
        return -1;
    if (auto *existing = find(number)) {
        XResizeWindow(state.display, existing->xid, width, height);
        return 0;
    }
    auto window = std::make_unique<Window>();
    window->number = number;
    window->width = width;
    window->height = height;
    window->xid = XCreateSimpleWindow(state.display, state.root, 0, 0, width, height, 0,
                                      BlackPixel(state.display, state.screen),
                                      BlackPixel(state.display, state.screen));
    if (!window->xid)
        return -1;
    XSelectInput(state.display, window->xid,
                 StructureNotifyMask | ExposureMask | KeyPressMask | KeyReleaseMask |
                     ButtonPressMask | ButtonReleaseMask | PointerMotionMask |
                     EnterWindowMask | LeaveWindowMask | FocusChangeMask);
    XSetWMProtocols(state.display, window->xid, &state.deleteWindow, 1);
    XStoreName(state.display, window->xid, title ? title : "Mine");
    XMapWindow(state.display, window->xid);
    XFlush(state.display);
    state.windows.emplace(number, std::move(window));
    return 0;
}

void closeWindowLocked(int64_t number) {
    std::vector<int64_t> popups;
    for (auto &[child, window] : state.windows)
        if (window->parent == number && (window->popup || window->child))
            popups.push_back(child);
    for (int64_t popup : popups)
        closeWindowLocked(popup);
    auto it = state.windows.find(number);
    if (it == state.windows.end())
        return;
    if (state.grabWindow == number) {
        if (state.display)
            XUngrabPointer(state.display, CurrentTime);
        state.grabWindow = 0;
    }
    it->second->closing = true;
    if (it->second->xid && state.display)
        XDestroyWindow(state.display, it->second->xid);
    state.windows.erase(it);
    std::erase_if(state.drawables, [number](const auto &entry) {
        return entry.second.parent == number;
    });
    std::erase_if(state.events, [number](const mine_window_event &event) {
        return event.window == number;
    });
}

void closeWindow(int64_t number) {
    std::lock_guard guard(state.mutex);
    closeWindowLocked(number);
}

// Ordinary children and sheets are real subwindows of their parent, the X11
// counterpart of a wl_subsurface: they move with the parent, are never managed
// by the WM and always composite above the parent's own contents.
int openChildWindow(int64_t number, int64_t parent, int x, int y, int32_t width, int32_t height) {
    if (number <= 0 || parent <= 0 || number == parent || width <= 0 || height <= 0)
        return -1;
    std::lock_guard guard(state.mutex);
    if (!connect())
        return -1;
    auto *owner = find(parent);
    if (!owner || owner->closing || !owner->xid || find(number))
        return -1;
    auto window = std::make_unique<Window>();
    window->number = number;
    window->parent = parent;
    window->child = true;
    window->x = x;
    window->y = y;
    window->width = width;
    window->height = height;
    XSetWindowAttributes attributes{};
    attributes.background_pixel = BlackPixel(state.display, state.screen);
    attributes.event_mask = StructureNotifyMask | ExposureMask | KeyPressMask | KeyReleaseMask |
                            ButtonPressMask | ButtonReleaseMask | PointerMotionMask |
                            EnterWindowMask | LeaveWindowMask | FocusChangeMask;
    window->xid = XCreateWindow(state.display, owner->xid, x, y, unsigned(width), unsigned(height),
                                0, CopyFromParent, InputOutput, CopyFromParent,
                                CWBackPixel | CWEventMask, &attributes);
    if (!window->xid)
        return -1;
    Window *created = window.get();
    state.windows.emplace(number, std::move(window));
    XMapWindow(state.display, created->xid);
    XFlush(state.display);
    return 0;
}

int placeChildWindow(int64_t number, int64_t parent, int x, int y, int64_t relative, bool above) {
    std::lock_guard guard(state.mutex);
    if (!connect())
        return -1;
    auto *window = find(number);
    if (!window || !window->xid)
        return -1;
    window->x = x;
    window->y = y;
    ::Window newXid = 0;
    if (parent > 0)
        if (auto *owner = find(parent); owner && owner->xid)
            newXid = owner->xid;
    if (newXid && (!window->child || window->parent != parent)) {
        // Role switch: adopt the window into its new parent (or out of one).
        XReparentWindow(state.display, window->xid, newXid, x, y);
        XMapWindow(state.display, window->xid);
        window->child = true;
    } else if (!newXid && window->child) {
        XReparentWindow(state.display, window->xid, state.root, 0, 0);
        XMapWindow(state.display, window->xid);
        window->child = false;
    } else {
        XMoveWindow(state.display, window->xid, x, y);
    }
    window->parent = parent;
    if (relative > 0)
        if (auto *sibling = find(relative); sibling && sibling->xid && sibling->xid != window->xid) {
            XWindowChanges changes{};
            changes.sibling = sibling->xid;
            changes.stack_mode = above ? Above : Below;
            XConfigureWindow(state.display, window->xid, CWSibling | CWStackMode, &changes);
            XFlush(state.display);
            return 0;
        }
    if (above)
        XRaiseWindow(state.display, window->xid);
    XFlush(state.display);
    return 0;
}

int openPopupWindow(int64_t number, int64_t parent, const mine_window_popup_options *options) {
    if (!options || number <= 0 || parent <= 0 || number == parent || options->width <= 0 ||
        options->height <= 0 || options->anchor_width <= 0 || options->anchor_height <= 0 ||
        options->anchor > MINE_POPUP_BOTTOM_RIGHT || options->gravity > MINE_POPUP_BOTTOM_RIGHT)
        return -1;
    std::lock_guard guard(state.mutex);
    if (!connect())
        return -1;
    auto *owner = find(parent);
    if (!owner || owner->closing || !owner->xid || find(number))
        return -1;
    int originX = 0, originY = 0;
    if (!windowOrigin(owner->xid, originX, originY))
        return -1;
    const int width = options->width, height = options->height;
    const int ownerWidth = std::max(owner->width, 1), ownerHeight = std::max(owner->height, 1);
    const int anchorWidth = std::clamp<int>(options->anchor_width, 1, ownerWidth);
    const int anchorHeight = std::clamp<int>(options->anchor_height, 1, ownerHeight);
    const int anchorX = std::clamp<int>(options->anchor_x, 0, ownerWidth - anchorWidth);
    const int anchorY = std::clamp<int>(options->anchor_y, 0, ownerHeight - anchorHeight);
    auto edgeX = [](uint32_t edge, int left, int span) {
        if (edge == MINE_POPUP_LEFT || edge == MINE_POPUP_TOP_LEFT || edge == MINE_POPUP_BOTTOM_LEFT)
            return left;
        if (edge == MINE_POPUP_RIGHT || edge == MINE_POPUP_TOP_RIGHT ||
            edge == MINE_POPUP_BOTTOM_RIGHT)
            return left + span;
        return left + span / 2;
    };
    auto edgeY = [](uint32_t edge, int top, int span) {
        if (edge == MINE_POPUP_TOP || edge == MINE_POPUP_TOP_LEFT || edge == MINE_POPUP_TOP_RIGHT)
            return top;
        if (edge == MINE_POPUP_BOTTOM || edge == MINE_POPUP_BOTTOM_LEFT ||
            edge == MINE_POPUP_BOTTOM_RIGHT)
            return top + span;
        return top + span / 2;
    };
    auto placeX = [](uint32_t gravity, int point, int span) {
        if (gravity == MINE_POPUP_RIGHT || gravity == MINE_POPUP_TOP_RIGHT ||
            gravity == MINE_POPUP_BOTTOM_RIGHT)
            return point;
        if (gravity == MINE_POPUP_LEFT || gravity == MINE_POPUP_TOP_LEFT ||
            gravity == MINE_POPUP_BOTTOM_LEFT)
            return point - span;
        return point - span / 2;
    };
    auto placeY = [](uint32_t gravity, int point, int span) {
        if (gravity == MINE_POPUP_BOTTOM || gravity == MINE_POPUP_BOTTOM_LEFT ||
            gravity == MINE_POPUP_BOTTOM_RIGHT)
            return point;
        if (gravity == MINE_POPUP_TOP || gravity == MINE_POPUP_TOP_LEFT ||
            gravity == MINE_POPUP_TOP_RIGHT)
            return point - span;
        return point - span / 2;
    };
    const int anchorPointX = edgeX(options->anchor, anchorX + originX, anchorWidth) + options->offset_x;
    const int anchorPointY = edgeY(options->anchor, anchorY + originY, anchorHeight) + options->offset_y;
    int x = placeX(options->gravity, anchorPointX, width);
    int y = placeY(options->gravity, anchorPointY, height);
    int screenX = 0, screenY = 0, screenWidth = 0, screenHeight = 0;
    monitorBounds(anchorPointX, anchorPointY, screenX, screenY, screenWidth, screenHeight);
    if (x + width > screenX + screenWidth && (options->constraint_adjustment & MINE_POPUP_FLIP_X))
        x = 2 * anchorPointX - x - width;
    if (y + height > screenY + screenHeight && (options->constraint_adjustment & MINE_POPUP_FLIP_Y))
        y = 2 * anchorPointY - y - height;
    x = std::clamp(x, screenX, std::max(screenX, screenX + screenWidth - width));
    y = std::clamp(y, screenY, std::max(screenY, screenY + screenHeight - height));
    auto window = std::make_unique<Window>();
    window->number = number;
    window->parent = parent;
    window->popup = true;
    window->configurePending = true;
    window->grabRequested = (options->flags & MINE_POPUP_GRAB) != 0;
    window->width = width;
    window->height = height;
    window->x = x - originX;
    window->y = y - originY;
    XSetWindowAttributes attributes{};
    attributes.override_redirect = True;
    attributes.background_pixel = BlackPixel(state.display, state.screen);
    attributes.border_pixel = 0;
    attributes.event_mask = StructureNotifyMask | ExposureMask | KeyPressMask | KeyReleaseMask |
                            ButtonPressMask | ButtonReleaseMask | PointerMotionMask |
                            EnterWindowMask | LeaveWindowMask;
    window->xid = XCreateWindow(state.display, state.root, x, y, unsigned(width), unsigned(height), 0,
                                CopyFromParent, InputOutput, CopyFromParent,
                                CWOverrideRedirect | CWBackPixel | CWBorderPixel | CWEventMask,
                                &attributes);
    if (!window->xid)
        return -1;
    Window *created = window.get();
    state.windows.emplace(number, std::move(window));
    XMapRaised(state.display, created->xid);
    XFlush(state.display);
    return 0;
}

int present(int64_t number, int32_t width, int32_t height, const uint32_t *pixels) {
    if (width <= 0 || height <= 0 || !pixels || width > 32767 || height > 32767)
        return -1;
    std::lock_guard guard(state.mutex);
    auto *window = find(number);
    if (!window || !connect())
        return -1;
    uploadImage(window->xid, width, height, pixels);
    window->frameWidth = width;
    window->frameHeight = height;
    window->frame.assign(pixels, pixels + size_t(width) * size_t(height));
    XFlush(state.display);
    return 0;
}

uint32_t firstOutput() {
    if (!connect())
        return 1;
    int count = 0;
    XRRMonitorInfo *monitors = XRRGetMonitors(state.display, state.root, False, &count);
    uint32_t result = count > 0 ? 1 : 0;
    if (monitors)
        XRRFreeMonitors(monitors);
    return result;
}
} // namespace

uintptr_t x11_window_symbol(const std::string &name) {
#define ENTRY(symbol, fn)                                                                          \
    if (name == "_mine_host_window_" #symbol)                                                      \
        return reinterpret_cast<uintptr_t>(fn)
    ENTRY(keyboard_snapshot, +[](int32_t, void *, size_t) -> size_t { return 0; });
    ENTRY(open, +[](int64_t n, int32_t w, int32_t h, const char *t) { return openWindow(n, w, h, t); });
    ENTRY(popup_open, +[](int64_t n, int64_t parent, const mine_window_popup_options *o) {
        return openPopupWindow(n, parent, o);
    });
    ENTRY(child_open, +[](int64_t n, int64_t p, int32_t x, int32_t y, int32_t w, int32_t h, int) {
        return openChildWindow(n, p, x, y, w, h);
    });
    ENTRY(child_place, +[](int64_t n, int64_t p, int32_t x, int32_t y, int64_t r, int o) {
        return placeChildWindow(n, p, x, y, r, o != 0);
    });
    ENTRY(sheet_open, +[](int64_t n, int64_t p, int32_t x, int32_t y, int32_t w, int32_t h) {
        return openChildWindow(n, p, x, y, w, h);
    });
    ENTRY(sheet_place, +[](int64_t n, int64_t p, int32_t x, int32_t y) {
        return placeChildWindow(n, p, x, y, 0, true);
    });
    ENTRY(sheet_size_matches, +[](int64_t n, int32_t w, int32_t h) {
        auto *window = find(n);
        return window && window->width == w && window->height == h ? 1 : 0;
    });
    ENTRY(close, +[](int64_t n) { closeWindow(n); });
    ENTRY(cursor, +[](const char *, int hidden) {
        if (!connect()) return;
        std::lock_guard guard(state.mutex);
        Cursor cursor = hidden ? None : XCreateFontCursor(state.display, XC_left_ptr);
        XDefineCursor(state.display, state.root, cursor);
        for (auto &[number, window] : state.windows)
            XDefineCursor(state.display, window->xid, cursor);
        XFlush(state.display);
    });
    ENTRY(cursor_image, +[](int32_t, int32_t, int32_t, int32_t, int32_t, const uint32_t *, int) {
        return -1;
    });
    ENTRY(pointer_associate, +[](int connected) { (void)connected; return 0; });
    ENTRY(pointer_focused_window, +[]() { return state.pointerWindow; });
    ENTRY(pointer_warp, +[](int64_t n, double x, double y) {
        if (!connect()) return -1;
        auto *window = find(n);
        if (!window) return -1;
        XWarpPointer(state.display, None, window->xid, 0, 0, 0, 0, int(x), int(y));
        XFlush(state.display);
        return 0;
    });
    ENTRY(pointer_delta, +[](double *dx, double *dy) {
        if (dx) *dx = state.dx;
        if (dy) *dy = state.dy;
    });
    ENTRY(key_is_pressed, +[](uint32_t code) {
        return code < state.virtualKeys.size() && state.virtualKeys.test(code) ? 1 : 0;
    });
    ENTRY(haptic_feedback, +[](uint32_t) { return -95; });
    ENTRY(output, +[](int64_t) { return firstOutput(); });
    ENTRY(backing_scale, +[](int64_t n) {
        auto *window = find(n);
        return window ? window->scale : 1;
    });
    ENTRY(fullscreen_state, +[](int64_t n) {
        auto *window = find(n);
        return window && window->fullscreen ? 1 : 0;
    });
    ENTRY(on_active_space, +[](int64_t n) { return find(n) ? 1 : -1; });
    ENTRY(begin_move, +[](int64_t, uint32_t) { return 0; });
    ENTRY(set_fullscreen, +[](int64_t n, int enabled) {
        if (!connect()) return -1;
        auto *window = find(n);
        if (!window || window->child) return window ? 0 : -1;
        window->fullscreen = enabled != 0;
        weaveState(*window, state.stateFullscreen, window->fullscreen);
        return 0;
    });
    ENTRY(minimize, +[](int64_t n) {
        if (!connect()) return -1;
        auto *window = find(n);
        if (!window || window->child) return window ? 0 : -1;
        return XIconifyWindow(state.display, window->xid, state.screen) ? 0 : -1;
    });
    ENTRY(set_maximized, +[](int64_t n, int enabled) {
        if (!connect()) return -1;
        auto *window = find(n);
        if (!window || window->child) return window ? 0 : -1;
        window->maximized = enabled != 0;
        weaveState(*window, state.stateMaxV, window->maximized);
        weaveState(*window, state.stateMaxH, window->maximized);
        return 0;
    });
    ENTRY(maximized_state, +[](int64_t n) {
        auto *window = find(n);
        return window && window->maximized ? 1 : 0;
    });
    ENTRY(set_size_limits, +[](int64_t n, int32_t minW, int32_t minH, int32_t maxW, int32_t maxH) {
        if (!connect()) return -1;
        auto *window = find(n);
        if (!window || window->child) return window ? 0 : -1;
        window->minWidth = minW;
        window->minHeight = minH;
        window->maxWidth = maxW;
        window->maxHeight = maxH;
        XSizeHints hints{};
        long supplied = 0;
        if (XGetWMNormalHints(state.display, window->xid, &hints, &supplied)) {
            if (minW > 0 && minH > 0) {
                hints.flags |= PMinSize;
                hints.min_width = minW;
                hints.min_height = minH;
            }
            if (maxW > 0 && maxH > 0) {
                hints.flags |= PMaxSize;
                hints.max_width = maxW;
                hints.max_height = maxH;
            }
            XSetWMNormalHints(state.display, window->xid, &hints);
        }
        return 0;
    });
    ENTRY(set_opaque, +[](int64_t n, int opaque) {
        if (auto *window = find(n)) window->scale = opaque ? window->scale : window->scale;
        return 0;
    });
    ENTRY(set_ignores_mouse, +[](int64_t n, int ignores) {
        if (auto *window = find(n)) window->ignoresMouse = ignores != 0;
        return 0;
    });
    ENTRY(set_activation_token, +[](const char *token) {
        state.activationToken.clear();
        if (token)
            for (const char *p = token; *p; ++p) state.activationToken.push_back(uint8_t(*p));
    });
    ENTRY(activate, +[](int64_t n) {
        if (!connect()) return -1;
        auto *window = find(n);
        if (!window) return -1;
        XSetInputFocus(state.display, window->xid, RevertToParent, CurrentTime);
        XRaiseWindow(state.display, window->xid);
        XFlush(state.display);
        return 0;
    });
    ENTRY(title, +[](int64_t n, const char *title) {
        if (!connect()) return -1;
        auto *window = find(n);
        if (!window || window->child) return window ? 0 : -1;
        XStoreName(state.display, window->xid, title ? title : "");
        XFlush(state.display);
        return 0;
    });
    ENTRY(parent, +[](int64_t n, int64_t p) {
        if (!connect()) return -1;
        std::lock_guard guard(state.mutex);
        auto *window = find(n);
        if (!window) return 0;
        window->parent = p;
        auto *parent = p ? find(p) : nullptr;
        if (parent)
            XSetTransientForHint(state.display, window->xid, parent->xid);
        else if (!p)
            XDeleteProperty(state.display, window->xid,
                            XInternAtom(state.display, "WM_TRANSIENT_FOR", True));
        XFlush(state.display);
        return 0;
    });
    ENTRY(present, +[](int64_t n, int32_t w, int32_t h, const uint32_t *pixels) {
        return present(n, w, h, pixels);
    });
    ENTRY(present_scaled, +[](int64_t n, int32_t w, int32_t h, int32_t scale, const uint32_t *pixels) {
        if (auto *window = find(n)) window->scale = scale > 0 ? scale : 1;
        return present(n, w * scale, h * scale, pixels);
    });
    ENTRY(display_fd, +[]() {
        std::lock_guard guard(state.mutex);
        return connect() ? ConnectionNumber(state.display) : -1;
    });
    ENTRY(read, +[]() { return readEvents(); });
    ENTRY(next, +[](mine_window_event *out) -> int {
        std::lock_guard guard(state.mutex);
        if (!out || state.events.empty())
            return 0;
        *out = state.events.front();
        state.events.pop_front();
        return 1;
    });
    ENTRY(trace_input, +[](int64_t, uint32_t, uint64_t) {});
#undef ENTRY
    (void)state.activationToken;
    return 0;
}

uintptr_t x11_displays_symbol(const std::string &name) {
    if (name == "_mine_host_visit_displays")
        return reinterpret_cast<uintptr_t>(+[](mine_display_visitor visit, void *context) {
            if (!connect() || !visit)
                return -1;
            mine_display_info info{};
            info.id = firstOutput();
            if (!info.id)
                return -1;
            int count = 0;
            XRRMonitorInfo *monitors = XRRGetMonitors(state.display, state.root, False, &count);
            if (monitors && count > 0) {
                info.x = monitors->x;
                info.y = monitors->y;
                info.width = monitors->width;
                info.height = monitors->height;
                info.scale = 1;
                XRRFreeMonitors(monitors);
            }
            int major = 0, event = 0;
            if (XRRQueryExtension(state.display, &event, &major)) {
                XRRScreenResources *resources = XRRGetScreenResources(state.display, state.root);
                if (resources && resources->ncrtc > 0) {
                    XRRCrtcInfo *crtc = XRRGetCrtcInfo(state.display, resources, resources->crtcs[0]);
                    for (int i = 0; crtc && i < resources->nmode; ++i)
                        if (resources->modes[i].id == crtc->mode) {
                            const auto &mode = resources->modes[i];
                            if (mode.hTotal && mode.vTotal)
                                info.refresh_millihz = int(
                                    double(mode.dotClock) * 1000.0 /
                                    (double(mode.hTotal) * double(mode.vTotal)));
                            break;
                        }
                    if (crtc)
                        XRRFreeCrtcInfo(crtc);
                }
                if (resources)
                    XRRFreeScreenResources(resources);
            }
            std::snprintf(info.name, sizeof(info.name), "X11-%u", info.id);
            visit(&info, context);
            return 0;
        });
    if (name == "_mine_host_get_display_mode")
        return reinterpret_cast<uintptr_t>(+[](uint32_t id, mine_display_mode_info *out) {
            if (!out || id != firstOutput())
                return -1;
            *out = {};
            out->id = id;
            out->struct_size = sizeof(*out);
            out->pixel_width = uint32_t(DisplayWidth(state.display, state.screen));
            out->pixel_height = uint32_t(DisplayHeight(state.display, state.screen));
            return 0;
        });
    if (name == "_mine_host_copy_display_uuid")
        return reinterpret_cast<uintptr_t>(+[](uint32_t id, uint8_t out[16]) {
            if (id != firstOutput())
                return -1;
            std::memcpy(out, "mine-x11-output\0\0", 16);
            return 0;
        });
    if (name == "_mine_host_find_display_uuid")
        return reinterpret_cast<uintptr_t>(+[](const uint8_t *uuid) {
            return uuid && !std::memcmp(uuid, "mine-x11-output\0\0", 16) ? firstOutput() : 0;
        });
    if (name == "_mine_host_copy_display_presentation")
        return reinterpret_cast<uintptr_t>(&x11_copy_display_presentation);
    if (name == "_mine_host_display_brightness")
        return reinterpret_cast<uintptr_t>(+[](float *out) {
            if (!out) return -1;
            *out = 1.0f;
            return 0;
        });
    if (name == "_mine_host_screen_pick_color")
        return reinterpret_cast<uintptr_t>(+[](double rgb[3]) {
            if (!rgb) return -1;
            rgb[0] = rgb[1] = rgb[2] = 1.0;
            return 0;
        });
    if (name == "_mine_host_visit_display_timings")
        return reinterpret_cast<uintptr_t>(+[](uint32_t id, mine_display_timing_visitor visit, void *context) {
            if (!connect() || !visit)
                return -1;
            const uint32_t output = firstOutput();
            if (!id || id != output)
                return -1;
            int major = 0, event = 0;
            if (!XRRQueryExtension(state.display, &event, &major))
                return -1;
            XRRScreenResources *resources = XRRGetScreenResources(state.display, state.root);
            if (!resources)
                return -1;
            XRRCrtcInfo *crtc = resources->ncrtc > 0
                ? XRRGetCrtcInfo(state.display, resources, resources->crtcs[0]) : nullptr;
            int monitorCount = 0, width_mm = 0, height_mm = 0;
            XRRMonitorInfo *monitors = XRRGetMonitors(state.display, state.root, False, &monitorCount);
            if (monitors && monitorCount > 0) {
                width_mm = monitors->mwidth;
                height_mm = monitors->mheight;
            }
            if (!width_mm || !height_mm) {
                width_mm = DisplayWidthMM(state.display, state.screen);
                height_mm = DisplayHeightMM(state.display, state.screen);
            }
            int emitted = 0;
            for (int i = 0; i < resources->nmode; ++i) {
                const auto &mode = resources->modes[i];
                if (mode.width <= 0 || mode.height <= 0)
                    continue;
                mine_display_timing timing{};
                timing.pixel_width = uint32_t(mode.width);
                timing.pixel_height = uint32_t(mode.height);
                timing.logical_width = uint32_t(mode.width);
                timing.logical_height = uint32_t(mode.height);
                if (mode.hTotal && mode.vTotal)
                    timing.refresh_millihz = int(double(mode.dotClock) * 1000.0 /
                                                (double(mode.hTotal) * double(mode.vTotal)));
                timing.physical_width_mm = uint32_t(width_mm);
                timing.physical_height_mm = uint32_t(height_mm);
                timing.current = crtc && crtc->mode == mode.id;
                // IOGraphics valid, safe, default and native mode flags.
                timing.io_flags = 3 | (timing.current ? 4 : 0);
                visit(&timing, context);
                ++emitted;
            }
            if (!emitted) {
                mine_display_timing timing{};
                timing.pixel_width = uint32_t(DisplayWidth(state.display, state.screen));
                timing.pixel_height = uint32_t(DisplayHeight(state.display, state.screen));
                timing.logical_width = timing.pixel_width;
                timing.logical_height = timing.pixel_height;
                timing.physical_width_mm = uint32_t(width_mm);
                timing.physical_height_mm = uint32_t(height_mm);
                timing.current = 1;
                timing.io_flags = 3 | 4;
                visit(&timing, context);
            }
            if (monitors)
                XRRFreeMonitors(monitors);
            if (crtc)
                XRRFreeCrtcInfo(crtc);
            XRRFreeScreenResources(resources);
            return 0;
        });
    return 0;
}

void x11_note_application_launch() {}
void x11_close_window(int64_t number) { closeWindow(number); }

void x11_destroy_drawable(void *native) {
    if (!native || !state.display)
        return;
    std::lock_guard guard(state.mutex);
    auto xid = reinterpret_cast<::Window>(native);
    auto it = state.drawables.find(xid);
    if (it == state.drawables.end())
        return;
    const bool borrowed = it->second.borrowed;
    state.drawables.erase(it);
    if (!borrowed)
        XDestroyWindow(state.display, xid);
    XFlush(state.display);
}

wl_display *x11_display_for_adapter() {
    std::lock_guard guard(state.mutex);
    return connect() ? reinterpret_cast<wl_display *>(state.display) : nullptr;
}

wl_display *x11_gl_display() { return x11_display_for_adapter(); }

void x11_request_presentation(wl_surface *, int64_t, const char *) {}

int x11_copy_display_presentation(uint32_t, mine_display_presentation *out) {
    if (!out)
        return -1;
    *out = {};
    out->host_time_ns = uint64_t(host_time());
    return 0;
}

std::shared_ptr<WaylandGLWindow> x11_gl_create(int64_t parent, int x, int y,
                                               int width, int height, int scale,
                                               bool externalVideo) {
    (void)externalVideo;
    std::lock_guard guard(state.mutex);
    if (!connect() || width <= 0 || height <= 0)
        return {};
    auto *owner = find(parent);
    if (!owner || !owner->xid)
        return {};
    auto window = std::make_shared<WaylandGLWindow>();
    window->parent = parent;
    window->x = x;
    window->y = y;
    window->width = width;
    window->height = height;
    window->scale = scale > 0 ? scale : 1;
    ::Window native = XCreateSimpleWindow(state.display, owner->xid, x, y, width, height, 0,
                                          BlackPixel(state.display, state.screen),
                                          BlackPixel(state.display, state.screen));
    if (!native)
        return {};
    XMapWindow(state.display, native);
    XFlush(state.display);
    window->surface = reinterpret_cast<wl_surface *>(native);
    window->window = reinterpret_cast<wl_egl_window *>(native);
    state.drawables[native] = {parent, false};
    return window;
}

bool x11_gl_update(const std::shared_ptr<WaylandGLWindow> &window, int x, int y,
                   int width, int height, int scale) {
    if (!window || !connect())
        return false;
    std::lock_guard guard(state.mutex);
    auto native = reinterpret_cast<::Window>(window->surface);
    if (!native || !state.drawables.count(native))
        return false;
    if (window->x != x || window->y != y || window->width != width || window->height != height)
        XMoveResizeWindow(state.display, native, x, y, unsigned(width), unsigned(height));
    window->x = x;
    window->y = y;
    window->width = width;
    window->height = height;
    window->scale = scale;
    XFlush(state.display);
    return true;
}

std::shared_ptr<WaylandUIWindow> x11_ui_create(int64_t parent, int width, int height, int scale) {
    std::lock_guard guard(state.mutex);
    if (!connect() || width <= 0 || height <= 0)
        return {};
    auto *owner = find(parent);
    if (!owner || !owner->xid)
        return {};
    auto ui = std::make_shared<WaylandUIWindow>();
    ui->parent = parent;
    ui->width = width;
    ui->height = height;
    ui->scale = scale > 0 ? scale : 1;
    ui->window = reinterpret_cast<wl_egl_window *>(owner->xid);
    state.drawables[owner->xid] = {parent, true};
    return ui;
}

void x11_ui_remember_peer(const std::shared_ptr<WaylandUIWindow> &,
                          const std::shared_ptr<mine_gfx_peer_wake> &) {}
bool x11_ui_has_focus(const std::shared_ptr<WaylandUIWindow> &window) {
    return window && window->parent == state.keyboardWindow;
}

bool x11_ui_update(const std::shared_ptr<WaylandUIWindow> &window, int width, int height,
                   int scale) {
    if (!window || !connect())
        return false;
    std::lock_guard guard(state.mutex);
    auto native = reinterpret_cast<::Window>(window->window);
    if (!native || !state.drawables.count(native))
        return false;
    if (auto *owner = find(window->parent)) {
        // Resizing an unchanged frame re-enters ConfigureNotify and makes the
        // guest lay out again, which with a WM-managed float turns into a
        // resize fight and constant flicker.
        if (owner->width != width || owner->height != height)
            XResizeWindow(state.display, native, unsigned(width), unsigned(height));
        owner->width = width;
        owner->height = height;
    }
    window->width = width;
    window->height = height;
    window->scale = scale;
    XFlush(state.display);
    return true;
}

bool x11_ui_before_present(const std::shared_ptr<WaylandUIWindow> &, uint64_t *serial,
                           std::shared_ptr<WaylandUISwapTrace> *) {
    if (serial)
        *serial = 0;
    return true;
}
uint64_t x11_ui_trace_now() { return uint64_t(host_time()); }
void x11_ui_record_swap(const std::shared_ptr<WaylandUISwapTrace> &, uint64_t, uint64_t,
                        int, bool) {}

bool x11_ui_after_present(const std::shared_ptr<WaylandUIWindow> &, uint64_t,
                          std::shared_ptr<WindowCaptureSource> *) {
    return true;
}

std::shared_ptr<WindowCaptureSource> x11_capture_window(int64_t) {
    return std::make_shared<WindowCaptureSource>();
}
void x11_publish_window_frame(const std::shared_ptr<WindowCaptureSource> &,
                              std::shared_ptr<WindowCaptureFrame>) {}
} // namespace mine
