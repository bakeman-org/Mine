// SPDX-License-Identifier: MIT
#include "../bridge/ipc.hpp"
#include "../../sdk/include/mine/local_auth.h"
#include <gio/gio.h>
#include <string>

namespace mine {
namespace {
char domain;
constexpr const char *action="org.mine.local-authentication.verify-owner";
constexpr const char *busName="org.freedesktop.PolicyKit1";
constexpr const char *path="/org/freedesktop/PolicyKit1/Authority";
constexpr const char *interface="org.freedesktop.PolicyKit1.Authority";
struct AuthContext {
    GCancellable *cancel=g_cancellable_new();
    ~AuthContext() { g_object_unref(cancel); }
};
uint32_t create() { return ipc_reference(&domain,std::make_shared<AuthContext>()); }
void invalidate(uint32_t id) {
    auto context=std::static_pointer_cast<AuthContext>(ipc_owner(id,&domain));
    if (!context) return;
    g_cancellable_cancel(context->cancel);
    ipc_drop_send(id);
}
int authorize(uint32_t id,int policy,const char *reason) {
    auto context=std::static_pointer_cast<AuthContext>(ipc_owner(id,&domain));
    if (!context) return MINE_AUTH_INVALID;
    if (policy==1) return MINE_AUTH_NO_BIOMETRY;
    if (policy!=2 || (reason && (!*reason || !g_utf8_validate(reason,-1,nullptr)))) return MINE_AUTH_INVALID;
    g_autoptr(GDBusConnection) bus=g_bus_get_sync(G_BUS_TYPE_SYSTEM,context->cancel,nullptr);
    if (!bus) return g_cancellable_is_cancelled(context->cancel) ? MINE_AUTH_APP_CANCEL : MINE_AUTH_NO_OWNER;
    GVariantBuilder identity,details;
    g_variant_builder_init(&identity,G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&identity,"{sv}","name",g_variant_new_string(g_dbus_connection_get_unique_name(bus)));
    g_variant_builder_init(&details,G_VARIANT_TYPE("a{ss}"));
    if (reason) g_variant_builder_add(&details,"{ss}","application.reason",reason);
    g_autoptr(GError) error=nullptr;
    g_autoptr(GVariant) response=g_dbus_connection_call_sync(bus,busName,path,interface,"CheckAuthorization",
        g_variant_new("((sa{sv})sa{ss}us)","system-bus-name",&identity,action,&details,reason?1u:0u,""),
        G_VARIANT_TYPE("((bba{ss}))"),G_DBUS_CALL_FLAGS_NONE,reason?G_MAXINT:2500,context->cancel,&error);
    if (!response) {
        if (g_cancellable_is_cancelled(context->cancel)) return MINE_AUTH_APP_CANCEL;
        g_autofree char *name=g_dbus_error_get_remote_error(error);
        return name && g_str_has_suffix(name,".Cancelled") ? MINE_AUTH_USER_CANCEL : MINE_AUTH_NO_OWNER;
    }
    gboolean authorized, challenge;
    g_autoptr(GVariant) resultDetails=nullptr;
    g_variant_get(response,"((bb@a{ss}))",&authorized,&challenge,&resultDetails);
    // A challenge only establishes capability. Success after evaluation requires a grant.
    return authorized || (!reason && challenge) ? 0 : reason ? MINE_AUTH_FAILED : MINE_AUTH_NO_OWNER;
}
int check(uint32_t id,int policy) { return authorize(id,policy,nullptr); }
int evaluate(uint32_t id,int policy,const char *reason) {
    return reason ? authorize(id,policy,reason) : MINE_AUTH_INVALID;
}
}
uintptr_t local_auth_symbol(const std::string &name) {
    if (name=="_mine_host_auth_context") return reinterpret_cast<uintptr_t>(&create);
    if (name=="_mine_host_auth_invalidate") return reinterpret_cast<uintptr_t>(&invalidate);
    if (name=="_mine_host_auth_check") return reinterpret_cast<uintptr_t>(&check);
    if (name=="_mine_host_auth_evaluate") return reinterpret_cast<uintptr_t>(&evaluate);
    return 0;
}
}
