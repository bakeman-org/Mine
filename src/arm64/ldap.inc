// SPDX-License-Identifier: MIT
{"_mine_host_ldap_ldap_initialize", [](Cpu &cpu,State &s) {
    marshal(cpu,s,ldapParameterError,[&] {
        using Initialize=int (*)(void **,const char *);
        static const auto call=reinterpret_cast<Initialize>(ldap_symbol("_mine_host_ldap_ldap_initialize"));
        auto *result=outputPointer<uint64_t>(cpu,s.x[0]);
        if (!result) { s.x[0]=uint64_t(ldapParameterError); return; }
        *result=0;
        if (!call || !ldapUnbindFunction()) { s.x[0]=uint64_t(ldapNotSupported); return; }
        std::unique_ptr<LdapConnection,decltype(&closeLdapConnection)> connection(new LdapConnection,closeLdapConnection);
        const int status=call(&connection->native,optionalString(cpu,s.x[1]));
        if (!status && connection->native) *result=cpu.storeAsset(connection.release(),closeLdapConnection);
        s.x[0]=uint64_t(status);
    });
}},
{"_mine_host_ldap_ldap_init", [](Cpu &cpu,State &s) {
    marshal(cpu,s,0,[&] {
        using Init=void *(*)(const char *,int);
        static const auto call=reinterpret_cast<Init>(ldap_symbol("_mine_host_ldap_ldap_init"));
        if (!call || !ldapUnbindFunction()) { s.x[0]=0; return; }
        std::unique_ptr<LdapConnection,decltype(&closeLdapConnection)> connection(new LdapConnection,closeLdapConnection);
        connection->native=call(optionalString(cpu,s.x[0]),int(s.x[1]));
        s.x[0]=connection->native?cpu.storeAsset(connection.release(),closeLdapConnection):0;
    });
}},
{"_mine_host_ldap_ldap_get_option", [](Cpu &cpu,State &s) {
    marshal(cpu,s,ldapParameterError,[&] {
        using GetOption=int (*)(void *,int,void *);
        static const auto call=reinterpret_cast<GetOption>(ldap_symbol("_mine_host_ldap_ldap_get_option"));
        auto *connection=ldapConnection(cpu,s.x[0]);
        if (s.x[0] && !connection) { s.x[0]=uint64_t(ldapParameterError); return; }
        if (!call || !ldapScalarOption(int(s.x[1]))) { s.x[0]=uint64_t(ldapNotSupported); return; }
        auto *value=outputPointer<int>(cpu,s.x[2]);
        s.x[0]=uint64_t(value?call(connection?connection->native:nullptr,int(s.x[1]),value):ldapParameterError);
    });
}},
{"_mine_host_ldap_ldap_set_option", [](Cpu &cpu,State &s) {
    marshal(cpu,s,ldapParameterError,[&] {
        using SetOption=int (*)(void *,int,const void *);
        static const auto call=reinterpret_cast<SetOption>(ldap_symbol("_mine_host_ldap_ldap_set_option"));
        auto *connection=ldapConnection(cpu,s.x[0]);
        if (s.x[0] && !connection) { s.x[0]=uint64_t(ldapParameterError); return; }
        if (!call || !ldapScalarOption(int(s.x[1]))) { s.x[0]=uint64_t(ldapNotSupported); return; }
        const auto *value=inputPointer<int>(cpu,s.x[2]);
        s.x[0]=uint64_t(value?call(connection?connection->native:nullptr,int(s.x[1]),value):ldapParameterError);
    });
}},
{"_mine_host_ldap_ldap_unbind_ext", [](Cpu &cpu,State &s) {
    static const auto call=reinterpret_cast<LdapUnbind>(ldap_symbol("_mine_host_ldap_ldap_unbind_ext"));
    ldapUnbind(cpu,s,call);
}},
{"_mine_host_ldap_ldap_unbind_ext_s", [](Cpu &cpu,State &s) {
    ldapUnbind(cpu,s,ldapUnbindFunction());
}},
{"_mine_host_ldap_ldap_err2string", [](Cpu &cpu,State &s) {
    using ErrorString=const char *(*)(int);
    static const auto call=reinterpret_cast<ErrorString>(ldap_symbol("_mine_host_ldap_ldap_err2string"));
    const char *description=call?call(int(s.x[0])):nullptr;
    s.x[0]=description?cpu.internImageString(description):0;
}},
{"_mine_host_ldap_ldap_is_ldap_url", [](Cpu &cpu,State &s) {
    marshal(cpu,s,0,[&] {
        using IsURL=int (*)(const char *);
        static const auto call=reinterpret_cast<IsURL>(ldap_symbol("_mine_host_ldap_ldap_is_ldap_url"));
        s.x[0]=call&&s.x[0]?call(cpu.cString(s.x[0]).data()):0;
    });
}},
