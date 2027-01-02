#include "crucible_system_watch.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <systemd/sd-bus.h>

#define PROPERTIES "org.freedesktop.DBus.Properties"
#define NETWORK "org.freedesktop.NetworkManager"
#define NETWORK_PATH "/org/freedesktop/NetworkManager"
#define POWER "org.freedesktop.UPower.PowerProfiles"
#define POWER_PATH "/org/freedesktop/UPower/PowerProfiles"

/** NetworkManager's NMMetered: the user said so, or the connection looks like a phone's. */
#define METERED_YES 1
#define METERED_GUESS_YES 3

struct crucible_system_watch {
    sd_bus *bus;
    crucible_system_watch_handler handler;
    void *context;
    bool metered;
    bool saves_power;
};

static void tell(crucible_system_watch *w, bool metered, bool saves_power) {
    if (metered == w->metered && saves_power == w->saves_power) return;
    w->metered = metered;
    w->saves_power = saves_power;
    if (w->handler) w->handler(w->context, metered, saves_power);
}

static int on_metered(sd_bus_message *reply, void *userdata, sd_bus_error *error) {
    crucible_system_watch *w = userdata;
    uint32_t value = 0;
    if (sd_bus_message_is_method_error(reply, NULL) || sd_bus_message_read(reply, "v", "u", &value) < 0) return 0;
    tell(w, value == METERED_YES || value == METERED_GUESS_YES, w->saves_power);
    return 0;
}

static int on_profile(sd_bus_message *reply, void *userdata, sd_bus_error *error) {
    crucible_system_watch *w = userdata;
    const char *value = NULL;
    if (sd_bus_message_is_method_error(reply, NULL) || sd_bus_message_read(reply, "v", "s", &value) < 0 || !value) return 0;
    tell(w, w->metered, strcmp(value, "power-saver") == 0);
    return 0;
}

/** Asks without starting a service that is not running. */
static void ask(crucible_system_watch *w, const char *service, const char *path, const char *property, sd_bus_message_handler_t answer) {
    sd_bus_message *message = NULL;
    if (sd_bus_message_new_method_call(w->bus, &message, service, path, PROPERTIES, "Get") >= 0
        && sd_bus_message_set_auto_start(message, 0) >= 0
        && sd_bus_message_append(message, "ss", service, property) >= 0) {
        sd_bus_call_async(w->bus, NULL, message, answer, w, 0);
    }
    sd_bus_message_unref(message);
}

static int on_network_changed(sd_bus_message *message, void *userdata, sd_bus_error *error) {
    ask(userdata, NETWORK, NETWORK_PATH, "Metered", on_metered);
    return 0;
}

static int on_power_changed(sd_bus_message *message, void *userdata, sd_bus_error *error) {
    ask(userdata, POWER, POWER_PATH, "ActiveProfile", on_profile);
    return 0;
}

crucible_system_watch *crucible_system_watch_create(crucible_system_watch_handler handler, void *context) {
    crucible_system_watch *w = calloc(1, sizeof(*w));
    w->handler = handler;
    w->context = context;
    if (sd_bus_open_system(&w->bus) < 0) {
        crucible_system_watch_destroy(w);
        return NULL;
    }
    sd_bus_match_signal_async(w->bus, NULL, NETWORK, NETWORK_PATH, PROPERTIES, "PropertiesChanged", on_network_changed, NULL, w);
    sd_bus_match_signal_async(w->bus, NULL, POWER, POWER_PATH, PROPERTIES, "PropertiesChanged", on_power_changed, NULL, w);
    ask(w, NETWORK, NETWORK_PATH, "Metered", on_metered);
    ask(w, POWER, POWER_PATH, "ActiveProfile", on_profile);
    crucible_system_watch_process(w);
    return w;
}

void crucible_system_watch_destroy(crucible_system_watch *w) {
    if (!w) return;
    sd_bus_flush_close_unref(w->bus);
    free(w);
}

int crucible_system_watch_fd(crucible_system_watch *w) { return sd_bus_get_fd(w->bus); }

void crucible_system_watch_process(crucible_system_watch *w) {
    while (sd_bus_process(w->bus, NULL) > 0) {}
    sd_bus_flush(w->bus);
}
