#ifndef CRUCIBLE_SYSTEM_WATCH_H
#define CRUCIBLE_SYSTEM_WATCH_H

#include <stdbool.h>

typedef struct crucible_system_watch crucible_system_watch;

/** What the system says about the connection and the battery: `metered` is NetworkManager's word for a connection that costs
 * by the byte, such as a phone's, and `saves_power` the power-saver profile. */
typedef void (*crucible_system_watch_handler)(void *context, bool metered, bool saves_power);

/** Asks NetworkManager and the power profiles daemon on the system bus, without waiting for them, and listens for changes.
 * The handler runs when an answer differs from the last, and never for what nobody answers. NULL when there is no system bus. */
crucible_system_watch *crucible_system_watch_create(crucible_system_watch_handler handler, void *context);
void crucible_system_watch_destroy(crucible_system_watch *watch);
/** Readable when the bus has messages; then call `crucible_system_watch_process`. */
int crucible_system_watch_fd(crucible_system_watch *watch);
void crucible_system_watch_process(crucible_system_watch *watch);

#endif
