// SPDX-License-Identifier: MIT
#include <KStatusNotifierItem>
#include <KWindowSystem>
#include <QApplication>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSocketNotifier>
#include <QPainter>
#include <QStyleHints>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDBusVariant>
#include <QEvent>
#include <QTimer>
#include <cerrno>
#include <cstring>
#include <functional>
#include <sys/socket.h>
#include <unistd.h>
#include "status_abi.h"
#include "window_abi.h"
#include <QWidgetAction>
#include <QMouseEvent>
#include <QWheelEvent>
#include <QKeyEvent>
#include <QResizeEvent>
#include <QScreen>
#include <QWindow>
#ifdef MINE_HAVE_LAYER_SHELL_QT
#include <LayerShellQt/window.h>
#include <QtGui/qguiapplication_platform.h>
#include <wayland-client.h>
#endif
#include <chrono>
#include <memory>
#include <vector>
namespace {
class PaletteObserver final : public QObject {
    std::function<void()> changed;
    bool eventFilter(QObject *object,QEvent *event) override {
        if(object==qApp && event->type()==QEvent::ApplicationPaletteChange)
            QTimer::singleShot(0,this,[this]{changed();});
        return false;
    }
public:
    explicit PaletteObserver(std::function<void()> callback):QObject(qApp),changed(std::move(callback)) {
        qApp->installEventFilter(this);
    }
};
void action(qint64 value,const QString &activationToken) {
    const auto token=activationToken.toUtf8();
    const size_t length=sizeof(mine_status_event_packet)+token.size();
    if(length>MINE_STATUS_EVENT_MAX_BYTES){QApplication::quit();return;}
    mine_status_event_packet header{value,static_cast<uint32_t>(length),static_cast<uint32_t>(token.size())};
    QByteArray packet(static_cast<qsizetype>(length),Qt::Uninitialized);
    memcpy(packet.data(),&header,sizeof(header));
    memcpy(packet.data()+sizeof(header),token.constData(),token.size());
    ssize_t n;
    do { n=send(STDIN_FILENO,packet.constData(),length,MSG_NOSIGNAL); } while(n<0 && errno==EINTR);
    if(n!=static_cast<ssize_t>(length)) QApplication::quit();
}
// The SNI/D-BusMenu protocol cannot transport arbitrary NSViews. For menus
// containing them, keep pixels in an item-side QWidgetAction and return input
// to the unchanged guest view. Ordinary menus remain exported D-BusMenu data.
void viewInput(const mine_window_event &event,const QString &activationToken={}) {
    const auto token=activationToken.toUtf8();size_t length=sizeof(mine_status_event_packet)+token.size()+sizeof(event);
    if(length>MINE_STATUS_EVENT_MAX_BYTES){QApplication::quit();return;}
    mine_status_event_packet header{MINE_STATUS_EVENT_VIEW_INPUT,static_cast<uint32_t>(length),static_cast<uint32_t>(token.size())};
    QByteArray packet(static_cast<qsizetype>(length),Qt::Uninitialized);memcpy(packet.data(),&header,sizeof(header));memcpy(packet.data()+sizeof(header),token.constData(),token.size());memcpy(packet.data()+sizeof(header)+token.size(),&event,sizeof(event));
    ssize_t n;do{n=send(STDIN_FILENO,packet.constData(),length,MSG_NOSIGNAL);}while(n<0&&errno==EINTR);
    if(getenv("MINE_TRACE_STATUS_CUSTOM"))fprintf(stderr,"mine: status view input row=%lld kind=%u code=%u pressed=%d xy=%.2f,%.2f\n",(long long)event.window,event.kind,event.code,event.pressed,event.x,event.y);
    if(n!=static_cast<ssize_t>(length))QApplication::quit();
}
uint32_t modifiers(Qt::KeyboardModifiers m) {
    return (m.testFlag(Qt::ShiftModifier)?1u<<17:0)|(m.testFlag(Qt::ControlModifier)?1u<<18:0)|
        (m.testFlag(Qt::AltModifier)?1u<<19:0)|(m.testFlag(Qt::MetaModifier)?1u<<20:0);
}
unsigned buttonCode(Qt::MouseButton button){return button==Qt::LeftButton?0:button==Qt::RightButton?1:2;}
unsigned heldButton(Qt::MouseButtons buttons){return buttons.testFlag(Qt::LeftButton)?0:buttons.testFlag(Qt::RightButton)?1:2;}
static QAction *keyEquivalent(QMenu *menu,const QKeySequence &key){
    for(QAction *a:menu->actions())if(a->isVisible()&&a->isEnabled()&&!a->isSeparator()){
        if(!a->shortcut().isEmpty()&&key.matches(a->shortcut())==QKeySequence::ExactMatch)return a;
        if(a->menu())if(auto *matched=keyEquivalent(a->menu(),key))return matched;
    }
    return nullptr;
}
#ifdef MINE_HAVE_LAYER_SHELL_QT
bool trayLayerAvailable() {
    if(QApplication::platformName()!="wayland")return false;
    static const bool supported=[] {
        auto *native=qApp->nativeInterface<QNativeInterface::QWaylandApplication>();
        if(!native)return false;
        auto *display=native->display();
        wl_event_queue *queue=wl_display_create_queue(display);
        if(!queue)return false;
        auto *wrapper=static_cast<wl_display*>(wl_proxy_create_wrapper(display));
        if(!wrapper){wl_event_queue_destroy(queue);return false;}
        wl_proxy_set_queue(reinterpret_cast<wl_proxy*>(wrapper),queue);
        wl_registry *registry=wl_display_get_registry(wrapper);
        bool found=false;
        const wl_registry_listener listener={
            [](void *data,wl_registry*,uint32_t,const char *name,uint32_t version) {
                if(!strcmp(name,"zwlr_layer_shell_v1")&&version>=4)*static_cast<bool*>(data)=true;
            },[](void*,wl_registry*,uint32_t){}
        };
        wl_registry_add_listener(registry,&listener,&found);
        const bool ok=wl_display_roundtrip_queue(display,queue)>=0&&found;
        wl_registry_destroy(registry);wl_proxy_wrapper_destroy(wrapper);wl_event_queue_destroy(queue);
        return ok;
    }();
    return supported;
}
class MenuDismissSurface final:public QWidget {
    QMenu *menu;
    void mousePressEvent(QMouseEvent *event)override{menu->hide();event->accept();}
    void paintEvent(QPaintEvent*)override {
        QPainter p(this);p.setCompositionMode(QPainter::CompositionMode_Source);p.fillRect(rect(),Qt::transparent);
    }
public:
    MenuDismissSurface(QMenu *owner,QScreen *screen):QWidget(nullptr,Qt::Tool|Qt::FramelessWindowHint|Qt::WindowDoesNotAcceptFocus),menu(owner) {
        setAttribute(Qt::WA_TranslucentBackground);setAttribute(Qt::WA_ShowWithoutActivating);
        setGeometry(screen->geometry());winId();windowHandle()->setScreen(screen);
        auto *layer=LayerShellQt::Window::get(windowHandle());
        layer->setScope(QStringLiteral("mine-status-dismiss"));layer->setScreen(screen);
        layer->setLayer(LayerShellQt::Window::LayerOverlay);layer->setExclusiveZone(-1);
        layer->setAnchors(LayerShellQt::Window::Anchors(LayerShellQt::Window::AnchorTop)|LayerShellQt::Window::AnchorBottom|LayerShellQt::Window::AnchorLeft|LayerShellQt::Window::AnchorRight);
        layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityNone);
    }
};
#else
bool trayLayerAvailable(){return false;}
#endif
class StatusMenu final:public QMenu {
#ifdef MINE_HAVE_LAYER_SHELL_QT
    LayerShellQt::Window *layer=nullptr;
    QPoint popupPosition;
    std::vector<std::unique_ptr<MenuDismissSurface>> dismissSurfaces;
    void placeLayer() {
        if(!layer)return;
        QScreen *output=QGuiApplication::screenAt(popupPosition);
        if(!output)output=screen();
        if(!output)return;
        // SNI and Qt geometry use logical desktop coordinates. Layer margins
        // are logical coordinates relative to one output, not buffer pixels.
        const QRect bounds=output->availableGeometry(),origin=output->geometry();
        const int x=qBound(bounds.left(),popupPosition.x(),qMax(bounds.left(),bounds.right()-width()+1));
        const int y=qBound(bounds.top(),popupPosition.y(),qMax(bounds.top(),bounds.bottom()-height()+1));
        layer->setScreen(output);
        layer->setMargins(QMargins(x-origin.left(),y-origin.top(),0,0));
        layer->setDesiredSize(size());
    }
    void resizeEvent(QResizeEvent *event)override {
        QMenu::resizeEvent(event);
        if(isVisible())placeLayer();
    }
    void hideEvent(QHideEvent *event)override {
        QMenu::hideEvent(event);
        for(const auto &surface:dismissSurfaces)surface->hide();
    }
#endif
    void showEvent(QShowEvent *event)override {
#ifdef MINE_HAVE_LAYER_SHELL_QT
        popupPosition=pos(); // QMenu has already flipped/clamped the popup.
        if(layer) {
            // A layer role has no global popup grab. Transparent, non-focusing
            // input surfaces below the menu consume the normal outside click.
            dismissSurfaces.clear();
            for(QScreen *screen:QGuiApplication::screens()) {
                auto surface=std::make_unique<MenuDismissSurface>(this,screen);
                surface->show();dismissSurfaces.push_back(std::move(surface));
            }
        }
        placeLayer();
#endif
        QMenu::showEvent(event);setFocus(Qt::PopupFocusReason);
    }
    void keyPressEvent(QKeyEvent *event)override{
        // A frameless item-side Wayland menu is a tool window, not Qt's
        // active-popup shortcut context. Apply its published equivalents
        // through the original QAction/menu command instead of a view key.
        if(QAction *a=keyEquivalent(this,QKeySequence(event->keyCombination()))){hide();a->trigger();event->accept();return;}
        // AppKit menu tracking chooses the first/last usable item. Qt's
        // platform menu Home/End defaults only scroll long menus.
        if(event->key()==Qt::Key_Home||event->key()==Qt::Key_End){
            const auto entries=actions();QAction *chosen=nullptr;
            for(QAction *a:entries)if(a->isEnabled()&&a->isVisible()&&!a->isSeparator()){
                chosen=a;if(event->key()==Qt::Key_Home)break;
            }
            setActiveAction(chosen);event->accept();return;
        }
        QMenu::keyPressEvent(event);
    }
    bool event(QEvent *event)override{
        if(getenv("MINE_TRACE_STATUS_CUSTOM")&&(event->type()==QEvent::KeyPress||event->type()==QEvent::KeyRelease))fprintf(stderr,"mine: status menu key=%d type=%d focus=%d active=%d\n",static_cast<QKeyEvent*>(event)->key(),int(event->type()),hasFocus(),isActiveWindow());
        return QMenu::event(event);
    }
public:
    void useTrayLayer() {
#ifdef MINE_HAVE_LAYER_SHELL_QT
        if(QApplication::platformName()!="wayland")return;
        // Set the role before the first map. No foreign panel surface or
        // input serial is required for a layer surface.
        winId();
        layer=LayerShellQt::Window::get(windowHandle());
        layer->setScope(QStringLiteral("mine-status-menu"));
        layer->setAnchors(LayerShellQt::Window::Anchors(LayerShellQt::Window::AnchorTop)|LayerShellQt::Window::AnchorLeft);
        layer->setLayer(LayerShellQt::Window::LayerOverlay);
        layer->setExclusiveZone(-1); // Margins are relative to the full output.
        layer->setKeyboardInteractivity(LayerShellQt::Window::KeyboardInteractivityOnDemand);
#endif
    }
};
class CustomViewWidget final:public QWidget {
    qint64 id;KStatusNotifierItem *owner;QSize logical;QImage image;
    mine_window_event event(uint32_t kind,QPointF point={},Qt::KeyboardModifiers mods={})const {
        mine_window_event e{};e.window=id;e.kind=kind;e.x=point.x();e.y=point.y();e.modifiers=modifiers(mods);
        e.time=std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();return e;
    }
    void paintEvent(QPaintEvent*)override{QPainter painter(this);if(!image.isNull())painter.drawImage(QRect(QPoint(),logical),image);}
    void hideEvent(QHideEvent *e)override{clearFocus();QWidget::hideEvent(e);}
    void showEvent(QShowEvent *e)override{QWidget::showEvent(e);auto input=event(MINE_WIN_RESIZE);input.width=width();input.height=height();viewInput(input);}
    void resizeEvent(QResizeEvent *e)override{auto input=event(MINE_WIN_RESIZE);input.width=e->size().width();input.height=e->size().height();viewInput(input);}
    void mousePressEvent(QMouseEvent *e)override{auto input=event(MINE_WIN_BUTTON,e->position(),e->modifiers());input.code=buttonCode(e->button());input.pressed=1;viewInput(input,owner->providedToken());e->accept();}
    void mouseReleaseEvent(QMouseEvent *e)override{auto input=event(MINE_WIN_BUTTON,e->position(),e->modifiers());input.code=buttonCode(e->button());viewInput(input,owner->providedToken());e->accept();}
    void mouseMoveEvent(QMouseEvent *e)override{auto input=event(MINE_WIN_MOTION,e->position(),e->modifiers());input.code=heldButton(e->buttons());input.pressed=e->buttons()!=Qt::NoButton;viewInput(input,owner->providedToken());e->accept();}
    void wheelEvent(QWheelEvent *e)override{auto input=event(MINE_WIN_SCROLL,e->position(),e->modifiers());auto p=e->pixelDelta();if(!p.isNull()){input.dx=p.x();input.dy=p.y();input.flags=MINE_SCROLL_PRECISE;}else{input.dx=e->angleDelta().x()/120.;input.dy=e->angleDelta().y()/120.;}if(e->inverted())input.flags|=MINE_SCROLL_INVERTED;viewInput(input,owner->providedToken());e->accept();}
    // Classic NSMenuItem.view receives mouse events, not keyboard events.
    // Let navigation/type-select/key equivalents remain with the menu.
    void keyPressEvent(QKeyEvent *e)override{e->ignore();}
    void keyReleaseEvent(QKeyEvent *e)override{e->ignore();}
public:
    CustomViewWidget(qint64 item,const QJsonObject &data,KStatusNotifierItem *status,QWidget *parent):QWidget(parent),id(item),owner(status){setFocusPolicy(Qt::NoFocus);setMouseTracking(true);updateView(data);}
    QSize sizeHint()const override{return logical;}
    void updateView(const QJsonObject &data){int w=data.value("width").toInt(),h=data.value("height").toInt(),scale=data.value("scale").toInt();if(w<=0||h<=0||w>4096||h>4096||scale<1||scale>8)return;QSize size(w,h);if(logical!=size){logical=size;setMinimumSize(size);setMaximumHeight(h);updateGeometry();}auto pixels=QByteArray::fromBase64(data.value("pixels").toString().toLatin1());if(pixels.size()==qint64(w)*h*scale*scale*4)image=QImage(reinterpret_cast<const uchar*>(pixels.constData()),w*scale,h*scale,w*scale*4,QImage::Format_ARGB32_Premultiplied).copy();update();}
};
bool hasCustomViews(const QJsonArray &entries){for(const auto &v:entries){auto e=v.toObject();if(e.contains("view")||hasCustomViews(e.value("children").toArray()))return true;}return false;}
QJsonArray structure(const QJsonArray &entries){QJsonArray result;for(const auto &v:entries){auto e=v.toObject();QJsonObject row;row["separator"]=e.value("separator");row["id"]=e.value("id");row["view"]=e.contains("view");if(e.contains("children"))row["children"]=structure(e["children"].toArray());result.append(row);}return result;}
QKeySequence menuShortcut(const QJsonObject &entry){
    const QString key=entry.value("key").toString();if(key.isEmpty())return {};
    Qt::KeyboardModifiers mods;auto flags=entry.value("keyModifiers").toInteger();
    if(flags&(1u<<17))mods|=Qt::ShiftModifier;if(flags&(1u<<18))mods|=Qt::ControlModifier;
    if(flags&(1u<<19))mods|=Qt::AltModifier;if(flags&(1u<<20))mods|=Qt::MetaModifier;
    int code=0;if(key.size()==1){unsigned c=key[0].unicode();
        if(c>=0xf704&&c<=0xf726)code=Qt::Key_F1+c-0xf704;
        else switch(c){case 0xf700:code=Qt::Key_Up;break;case 0xf701:code=Qt::Key_Down;break;case 0xf702:code=Qt::Key_Left;break;case 0xf703:code=Qt::Key_Right;break;case 0xf727:code=Qt::Key_Insert;break;case 0xf728:code=Qt::Key_Delete;break;case 0xf729:code=Qt::Key_Home;break;case 0xf72b:code=Qt::Key_End;break;case 0xf72c:code=Qt::Key_PageUp;break;case 0xf72d:code=Qt::Key_PageDown;break;case 9:code=Qt::Key_Tab;break;case 13:code=Qt::Key_Return;break;case 27:code=Qt::Key_Escape;break;case 8:case 127:code=Qt::Key_Backspace;break;}
    }
    if(!code){const auto parsed=QKeySequence::fromString(key,QKeySequence::PortableText);if(parsed.isEmpty())return {};code=parsed[0].key();}
    return QKeySequence(QKeyCombination(mods,static_cast<Qt::Key>(code)));
}
void refreshStateColumn(QAction *action,const QJsonObject &entry){
    const int state=entry.value("state").toInt();
    action->setProperty("mineMenuState",state);
    // Checkable but unchecked actions reserve the same state column as checked
    // siblings. Older guests omit the field and retain the AppKit YES default.
    action->setCheckable(entry.value("showsStateColumn").toBool(true));
    action->setChecked(state!=0);
}
void refresh(QMenu *menu,const QJsonArray &entries){int index=0;for(const auto &v:entries){auto e=v.toObject();QAction *a=menu->actions().at(index++);if(e.value("separator").toBool())continue;QString title=e.value("title").toString();title.replace('&',"&&");a->setText(title);a->setShortcut(menuShortcut(e));a->setShortcutVisibleInContextMenu(true);a->setEnabled(e.value("enabled").toBool());refreshStateColumn(a,e);if(auto *custom=qobject_cast<QWidgetAction*>(a))static_cast<CustomViewWidget*>(custom->defaultWidget())->updateView(e["view"].toObject());if(e.contains("children"))refresh(a->menu(),e["children"].toArray());}}

