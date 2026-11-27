/* SPDX-License-Identifier: MIT -- publish real PTRs in the isolated Avahi test. */
#include <avahi-client/client.h>
#include <avahi-client/publish.h>
#include <avahi-common/error.h>
#include <avahi-common/simple-watch.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static AvahiSimplePoll *poller;
static AvahiClient *client;
static AvahiEntryGroup *group;

static void require(int result) {
    if (result >= 0) return;
    fprintf(stderr, "Avahi domain fixture: %s\n", avahi_strerror(result));
    exit(1);
}

static void announce(const char *text) {
    puts(text);
    fflush(stdout);
}

static void group_state(AvahiEntryGroup *entry, AvahiEntryGroupState state, void *data) {
    (void)data;
    if (state == AVAHI_ENTRY_GROUP_ESTABLISHED) announce("PTRS_ACTIVE");
    if (state == AVAHI_ENTRY_GROUP_FAILURE) require(avahi_client_errno(avahi_entry_group_get_client(entry)));
    if (state == AVAHI_ENTRY_GROUP_COLLISION) require(AVAHI_ERR_COLLISION);
}

static void client_state(AvahiClient *connection, AvahiClientState state, void *data) {
    (void)data;
    if (state == AVAHI_CLIENT_FAILURE) require(avahi_client_errno(connection));
    if (state == AVAHI_CLIENT_S_RUNNING) {
        group = avahi_entry_group_new(connection, group_state, NULL);
        if (!group) require(avahi_client_errno(connection));
        announce("PTRS_READY");
    }
}

static void command(AvahiWatch *watch, int fd, AvahiWatchEvent events, void *data) {
    (void)watch; (void)events; (void)data;
    char action;
    if (read(fd, &action, 1) != 1 || action == 'q') {
        avahi_simple_poll_quit(poller);
        return;
    }
    if (action == 'r') {
        require(avahi_entry_group_reset(group));
        announce("PTRS_WITHDRAWN");
    } else if (action == 'a') {
        static const char browse[] = "\013browse-live\005local";
        static const char registration[] = "\015register-live\005local";
        require(avahi_entry_group_add_record(group, AVAHI_IF_UNSPEC, AVAHI_PROTO_INET, 0,
            "b._dns-sd._udp.local", AVAHI_DNS_CLASS_IN, AVAHI_DNS_TYPE_PTR, 120, browse, sizeof browse));
        require(avahi_entry_group_add_record(group, AVAHI_IF_UNSPEC, AVAHI_PROTO_INET, 0,
            "r._dns-sd._udp.local", AVAHI_DNS_CLASS_IN, AVAHI_DNS_TYPE_PTR, 120, registration, sizeof registration));
        require(avahi_entry_group_commit(group));
    }
}

int main(void) {
    poller = avahi_simple_poll_new();
    if (!poller) return 1;
    const AvahiPoll *api = avahi_simple_poll_get(poller);
    int error;
    client = avahi_client_new(api, 0, client_state, NULL, &error);
    if (!client) require(error);
    AvahiWatch *input = api->watch_new(api, STDIN_FILENO, AVAHI_WATCH_IN, command, NULL);
    if (!input) return 1;
    int result = avahi_simple_poll_loop(poller);
    api->watch_free(input);
    avahi_entry_group_free(group);
    avahi_client_free(client);
    avahi_simple_poll_free(poller);
    return result < 0;
}