void populate(QMenu *menu,const QJsonArray &entries,KStatusNotifierItem *item){
    for(const auto &v:entries){
        auto e=v.toObject();
        if(e.value("separator").toBool()){menu->addSeparator();continue;}
        QString title=e.value("title").toString();
        title.replace('&',"&&"); // AppKit titles have no Qt mnemonic escapes.
        QAction *a;
        if(e.contains("view")){
            auto *custom=new QWidgetAction(menu);custom->setDefaultWidget(new CustomViewWidget(e.value("id").toInteger(),e.value("view").toObject(),item,menu));menu->addAction(custom);a=custom;
        } else if(e.contains("children")){
            auto *sub=menu->addMenu(title);a=sub->menuAction();
            populate(sub,e.value("children").toArray(),item);
        } else {
            a=menu->addAction(title);
        }
        if(!e.contains("children")){
            qint64 id=e.value("id").toInteger();
            QObject::connect(a,&QAction::triggered,[id,item,a]{a->setChecked(a->property("mineMenuState").toInt()!=0);action(id,item->providedToken());});
        }
        if(e.contains("view")&&e.contains("children")){auto *sub=new QMenu(menu);a->setMenu(sub);populate(sub,e.value("children").toArray(),item);}
        a->setEnabled(e.value("enabled").toBool());
        refreshStateColumn(a,e);
    }
}
int receive(){
    char tag;
    iovec buf{&tag,1};
    alignas(cmsghdr) char control[CMSG_SPACE(sizeof(int))]{};
    msghdr msg{};msg.msg_iov=&buf;msg.msg_iovlen=1;msg.msg_control=control;msg.msg_controllen=sizeof(control);
    if(recvmsg(STDIN_FILENO,&msg,MSG_CMSG_CLOEXEC)!=1) return -1;
    auto *c=CMSG_FIRSTHDR(&msg);
    if(!c || c->cmsg_level!=SOL_SOCKET || c->cmsg_type!=SCM_RIGHTS || c->cmsg_len!=CMSG_LEN(sizeof(int))) return -1;
    int fd;memcpy(&fd,CMSG_DATA(c),sizeof(fd));return fd;
}
}
int main(int argc,char **argv){
    QApplication app(argc,argv);
    app.setQuitOnLastWindowClosed(false);
    std::unique_ptr<KStatusNotifierItem> item;QMenu *menu=nullptr;bool customMode=false;
    const auto createMenu=[&](bool custom) {
        if(menu){menu->hide();menu->disconnect();}item.reset();menu=nullptr;
        const bool hadSetting=qEnvironmentVariableIsSet("KSNI_NO_DBUSMENU");const auto setting=qgetenv("KSNI_NO_DBUSMENU");
        if(custom)qputenv("KSNI_NO_DBUSMENU","1");else qunsetenv("KSNI_NO_DBUSMENU");
        item=std::make_unique<KStatusNotifierItem>();
        item->setStandardActionsEnabled(false);item->setCategory(KStatusNotifierItem::ApplicationStatus);item->setStatus(KStatusNotifierItem::Passive);
        menu=new StatusMenu;
        // A foreign tray cannot parent our xdg_popup. A layer surface can
        // place the item-side custom menu at the host's logical click point.
        const bool layer=custom&&trayLayerAvailable();
        if(custom&&!layer&&QApplication::platformName()=="wayland")menu->setWindowFlags(Qt::Tool|Qt::FramelessWindowHint);
        item->setContextMenu(menu);
        // KSNI installs a legacy filter that hides on every left release.
        // Custom views and submenu headers must retain normal QMenu tracking.
        if(layer)menu->removeEventFilter(item.get());
        if(layer)static_cast<StatusMenu*>(menu)->useTrayLayer();
        if(hadSetting)qputenv("KSNI_NO_DBUSMENU",setting);else qunsetenv("KSNI_NO_DBUSMENU");
        QObject::connect(menu,&QMenu::aboutToShow,[&]{
            menu->setFocus(Qt::PopupFocusReason);action(-1,item->providedToken());
            if(customMode)QTimer::singleShot(0,menu,[&,shown=menu]{
                if(menu!=shown||!shown->isVisible())return;
                KWindowSystem::setCurrentXdgActivationToken(item->providedToken());
                KWindowSystem::activateWindow(shown->windowHandle());
            });
        });
        QObject::connect(menu,&QMenu::aboutToHide,[&]{action(-2,item->providedToken());});
        QObject::connect(item.get(),&KStatusNotifierItem::activateRequested,[&](bool,const QPoint &pos){if(customMode)menu->popup(pos);else action(0,item->providedToken());});
        customMode=custom;
    };
    QJsonObject last;
    Qt::ColorScheme hostScheme=Qt::ColorScheme::Unknown;
    const auto drawIcon=[&](const QJsonObject &state) {
        auto pixels=QByteArray::fromBase64(state.value("icon").toString().toLatin1());
        int side=state.value("side").toInt();
        if(side>0 && side<=256 && pixels.size()==side*side*4){
            QImage image(reinterpret_cast<const uchar*>(pixels.constData()),side,side,side*4,QImage::Format_ARGB32_Premultiplied);
            QImage icon=image.copy();
            if(state.value("template").toBool()){
                QPainter tint(&icon);
                tint.setCompositionMode(QPainter::CompositionMode_SourceIn);
                QColor foreground=app.palette().color(QPalette::WindowText);
                // Some platform themes keep their light palette even after
                // acknowledging the portal's dark scheme (notably with an
                // empty guest HOME). Use Qt's contrasting text role there.
                if(hostScheme==Qt::ColorScheme::Dark && foreground.lightnessF()<.5)
                    foreground=app.palette().color(QPalette::BrightText);
                tint.fillRect(icon.rect(),foreground);
            }
            item->setIconByPixmap(QIcon(QPixmap::fromImage(icon)));
        } else item->setIconByPixmap(QIcon());
    };
    new PaletteObserver([&] {
        if(item && last.value("template").toBool()) drawIcon(last);
    });
    // Guest applications may use a private HOME. The host desktop's portal is
    // independent of that profile, so its color scheme keeps template icons
    // readable on the actual panel rather than the guest's default light UI.
    auto request=QDBusMessage::createMethodCall("org.freedesktop.portal.Desktop",
        "/org/freedesktop/portal/desktop","org.freedesktop.portal.Settings","Read");
    request.setArguments({"org.freedesktop.appearance","color-scheme"});
    request.setAutoStartService(false);
    auto *scheme=new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(request),&app);
    QObject::connect(scheme,&QDBusPendingCallWatcher::finished,[&](QDBusPendingCallWatcher *watcher) {
        QDBusPendingReply<QDBusVariant> reply=*watcher;
        if(!reply.isError()) {
            QVariant setting=reply.value().variant();
            while(setting.metaType()==QMetaType::fromType<QDBusVariant>())
                setting=setting.value<QDBusVariant>().variant();
            uint value=setting.toUInt();
            if(value==1 || value==2) {
                hostScheme=value==1 ? Qt::ColorScheme::Dark : Qt::ColorScheme::Light;
                app.styleHints()->setColorScheme(hostScheme);
                if(item && last.value("template").toBool()) drawIcon(last);
            }
        }
        watcher->deleteLater();
    });
    QSocketNotifier updates(STDIN_FILENO,QSocketNotifier::Read);
    QObject::connect(&updates,&QSocketNotifier::activated,[&] {
        int fd=receive(); if(fd<0){app.quit();return;}
        QFile file;
        if(!file.open(fd,QIODevice::ReadOnly,QFileDevice::AutoCloseHandle)){close(fd);app.quit();return;}
        if(!file.seek(0)){app.quit();return;}
        auto doc=QJsonDocument::fromJson(file.readAll());
        if(!doc.isObject()){app.quit();return;}
        const auto next=doc.object();
        const bool custom=hasCustomViews(next.value("menu").toArray());
        const bool replaced=!item||custom!=customMode;
        if(replaced)createMenu(custom);
        const QString title=next.value("title").toString();
        item->setTitle(title);menu->setWindowTitle(title);
        item->setToolTipTitle(next.value("tip").toString());
        if(replaced || last.value("icon")!=next.value("icon") || last.value("template")!=next.value("template")){
            drawIcon(next);
        }
        if(replaced || structure(last.value("menu").toArray())!=structure(next.value("menu").toArray())) {
            menu->clear();populate(menu,next.value("menu").toArray(),item.get());
        }
        refresh(menu,next.value("menu").toArray());
        menu->setEnabled(next.value("enabled").toBool());
        item->setIsMenu(next.value("hasMenu").toBool());
        item->setStatus(KStatusNotifierItem::Active);
        last=next;
    });
    return app.exec();
}
